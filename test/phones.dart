import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/data/mail_repository.dart';
import 'package:memory/src/data/vault.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/state/friends.dart';
import 'package:memory/src/state/keeper.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/state/mail.dart';
import 'package:sodium/sodium.dart' show SodiumInit;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support.dart';

late Directory world;
late Uri server;

/// 서버가 남긴 기록.
final serverLog = StringBuffer();

/// 진짜 서버로 가는 길. 도중에 끊기거나 누군가 내용을 바꾸는 일을 흉내 낸다.
class Wire extends http.BaseClient {
  final _real = http.Client();

  bool offline = false;

  /// 이 글로 끝나는 요청은 서버까지 가지만 답이 오지 않는다.
  String? loseAnswerOf;

  /// 빈 글이면 꾸러미가 오가는 길이다.
  static bool _loses(String end, String path) =>
      end.isEmpty ? path.startsWith('/v1/blobs/') : path.endsWith(end);

  /// 서버의 답을 바꾼다.
  Map<String, dynamic> Function(String path, Map<String, dynamic> json)? change;

  /// 꾸러미가 오는 길에 한 바이트가 바뀐다.
  bool corrupt = false;
  final sent = <String>[];

  /// 이 글로 끝나는 요청을 서버가 이 오류로 거절한다.
  Map<String, String> refuse = {};

  /// 한 IP에서 등록할 수 있는 수가 정해져 있어 휴대폰마다 다른 IP인 척한다.
  final ip = '10.0.0.${++_count}';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw const SocketException('offline');
    final path = request.url.path;
    sent.add('${request.method} $path');
    for (final MapEntry(key: end, value: code) in refuse.entries) {
      if (!sent.last.endsWith(end)) continue;
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'error': code}))),
        code == 'storage_full' ? 507 : 503,
      );
    }
    request.headers['Memory-Test-Ip'] = ip;
    // 화면을 시험할 때의 가짜 시계에 연결을 기다리는 타이머가 남지 않게 한다.
    final response = await Zone.root.run(
      () async => http.Response.fromStream(await _real.send(request)),
    );
    if (loseAnswerOf case final end? when _loses(end, path)) {
      throw http.ClientException('lost');
    }
    var body = response.bodyBytes;
    final type = response.headers['content-type'] ?? '';
    if (corrupt && type.contains('octet-stream')) body[body.length ~/ 2] ^= 1;
    if (change case final change? when type.contains('json')) {
      body = utf8.encode(
        jsonEncode(
          change(path, jsonDecode(response.body) as Map<String, dynamic>),
        ),
      );
    }
    return http.StreamedResponse(Stream.value(body), response.statusCode);
  }
}

class Phone {
  Phone(this.name);

  final String name;
  final keys = MemoryKeyStore();
  final wire = Wire();
  final newKeys = MemoryKeyStore();
  late final docs = Directory('${world.path}/${encodeId(utf8.encode(name))}')
    ..createSync();
  late final path = '${docs.path}/memory.db';
  DateTime Function()? clock;
  late final files = FileStore(Directory('${docs.path}/images')..createSync());
  late Friends friends;
  late Library library;
  Mail? _mail;
  Mail get mail => _mail!;
  late Database db;
  late Vault vault;
  late Keeper keeper;

  /// 휴대폰이 받은 그림을 민감할 수 있다고 본다.
  bool sensitive = false;

  /// 다시 켜진 뒤 화면을 새로 띄운다.
  void Function()? onRestart;

  /// 앱을 켠다. 다시 부르면 껐다 켠 것과 같다.
  Future<void> open() async {
    vault = Vault(
      docs: docs,
      database: path,
      keys: keys,
      newKeys: newKeys,
      sodium: await SodiumInit.init(),
      factory: databaseFactoryFfiNoIsolate,
    );
    await vault.settle();
    db = await testDatabase(path);
    friends = await testFriends(
      db: db,
      client: wire,
      keys: keys,
      server: server,
      clock: clock,
    );
    library = Library(CardRepository(db), files);
    await library.load();
    _mail = Mail(
      library,
      friends,
      MailRepository(db),
      isSensitive: (_) async => sensitive,
    );
    keeper = Keeper(
      vault: vault,
      db: db,
      friends: friends,
      mail: mail,
      temporary: () async => world,
      restart: () async {
        await open();
        onRestart?.call();
      },
    );
  }

  Future<void> close() async {
    _mail?.dispose();
    _mail = null;
    if (db.isOpen) await db.close();
  }

  Future<void> reopen() async {
    await close();
    await open();
  }

  Future<InviteLink> invite() async => (await friends.invite()).link;

  List<String> get names => [for (final f in friends.friends) f.shownName];
}

int _count = 0;

Future<Phone> newPhone(String name, {Uint8List? photo}) async {
  final phone = Phone('$name ${_count++}');
  await phone.open();
  await phone.friends.start(Me(name: name, photo: photo));
  addTearDown(() => phone.close());
  return phone;
}

Matcher refused(String code) =>
    throwsA(isA<PostError>().having((e) => e.code, 'code', code));

Future<void> befriend(Phone a, Phone b) async {
  await b.friends.accept(await b.friends.read(await a.invite()));
  await a.friends.sync();
}

/// 진짜 서버를 빌드해 켠다. 이 파일의 모든 시험이 함께 쓴다.
void useServer() {
  late Process process;
  setUpAll(() async {
    world = await Directory.systemTemp.createTemp('friends');
    final built = await Process.run('go', [
      'build',
      '-o',
      '${world.path}/memoryd',
      './cmd/memoryd',
    ], workingDirectory: 'server');
    expect(built.exitCode, 0, reason: '${built.stderr}');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server = Uri.parse('http://127.0.0.1:${socket.port}');
    await socket.close();
    process = await Process.start(
      '${world.path}/memoryd',
      const [],
      environment: {
        'MEMORY_ADDR': server.authority,
        'MEMORY_DIR': '${world.path}/server',
        'MEMORY_IP_HEADER': 'Memory-Test-Ip',
      },
    );
    for (final out in [process.stdout, process.stderr]) {
      out.transform(utf8.decoder).listen(serverLog.write);
    }
    for (var i = 0; ; i++) {
      try {
        await http.get(server.resolve('/healthz'));
        break;
      } on Exception {
        if (i > 100) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  tearDownAll(() async {
    process.kill();
    await process.exitCode;
    await world.delete(recursive: true);
  });
}

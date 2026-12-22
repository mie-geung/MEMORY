import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:memory/src/crypto/envelope.dart';
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/crypto/package.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/data/mail_repository.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/state/mail.dart';
import 'package:sodium/sodium.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

import 'phones.dart';

final _photo = img.encodeJpg(img.Image(width: 300, height: 400));
final _png = img.encodePng(img.Image(width: 30, height: 20, numChannels: 4));

/// 길이 없는 표시(FF 01) 뒤에 가짜 크기 10x10을 숨긴 5000x5000 사진.
/// 표시의 길이를 읽는 쪽은 10x10으로, 해독기는 5000x5000으로 본다.
final _liar = () {
  final note = Uint8List(65526)..setAll(0, [0xFF, 0xFE, 0xFF, 0xF4]);
  final fake = [0xFF, 0xC0, 0, 17, 8, 0, 10, 0, 10, 3, 0, 0];
  return Uint8List.fromList([
    ...[0xFF, 0xD8, 0xFF, 0x01],
    ...note,
    ...[0xFF, 0xFE, 0, 6 + fake.length, 0, 0, 0, 0],
    ...fake,
    ...img.encodeJpg(img.Image(width: 5000, height: 5000)).skip(2),
  ]);
}();

const _secret = '아무도 모르는 글 SecretWords';

List<CardItem> get _front => const [
  StrokeItem(
    1,
    color: Color(0xFF2F6FE4),
    width: 4,
    points: [StrokePoint(Offset(1, 2), 0), StrokePoint(Offset(30.5, 40), 16)],
  ),
  StickerItem(
    2,
    file: 'cutout_1.png',
    size: Size(120, 90),
    center: Offset(200, 400),
  ),
];

const _back = [
  TextItem(3, text: _secret, color: Color(0xFF111111), center: Offset(9, 9)),
];

extension on Phone {
  /// 꾸민 카드 하나를 만들어 저장한다.
  Future<CardInfo> card({List<CardItem>? front, List<CardItem>? back}) async {
    final id = library.newId();
    await files.write('photo_$id.jpg', _photo);
    await files.write('cutout_1.png', _png);
    final now = DateTime.now();
    final card = PhotoCard(
      id: id,
      photo: 'photo_$id.jpg',
      createdAt: now,
      updatedAt: now,
      isDraft: false,
      front: front ?? _front,
      back: back ?? _back,
    );
    await library.save(card);
    return card.info;
  }

  /// 되돌리기 5초를 기다리지 않고 보낸다.
  Future<CardInfo> throwTo(List<Phone> to, {CardInfo? card}) async {
    final info = card ?? await this.card();
    await mail.send(info, [for (final p in to) friend(p)]);
    await mail.flush();
    return info;
  }

  String get uid => friends.office.me.uid;
  Friend friend(Phone p) => friends.find(p.uid)!;
  List<CardInfo> get received => library.received;
  Map<String, DeliveryState> states(CardInfo card) => {
    for (final d in library.deliveriesOf(card.id)) d.uid: d.state,
  };
  int count(String request) => wire.sent.where((s) => s == request).length;
}

Future<(Phone, Phone)> _pair() async {
  final a = await newPhone('민지');
  final b = await newPhone('준호');
  await befriend(a, b);
  return (a, b);
}

/// 서버가 준 우편함의 봉투를 바꾼다.
void _tamper(
  Phone phone,
  Map<String, dynamic> Function(Map<String, dynamic> item) edit,
) => phone.wire.change = (path, json) => path == '/v1/inbox'
    ? {
        ...json,
        'items': [
          for (final Map<String, dynamic> i in json['items'] as List) edit(i),
        ],
      }
    : json;

Future<void> main() async {
  useServer();
  late Sodium sodium;
  setUpAll(() async => sodium = await SodiumInit.init());

  test('받는 도중에 알림이 오면 끝난 뒤 한 번 더 받는다', () async {
    final (a, b) = await _pair();
    await a.throwTo([b]);
    // 우편함 목록을 가져온 바로 뒤에 다음 사진이 오고, 그 알림으로 다시 부른다.
    Future<void>? second;
    var lists = 0;
    b.wire.change = (path, json) {
      if (path != '/v1/inbox' || lists++ > 0) return json;
      second = Future(() async {
        await b.mail.sync();
      });
      return {
        ...json,
        'items': [(json['items'] as List).first],
      };
    };
    await a.throwTo([b]);
    await b.mail.sync();
    expect(b.received, hasLength(1));
    await second;
    expect(b.received, hasLength(2));
    expect(b.mail.takeArrived(), hasLength(2));
    expect(lists, 2);
    // 실패한 받기 뒤에 이어진 것도 스스로 다시 받는다.
    await a.throwTo([b]);
    b.wire.offline = true;
    final failed = b.mail.sync();
    final joined = [b.mail.sync(), b.mail.sync()];
    await expectLater(failed, refused(PostError.offline));
    b.wire.offline = false;
    await joined.wait;
    expect(b.received, hasLength(3));
  });

  test('받은 카드는 보낸 카드와 똑같고, 서버에는 아무것도 보이지 않는다', () async {
    final (a, b) = await _pair();
    final info = await a.throwTo([b]);
    expect(a.states(info), {b.uid: DeliveryState.sent});
    expect(a.friend(b).lastAt, isNotNull);

    // 서버에 있는 동안 디스크를 모두 뒤진다.
    var seen = 0;
    await for (final f in Directory(
      '${world.path}/server',
    ).list(recursive: true)) {
      if (f is! File) continue;
      final data = await f.readAsBytes();
      seen += data.length;
      final text = latin1.decode(data);
      for (final secret in [
        'SecretWords',
        latin1.decode(utf8.encode('아무도 모르는')),
        latin1.decode(utf8.encode('민지')),
        latin1.decode(_photo.sublist(0, 40)),
        latin1.decode(_png.sublist(0, 16)),
        'JFIF',
        'stroke',
      ]) {
        expect(text, isNot(contains(secret)), reason: f.path);
      }
    }
    expect(seen, greaterThan(_photo.length));

    await b.mail.sync();
    final got = (await b.library.open(b.received.single.id))!;
    final sent = (await a.library.open(info.id))!;
    expect((got.from, got.isDraft, got.isNew), (a.uid, false, true));
    expect(await b.files.file(got.photo).readAsBytes(), _photo);
    final sticker = got.front.last as StickerItem;
    expect(sticker.file, 'got_${got.id}_1.png');
    expect(await b.files.file(sticker.file).readAsBytes(), _png);
    String plain(PhotoCard c) => jsonEncode([
      for (final side in CardSide.values)
        for (final i in c.items(side))
          {...i.toJson()! as Map<String, Object?>}..remove('file'),
    ]);
    expect(plain(got), plain(sent));
    expect(b.mail.takeArrived().single.card.id, got.id);
    expect(b.mail.takeArrived(), isEmpty);
    expect(b.friend(a).lastAt, isNotNull);

    // 다 받으면 서버에서 지워지고, 보낸 휴대폰의 꾸러미도 지워진다.
    expect(Directory('${world.path}/server/blobs').listSync(), isEmpty);
    bool sealed(FileSystemEntity f) => f.path.contains('send_');
    expect(a.files.root.listSync().where(sealed), isEmpty);
    // 껐다 켜도 받은 파일은 그대로다.
    await b.reopen();
    expect(b.files.file(sticker.file).existsSync(), isTrue);
    await b.library.markSeen(b.received.single);
    await b.reopen();
    expect(b.received.single.isNew, isFalse);
  });

  test('되돌리기 전에는 서버에 아무것도 보내지 않는다', () async {
    final (a, b) = await _pair();
    final info = await a.card();
    a.wire.sent.clear();
    final mid = await a.mail.send(info, [a.friend(b)]);
    await a.mail.sync();
    await a.mail.pump();
    expect(a.wire.sent.toSet(), {'GET /v1/inbox'});
    expect(await a.mail.undo(mid), isTrue);
    await a.mail.flush();
    expect(a.wire.sent.toSet(), {'GET /v1/inbox'});
    expect(a.library.deliveriesOf(info.id), isEmpty);
    expect(await a.mail.undo(mid), isFalse);
    // 이미 보냈으면 되돌리지 못한다.
    final late = await a.mail.send(info, [a.friend(b)]);
    await a.mail.flush();
    expect(await a.mail.undo(late), isFalse);
  });

  test('5초가 지나면 저절로 보낸다', () async {
    final (a, b) = await _pair();
    final info = await a.card();
    await a.mail.send(info, [a.friend(b)]);
    await Future<void>.delayed(const Duration(milliseconds: 5800));
    await a.mail.pump();
    expect(a.states(info), {b.uid: DeliveryState.sent});
  });

  test('비행기 모드에서 보낸 카드는 연결되면 한 번만 도착한다', () async {
    final (a, b) = await _pair();
    a.wire.offline = true;
    final info = await a.throwTo([b]);
    expect(a.states(info), {b.uid: DeliveryState.waiting});
    expect(a.mail.trouble, PostError.offline);
    await a.reopen();
    a.wire.offline = false;
    // 서버는 받았는데 답만 오지 않는다. 자리 잡기, 올리기, 보내기 모두 그렇다.
    for (final end in ['/blobs', '', '/messages']) {
      a.wire.loseAnswerOf = end;
      await a.mail.wake();
      expect(a.states(info), {b.uid: DeliveryState.waiting}, reason: end);
    }
    a.wire.loseAnswerOf = null;
    await a.reopen();
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.sent});
    expect(a.mail.trouble, isNull);
    await b.mail.sync();
    await b.mail.sync();
    expect(b.received, hasLength(1));
  });

  test('저장하고 받았음을 못 보내도, 저장 도중 꺼져도 한 장만 남는다', () async {
    final (a, b) = await _pair();
    await a.throwTo([b]);
    // 1. 꾸러미를 받다가 끊겼다.
    b.wire.loseAnswerOf = '';
    await expectLater(b.mail.sync(), refused(PostError.offline));
    b.wire.loseAnswerOf = null;
    // 2. 파일만 쓰고 기록하기 전에 꺼졌다. 남은 파일은 켤 때 치운다.
    await b.files.write('photo_r1797913295798696.jpg', _photo);
    await b.files.write('got_r1797913295798696_1.png', _png);
    await b.files.write('send_old', _png);
    await b.reopen();
    expect(b.files.root.listSync(), isEmpty);
    expect(b.received, isEmpty);
    // 3. 저장은 했는데 받았음을 보내기 전에 꺼졌다.
    b.wire.change = (path, json) => json;
    b.wire.loseAnswerOf = '/ack';
    await expectLater(b.mail.sync(), refused(PostError.offline));
    b.wire.loseAnswerOf = null;
    expect(b.received, hasLength(1));
    await b.reopen();
    await b.mail.sync();
    expect(b.received, hasLength(1));
  });

  test('서버가 같은 우편을 또 줘도, 지운 카드가 돌아오지 않는다', () async {
    final (a, b) = await _pair();
    await a.throwTo([b]);
    b.wire.offline = false;
    Map<String, dynamic>? first;
    b.wire.change = (path, json) {
      if (path != '/v1/inbox') return json;
      first ??= json;
      return first!;
    };
    await b.mail.sync();
    await b.library.delete(b.received.single);
    await b.mail.sync();
    expect(b.received, isEmpty);
  });

  group('봉투를 바꾸면 받지 않는다', () {
    late Phone a, b, c;
    late Identity evil;

    /// [json]을 바꿔 a가 b에게 진짜 열쇠로 잠근 봉투를 만든다.
    Uint8List forge(Map<String, Object?> change) {
      final me = a.friends.office.me;
      return me.lockFor(a.friend(b).boxPublic, utf8.encode(jsonEncode(change)));
    }

    setUp(() async {
      (a, b) = await _pair();
      c = await newPhone('서연');
      await befriend(a, c);
      evil = Identity.create(sodium);
      await a.throwTo([b]);
    });

    Future<void> dropped(
      Map<String, dynamic> Function(Map<String, dynamic>) edit,
    ) async {
      _tamper(b, edit);
      await b.mail.sync();
      expect(b.received, isEmpty);
      expect(b.files.root.listSync(), isEmpty);
      expect(b.wire.sent.last, endsWith('/ack'), reason: '우편함에서 치운다');
    }

    Map<String, Object?> opened(Map<String, dynamic> item) => jsonDecode(
      utf8.decode(
        b.friends.office.me.unlockFrom(
          b.friend(a).boxPublic,
          base64.decode(item['sealed'] as String),
        ),
      ),
    ) as Map<String, Object?>;

    for (final (name, change) in <(String, Map<String, Object?> Function())>[
      ('받는 사람', () => {'to': c.uid}),
      ('보낸 사람', () => {'from': c.uid}),
      ('해시', () => {'sha': encodeId(Uint8List(32))}),
      ('꾸러미 번호', () => {'blob': encodeId(Uint8List(16))}),
      ('메시지 번호', () => {'mid': encodeId(Uint8List(16))}),
      ('꾸러미 열쇠', () => {'key': encodeId(Uint8List(32))}),
      ('시각', () => {'at': 'now'}),
      (
        '서버가 잊었다가 다시 준 옛날 것',
        () => {
          'at': DateTime.now()
              .subtract(const Duration(days: 61))
              .millisecondsSinceEpoch,
        },
      ),
    ]) {
      test(name, () async {
        await dropped(
          (item) => {
            ...item,
            'sealed': base64.encode(forge({...opened(item), ...change()})),
          },
        );
      });
    }

    test('서버가 봉투 글자를 바꾸거나 다른 사람이 보낸 척한다', () async {
      await dropped((item) {
        final sealed = base64.decode(item['sealed'] as String);
        sealed[sealed.length - 1] ^= 1;
        return {...item, 'sealed': base64.encode(sealed)};
      });
    });

    test('친구가 아닌 사람', () async {
      await dropped((item) => {...item, 'from': evil.uid});
    });

    test('종류나 버전을 모르면 버리지 않고 새 버전이 읽게 둔다', () async {
      for (final change in [
        {'kind': 'sticker'},
        {'v': 2},
      ]) {
        _tamper(
          b,
          (item) => {
            ...item,
            'sealed': base64.encode(forge({...opened(item), ...change})),
          },
        );
        await b.mail.sync();
        expect(b.received, isEmpty);
        expect(b.wire.sent.where((s) => s.endsWith('/ack')), isEmpty);
      }
      b.wire.change = null;
      await b.reopen();
      await b.mail.sync();
      expect(b.received, hasLength(1));
    });
  });

  test('더 새 버전의 꾸러미는 앱을 업데이트할 때까지 한 번만 내려받는다', () async {
    final (a, b) = await _pair();
    final list = utf8.encode('{"v":2,"새것":true}');
    final office = a.friends.office;
    final (:key, :sealed) = await CardPackage.seal(
      office.me.sodium,
      Uint8List.fromList([0, 0, 0, list.length, ...list]),
    );
    final sha = Uint8List.fromList(sha256.convert(sealed).bytes);
    final {'id': String blob} = await office.send('POST', '/v1/blobs', {
      'size': sealed.length,
      'sha256': base64.encode(sha),
    });
    await office.upload(blob, sealed);
    final mid = encodeId(Uint8List(16));
    final envelope = Envelope(
      mid: mid,
      parcel: (blob: blob, sha: sha, key: key),
      at: DateTime.now(),
    );
    await office.send('POST', '/v1/messages', {
      'mid': mid,
      'blob': blob,
      'envelopes': [
        {
          'to': b.uid,
          'sealed': base64.encode(envelope.seal(office.me, a.friend(b))),
        },
      ],
    });
    for (var i = 0; i < 3; i++) {
      await b.mail.sync();
      await b.reopen();
    }
    expect(b.count('GET /v1/blobs/$blob'), 1);
    expect(b.wire.sent.where((s) => s.endsWith('/ack')), isEmpty);
    // 업데이트한 앱은 다시 받아 본다.
    await b.db.update('newer', {'known': 0});
    await b.mail.sync();
    expect(b.count('GET /v1/blobs/$blob'), 2);
  });

  test('모르는 종류의 봉투는 친구마다 정해진 만큼만 남기고, 한 번 알린다', () async {
    final (a, b) = await _pair();
    final office = a.friends.office;
    final to = a.friend(b);
    for (var i = 0; i < Mail.mostNewer + 3; i++) {
      final mid = encodeId(office.me.sodium.randombytes.buf(16));
      final sealed = office.me.lockFor(
        to.boxPublic,
        utf8.encode(
          jsonEncode({
            'v': 1,
            'mid': mid,
            'kind': 'hologram',
            'from': a.uid,
            'to': b.uid,
          }),
        ),
      );
      await office.send('POST', '/v1/messages', {
        'mid': mid,
        'envelopes': [
          {'to': b.uid, 'sealed': base64.encode(sealed)},
        ],
      });
    }
    int cleared() => b.wire.sent.where((s) => s.endsWith('/ack')).length;
    expect(b.mail.takeNewer(), isFalse);
    await b.mail.sync();
    expect(cleared(), 3);
    expect(b.mail.takeNewer(), isTrue);
    expect(b.mail.takeNewer(), isFalse);
    await b.mail.sync();
    expect(cleared(), 3);
    expect(b.mail.takeNewer(), isFalse);
    // 다시 켜면 다시 알린다.
    await b.reopen();
    await b.mail.sync();
    expect(cleared(), 3);
    expect(b.mail.takeNewer(), isTrue);
  });

  test('오는 길에 깨진 꾸러미는 다음에 켤 때 다시 받는다', () async {
    final (a, b) = await _pair();
    await a.throwTo([b]);
    b.wire.corrupt = true;
    await b.mail.sync();
    await b.mail.sync();
    expect(b.received, isEmpty);
    expect(
      b.wire.sent.where((s) => s.startsWith('GET /v1/blobs')),
      hasLength(1),
    );
    b.wire.corrupt = false;
    await b.reopen();
    await b.mail.sync();
    expect(b.received, hasLength(1));
  });

  test('여럿 중 못 받은 사람에게만 다시 보낸다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    final c = await newPhone('다');
    await befriend(a, b);
    await befriend(a, c);
    await c.friends.unfriend(c.friend(a));
    final info = await a.throwTo([b, c]);
    expect(a.states(info), {
      b.uid: DeliveryState.sent,
      c.uid: DeliveryState.failed,
    });
    // 다시 친구가 된 뒤 누르면 그 사람에게만 간다. 꾸러미는 새로 묶는다.
    final again = await c.invite();
    await expectLater(a.friends.read(again), refused('already_friends'));
    await c.friends.sync();
    await a.reopen();
    await a.mail.retry(info.id);
    expect(a.states(info).values.toSet(), {DeliveryState.sent});
    await b.mail.sync();
    await c.mail.sync();
    expect((b.received.length, c.received.length), (1, 1));
  });

  test('보내기 전에 지우면 보내지 않고, 지우기를 되돌리면 보낸다', () async {
    final (a, b) = await _pair();
    a.wire.offline = true;
    final info = await a.throwTo([b]);
    a.wire.offline = false;
    final undo = await a.library.delete(info);
    await a.mail.wake();
    expect(a.count('POST /v1/messages'), 0);
    await undo();
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.sent});
  });

  test('서버가 꾸러미를 치웠으면 다시 올린다', () async {
    final (a, b) = await _pair();
    a.wire.offline = true;
    final info = await a.throwTo([b]);
    a.wire.offline = false;
    final mails = MailRepository(a.db);
    final mid = (await mails.waiting()).single.mid;
    await mails.setBlob(mid, encodeId(Uint8List(16)), uploaded: true);
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.waiting});
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.sent});
  });

  test('자리가 없으면 까닭을 알고 기다리다가, 자리가 나면 보낸다', () async {
    final (a, b) = await _pair();
    for (final code in [Mail.storageFull, Mail.serverFull]) {
      a.wire.refuse = {'POST /v1/blobs': code};
      final info = await a.throwTo([b]);
      expect(a.mail.trouble, code);
      expect(a.states(info), {b.uid: DeliveryState.waiting});
      expect(await a.library.open(info.id), isNotNull);
      a.wire.refuse = {};
      await a.mail.wake();
      expect(a.mail.trouble, isNull);
      expect(a.states(info), {b.uid: DeliveryState.sent});
    }
  });

  test('수락을 못 끝냈어도 우편함은 열어 자리를 비운다', () async {
    final (a, b) = await _pair();
    final c = await newPhone('다');
    final invitation = await b.friends.read(await c.invite());
    b.wire.refuse = {'accept': Mail.serverFull};
    await expectLater(b.friends.accept(invitation), refused(Mail.serverFull));
    await a.throwTo([b]);
    await b.mail.sync();
    expect(b.received, hasLength(1));
    b.wire.refuse = {};
    await b.mail.sync();
    expect(b.names.toSet(), {'민지', '다'});
  });

  for (final before in ['처음 만난', '끊었던']) {
    test('$before 친구의 수락을 못 끝냈으면, 먼저 온 사진을 치우지 않고 기다린다', () async {
      final a = await newPhone('민지'), b = await newPhone('나');
      if (before == '끊었던') {
        await befriend(a, b);
        await b.friends.unfriend(b.friend(a));
        await a.friends.unfriend(a.friend(b));
      }
      final invitation = await b.friends.read(await a.invite());
      // 서버에서는 친구가 됐지만 답을 받지 못했다.
      b.wire.loseAnswerOf = '/accept';
      await expectLater(
        b.friends.accept(invitation),
        refused(PostError.offline),
      );
      b.wire.loseAnswerOf = null;
      await a.friends.sync();
      final info = await a.throwTo([b]);
      expect(a.states(info), {b.uid: DeliveryState.sent});

      b.wire.refuse = {'/accept': Mail.serverFull};
      await b.mail.sync();
      expect(b.received, isEmpty);
      expect(b.wire.sent.where((s) => s.endsWith('/ack')), isEmpty);
      b.wire.refuse = {};
      await b.mail.sync();
      expect(b.received, hasLength(1));
      expect(b.names, [a.friends.me!.name]);
    });
  }

  test('휴대폰에 적지 못해도 쉬지 않고 되풀이하지 않는다', () async {
    final (a, b) = await _pair();
    await a.db.execute('''
      CREATE TRIGGER full BEFORE UPDATE OF blob ON outbox
      BEGIN SELECT RAISE(FAIL, 'disk is full'); END''');
    final info = await a.card();
    await a.mail.send(info, [a.friend(b)]);
    await expectLater(a.mail.flush(), throwsA(isA<DatabaseException>()));
    int tries() => a.wire.sent.where((s) => s == 'POST /v1/blobs').length;
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(tries(), 1);
    // 5초 뒤에 저절로 다시 한다.
    await Future<void>.delayed(const Duration(milliseconds: 3800));
    expect(tries(), 2);
    await a.db.execute('DROP TRIGGER full');
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.sent});
    await b.mail.sync();
    expect(b.received, hasLength(1));
  });

  test('30일 동안 못 보내면 그만두고 알린다', () async {
    final (a, b) = await _pair();
    a.wire.offline = true;
    final info = await a.throwTo([b]);
    final old = DateTime.now().subtract(const Duration(days: 31));
    await a.db.update('outbox', {'added_at': old.millisecondsSinceEpoch});
    await a.mail.wake();
    expect(a.states(info), {b.uid: DeliveryState.failed});
    a.wire.offline = false;
    await a.mail.retry(info.id);
    expect(a.states(info), {b.uid: DeliveryState.sent});
  });

  group('꾸러미', () {
    PhotoCard card({List<CardItem> front = const []}) => PhotoCard(
      id: 'a',
      photo: 'photo_a.jpg',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      front: front,
    );
    Future<Uint8List> pack(PhotoCard c, {Uint8List? photo, Uint8List? png}) =>
        CardPackage.pack(
          c,
          (name) async => name.startsWith('photo') ? photo ?? _photo : png,
        );
    Future<PhotoCard> unpack(Uint8List bytes) async =>
        (await CardPackage.unpack(
          bytes,
          id: 'r1',
          at: DateTime(2026),
          from: 'x',
          mid: 'm',
          nameOf: (n) => FileStore.receivedName('r1', n),
        )).card;
    Uint8List make(Object? list, [List<Uint8List> files = const []]) {
      final json = utf8.encode(list is String ? list : jsonEncode(list));
      return Uint8List.fromList([
        ...(ByteData(4)..setUint32(0, json.length)).buffer.asUint8List(),
        ...json,
        for (final f in files) ...f,
      ]);
    }

    Map<String, Object?> list(List<Object?> items, {List<int>? files}) => {
      'v': 1,
      'front': {'v': 1, 'items': items},
      'back': {'v': 1, 'items': <Object?>[]},
      'files': files ?? [_photo.length],
    };
    Object? text({Object? x = 1, Object? scale = 1, String text = 'a'}) => {
      'type': 'text',
      'id': 1,
      'x': x,
      'y': 1,
      'scale': scale,
      'rotation': 0,
      'text': text,
      'color': 0,
    };

    test('이상한 것은 거절한다', () async {
      final good = await unpack(make(list([text()]), [_photo]));
      expect(good.front, hasLength(1));
      final big = img.encodePng(img.Image(width: 5000, height: 2));
      final torn = Uint8List.fromList(_png)..[20] ^= 1;
      final deep = '${'[' * 5000}${']' * 5000}';
      for (final (why, bytes) in [
        ('비어 있음', Uint8List(0)),
        ('목록 길이가 거짓', Uint8List.fromList([255, 255, 255, 255, 1])),
        ('JSON이 아님', make('oops', [_photo])),
        ('너무 깊음', make(deep, [_photo])),
        ('사진 없음', make(list([], files: []))),
        ('파일 길이가 거짓', make(list([], files: [_photo.length + 1]), [_photo])),
        ('음수 길이', make(list([], files: [-1]), [_photo])),
        ('남는 바이트', make(list([]), [_photo, _photo])),
        ('사진이 PNG', make(list([], files: [_png.length]), [_png])),
        (
          '너무 큰 그림',
          make(list([], files: [_photo.length, big.length]), [_photo, big]),
        ),
        ('크기를 속인 사진', make(list([], files: [_liar.length]), [_liar])),
        (
          '해독기가 읽지 못하는 그림',
          make(list([], files: [_photo.length, torn.length]), [_photo, torn]),
        ),
        ('너무 많은 물건', make(list(List.filled(501, 'x')), [_photo])),
        ('너무 긴 글', make(list([text(text: 'a' * 1001)]), [_photo])),
        ('너무 먼 자리', make(list([text(x: 1e8)]), [_photo])),
        ('0배', make(list([text(scale: 0)]), [_photo])),
        for (final file in ['../../x', 0, 9, -1, null])
          (
            '스티커 파일 $file',
            make(
              list([
                {'type': 'sticker', 'id': 1, 'file': file},
              ]),
              [_photo],
            ),
          ),
      ]) {
        await expectLater(unpack(bytes), throwsFormatException, reason: why);
      }
      await expectLater(
        unpack(make({...list([]), 'v': 2}, [_photo])),
        throwsA(isA<NewerEnvelope>()),
      );
    });

    test('무한대와 모르는 것이 있어도 열리고 다시 저장된다', () async {
      final json = jsonEncode(
        list([
          text(),
          {'type': 'hologram', 'n': 1},
        ]),
      ).replaceFirst('"n":1', '"n":1e999,"m":1e308');
      final card = await unpack(make(json, [_photo]));
      expect(card.front.last, isA<UnknownItem>());
      expect(PhotoCard.fromRow(card.toRow()).front, hasLength(2));
    });

    test('보내는 쪽도 같은 제한을 미리 본다', () async {
      const point = StrokePoint(Offset.zero, 0);
      final long = StrokeItem(
        1,
        color: const Color(0xFF000000),
        width: 4,
        points: List.filled(20001, point),
      );
      await expectLater(pack(card(front: [long])), throwsA(isA<TooBig>()));
      final noise = Uint8List(13 << 20)..setAll(0, _photo);
      await expectLater(pack(card(), photo: noise), throwsA(isA<TooBig>()));
    });

    test('파일이 없는 스티커와 읽지 못한 스티커는 빼고 보낸다', () async {
      final bad = CardItem.fromJson({'type': 'sticker', 'file': 'x.png'});
      final bytes = await pack(card(front: [..._front, bad]));
      expect((await unpack(bytes)).front.single, isA<StrokeItem>());
    });

    test('한 바이트만 바뀌거나 잘려도 열리지 않는다', () async {
      final package = Uint8List(200000);
      final (:key, :sealed) = await CardPackage.seal(sodium, package);
      expect(await CardPackage.open(sodium, sealed, key), package);
      for (final bad in [
        Uint8List.fromList(sealed)..[100000] ^= 1,
        sealed.sublist(0, sealed.length - 1),
        sealed.sublist(0, 24 + 65536 + 17),
        sealed.sublist(0, 10),
        Uint8List(0),
      ]) {
        await expectLater(
          CardPackage.open(sodium, bad, key),
          throwsFormatException,
        );
      }
    });

    test('그림 크기를 머리글에서 읽는다', () {
      expect(imageSize(_photo), (300, 400));
      expect(imageSize(_png), (30, 20));
      for (final cut in [0, 1, 3, 20]) {
        expect(() => imageSize(_photo.sublist(0, cut)), throwsFormatException);
      }
      expect(() => imageSize(_liar), throwsFormatException);
    });
  });
}

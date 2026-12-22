import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import '../crypto/identity.dart';

/// 서버 주소. 빌드할 때 `--dart-define=MEMORY_SERVER=https://…`로 정한다.
/// 정하지 않으면 맥에서 켠 서버를 쓴다.
final memoryServer = Uri.parse(
  const String.fromEnvironment(
    'MEMORY_SERVER',
    defaultValue: 'http://localhost:8080',
  ),
);

/// 서버가 거절했거나 닿지 못했다. [code]는 docs/protocol.md의 오류 이름이다.
class PostError implements Exception {
  const PostError(this.code, {this.uid});

  /// 서버에 닿지 못했거나 답을 읽을 수 없다. 요청이 처리됐는지 알 수 없다.
  static const offline = 'offline';

  final String code;

  /// 누구 때문에 거절됐는지. 차단한 사람의 초대일 때만 있다.
  final String? uid;

  /// 잠시 뒤 같은 요청을 다시 보내면 될 수도 있다.
  bool get canRetry => const {
    offline,
    'internal',
    'too_many',
    'server_full',
    'clock',
    'replayed',
  }.contains(code);

  @override
  String toString() => 'PostError($code)';
}

/// 우체국 서버와 이야기한다. 모든 요청에 서명하고, 스스로 풀 수 있는 거절
/// (틀린 시계, 아직 등록 안 함)은 한 번씩 고쳐서 다시 보낸다.
class PostOffice {
  PostOffice(
    this.me, {
    Uri? server,
    http.Client? client,
    DateTime Function()? clock,
  }) : server = server ?? memoryServer,
       _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final Identity me;
  final Uri server;
  final http.Client _client;
  final DateTime Function() _clock;
  Duration _offset = Duration.zero;

  static const _timeout = Duration(seconds: 20);

  /// 서버 시각에 맞춘 지금.
  DateTime now() => _clock().add(_offset);

  /// 답이 없으면(204) 빈 맵이다.
  Future<Map<String, dynamic>> send(
    String method,
    String path, [
    Map<String, Object?>? json,
  ]) async {
    final fixed = <String>{};
    while (true) {
      final (status, body) = await _once(method, path, json);
      if (status == HttpStatus.noContent) return const {};
      final Map<String, dynamic> answer;
      try {
        answer = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      } on Object catch (e) {
        // 우리 서버가 아니라 와이파이 로그인 화면 같은 것이 답했다.
        if (e is! FormatException && e is! TypeError) rethrow;
        throw const PostError(PostError.offline);
      }
      if (status == HttpStatus.ok) return answer;
      final code = switch (answer['error']) {
        final String code => code,
        _ => PostError.offline,
      };
      if (!fixed.add(code)) throw PostError(code);
      switch (code) {
        case 'clock':
          final now = answer['now'];
          if (now is! int) throw PostError(code);
          _offset = DateTime.fromMillisecondsSinceEpoch(now * 1000)
              .difference(_clock());
        case 'replayed':
          break;
        case 'unknown_device' when path != '/v1/devices':
          await send('POST', '/v1/devices', {
            'sign_pub': base64.encode(me.signPublic),
          });
        default:
          throw PostError(code);
      }
    }
  }

  Future<(int, Uint8List)> _once(
    String method,
    String path,
    Map<String, Object?>? json,
  ) async {
    final body = json == null ? Uint8List(0) : utf8.encode(jsonEncode(json));
    final time = '${now().millisecondsSinceEpoch ~/ 1000}';
    final nonce = encodeId(me.sodium.randombytes.buf(16));
    final hash = encodeId(sha256.convert(body).bytes);
    final request = http.Request(method, server.resolve(path))
      ..followRedirects = false
      ..bodyBytes = body
      ..headers.addAll({
        'Memory-Uid': me.uid,
        'Memory-Install': me.install,
        'Memory-Time': time,
        'Memory-Nonce': nonce,
        'Memory-Body': hash,
        'Memory-Signature': encodeId(
          me.sign(
            [
              'memory-request-v1',
              method,
              path,
              time,
              nonce,
              me.install,
              hash,
            ].join('\n'),
          ),
        ),
      });
    try {
      return await () async {
        final response = await _client.send(request);
        return (response.statusCode, await response.stream.toBytes());
      }().timeout(_timeout);
    } on Exception catch (e) {
      if (e is IOException ||
          e is http.ClientException ||
          e is TimeoutException) {
        throw const PostError(PostError.offline);
      }
      rethrow;
    }
  }

  void close() => _client.close();
}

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
    this.onClaimed,
    this.onMoved,
  }) : server = server ?? memoryServer,
       _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final Identity me;
  final Uri server;
  final http.Client _client;
  final DateTime Function() _clock;

  /// 백업을 가져온 휴대폰이면, 이름표를 이어받았을 때 부른다. 이어받기 전에는
  /// 다른 요청을 보내지 않는다. 이미 이어받았으면 null.
  Future<void> Function()? onClaimed;

  /// 다른 휴대폰이 이름표를 이어받아서, 이 휴대폰은 이제 주고받을 수 없다.
  Future<void> Function()? onMoved;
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
    final body = await _send(
      method,
      path,
      json == null ? Uint8List(0) : utf8.encode(jsonEncode(json)),
    );
    if (body.isEmpty) return const {};
    try {
      return jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    } on Object catch (e) {
      // 우리 서버가 아니라 와이파이 로그인 화면 같은 것이 답했다.
      if (e is! FormatException && e is! TypeError) rethrow;
      throw const PostError(PostError.offline);
    }
  }

  /// 꾸러미를 올릴 자리를 잡는다.
  Future<String> reserve(Uint8List sealed) async {
    final answer = await send('POST', '/v1/blobs', {
      'size': sealed.length,
      'sha256': base64.encode(sha256.convert(sealed).bytes),
    });
    return switch (answer['id']) {
      final String id => id,
      _ => throw const PostError(PostError.offline),
    };
  }

  /// 꾸러미를 올린다. 이미 올린 것을 다시 올려도 된다.
  Future<void> upload(String blob, Uint8List bytes) =>
      _send('PUT', '/v1/blobs/$blob', bytes, timeout: _slow);

  /// 꾸러미를 받는다. [size]보다 크면 도중에 그만둔다.
  Future<Uint8List> download(String blob, int size) => _send(
    'GET',
    '/v1/blobs/$blob',
    Uint8List(0),
    timeout: _slow,
    // 거절은 꾸러미보다 길 수 있다.
    max: size < 4096 ? 4096 : size,
  );

  /// 링크의 꾸러미를 받는다.
  Future<Uint8List> downloadLink(String id, int max) => _send(
    'GET',
    '/v1/links/$id/blob',
    Uint8List(0),
    timeout: _slow,
    max: max,
  );

  /// 느린 인터넷에서도 12MB가 오갈 만한 시간.
  static const _slow = Duration(minutes: 3);

  Future<Uint8List> _send(
    String method,
    String path,
    Uint8List content, {
    Duration timeout = _timeout,
    int max = 32 << 20,
  }) async {
    if (_leaving && path != _me) throw const PostError(PostError.offline);
    if (onClaimed != null && path != _claim && path != '/v1/devices') {
      await (_claiming ??= _takeOver().whenComplete(() => _claiming = null));
    }
    final fixed = <String>{};
    while (true) {
      final (status, body) = await _once(method, path, content, timeout, max);
      if (status == HttpStatus.noContent) return Uint8List(0);
      if (status == HttpStatus.ok) return body;
      final Map<String, dynamic> answer;
      try {
        answer = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      } on Object catch (e) {
        // 우리 서버가 아니라 와이파이 로그인 화면 같은 것이 답했다.
        if (e is! FormatException && e is! TypeError) rethrow;
        throw const PostError(PostError.offline);
      }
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
        case 'moved':
          await onMoved?.call();
          throw PostError(code);
        case 'unknown_device' when _leaving:
          // 서버에 이미 없다. 다시 등록하면 지운 이름표가 살아난다.
          if (path == _me) return Uint8List(0);
          throw const PostError(PostError.offline);
        case 'unknown_device' when path != '/v1/devices':
          await send('POST', '/v1/devices', {
            'sign_pub': base64.encode(me.signPublic),
          });
        default:
          throw PostError(code);
      }
    }
  }

  static const _me = '/v1/me';
  bool _leaving = false;

  /// 서버에서 내 이름표와 맡긴 것을 모두 지운다. 그 뒤로는 아무것도 보내지 않는다.
  Future<void> leave() async {
    _leaving = true;
    try {
      await send('DELETE', _me);
    } on Object {
      _leaving = false;
      rethrow;
    }
  }

  static const _claim = '/v1/devices/claim';
  Future<void>? _claiming;

  /// 옛 휴대폰은 이때부터 거절된다. 지운 이름표면 등록부터 하고 이어받는다.
  Future<void> _takeOver() async {
    await send('POST', _claim, {'sign_pub': base64.encode(me.signPublic)});
    await onClaimed?.call();
    onClaimed = null;
  }

  Future<(int, Uint8List)> _once(
    String method,
    String path,
    Uint8List body,
    Duration timeout,
    int max,
  ) async {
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
        final bytes = BytesBuilder(copy: false);
        await for (final part in response.stream) {
          bytes.add(part);
          if (bytes.length > max) throw http.ClientException('too long');
        }
        return (response.statusCode, bytes.takeBytes());
      }().timeout(timeout);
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

import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium.dart';

/// 서버와 주고받는 번호와 열쇠를 적는 방식. 끝에 '='가 없는 base64url이다.
String encodeId(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// 틀린 글자나 [length]와 다른 길이는 [FormatException].
Uint8List decodeId(String text, int length) {
  final bytes = base64Url.decode(base64Url.normalize(text));
  if (bytes.length != length || encodeId(bytes) != text) {
    throw const FormatException('Bad id');
  }
  return bytes;
}

/// 공개 열쇠의 이름표. 서버와 휴대폰이 똑같이 셈한다.
String uidOf(Sodium sodium, Uint8List signPublic) =>
    encodeId(sodium.crypto.genericHash(message: signPublic, outLen: 16));

/// 이 휴대폰의 이름표. 서명용 열쇠와 잠금용 열쇠, 설치 번호로 되어 있다.
class Identity {
  Identity._(this.sodium, this._signSeed, this._boxSeed, this.install)
    : _sign = _pair(sodium, _signSeed, sodium.crypto.sign.seedKeyPair),
      _box = _pair(sodium, _boxSeed, sodium.crypto.box.seedKeyPair);

  factory Identity.create(Sodium sodium) => Identity._(
    sodium,
    sodium.randombytes.buf(32),
    sodium.randombytes.buf(32),
    encodeId(sodium.randombytes.buf(16)),
  );

  /// [encode]가 만든 글을 읽는다. 읽을 수 없으면 [FormatException].
  factory Identity.decode(Sodium sodium, String text) {
    if (jsonDecode(text) case {
      'v': 1,
      'sign': final String sign,
      'box': final String box,
      'install': final String install,
    }) {
      return Identity._(sodium, decodeId(sign, 32), decodeId(box, 32), install);
    }
    throw const FormatException('Unknown key format');
  }

  final Sodium sodium;
  final Uint8List _signSeed;
  final Uint8List _boxSeed;
  final KeyPair _sign;
  final KeyPair _box;

  /// 앱을 시작할 때 새로 만드는 번호. 서버는 마지막으로 이어받은 설치만 받는다.
  final String install;

  late final String uid = uidOf(sodium, signPublic);
  Uint8List get signPublic => _sign.publicKey;
  Uint8List get boxPublic => _box.publicKey;

  Uint8List sign(String text) => sodium.crypto.sign.detached(
    message: utf8.encode(text),
    secretKey: _sign.secretKey,
  );

  /// 내 비밀 열쇠와 [boxPublic]으로 잠근다. 앞에 한 번 쓰는 값이 붙는다.
  Uint8List lockFor(Uint8List boxPublic, Uint8List message) {
    final nonce = sodium.randombytes.buf(sodium.crypto.box.nonceBytes);
    return Uint8List.fromList([
      ...nonce,
      ...sodium.crypto.box.easy(
        message: message,
        nonce: nonce,
        publicKey: boxPublic,
        secretKey: _box.secretKey,
      ),
    ]);
  }

  /// [boxPublic]의 주인이 나에게 잠근 것만 열린다. 아니면 [FormatException].
  Uint8List unlockFrom(Uint8List boxPublic, Uint8List sealed) {
    final box = sodium.crypto.box;
    if (sealed.length < box.nonceBytes + box.macBytes) {
      throw const FormatException('Too short');
    }
    try {
      return box.openEasy(
        cipherText: Uint8List.sublistView(sealed, box.nonceBytes),
        nonce: Uint8List.sublistView(sealed, 0, box.nonceBytes),
        publicKey: boxPublic,
        secretKey: _box.secretKey,
      );
    } on SodiumException {
      throw const FormatException('Does not open');
    }
  }

  /// 비밀 열쇠가 그대로 들어 있다. 보안 저장소에만 넣는다.
  String encode() => jsonEncode({
    'v': 1,
    'sign': encodeId(_signSeed),
    'box': encodeId(_boxSeed),
    'install': install,
  });

  static KeyPair _pair(
    Sodium sodium,
    Uint8List seed,
    KeyPair Function(SecureKey) make,
  ) {
    final key = sodium.secureCopy(seed);
    try {
      return make(key);
    } finally {
      key.dispose();
    }
  }
}

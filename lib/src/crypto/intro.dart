import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:sodium/sodium.dart';

import '../models/friend.dart';
import 'identity.dart';

/// 친구가 될 사람에게 건네는 소개. 초대의 비밀 값으로 잠겨서 서버를 지나간다.
///
/// 상대의 열쇠는 언제나 이 안에 든 것을 믿는다. 비밀 값은 링크의 # 뒤에만 있어
/// 서버가 모르므로, 서버가 열쇠를 바꿔치기할 수 없다.
///
/// 이름표는 서명용 열쇠로만 셈한다. 그래서 나머지 내용도 그 열쇠로 서명한다.
/// 서명이 없으면 초대를 만든 사람이 남의 이름표에 자기 잠금용 열쇠를 붙일 수 있다.
class Intro {
  const Intro({
    required this.name,
    required this.signPublic,
    required this.boxPublic,
    this.photo,
  });

  final String name;
  final Uint8List signPublic;
  final Uint8List boxPublic;
  final Uint8List? photo;

  static const secretBytes = 32;
  static const _maxPhotoSide = 512;

  /// 초대에 넣는 소개와 답으로 보내는 소개는 쓰임을 다르게 적어 잠근다.
  /// 서버가 하나를 다른 자리에 끼워 넣으면 열리지 않는다.
  static const forInvite = 'memory-invite-v1';
  static String forAccept(String inviteId) => 'memory-accept-v1 $inviteId';

  /// 서명하는 글. 비밀 값도 넣어서, 받은 소개를 다른 초대에 옮겨 쓸 수 없다.
  static String _signed(
    Sodium sodium,
    Uint8List secret,
    String use,
    String intro,
  ) => [
    'memory-intro-v1',
    use,
    encodeId(sodium.crypto.genericHash(message: secret, outLen: 32)),
    intro,
  ].join('\n');

  /// [me]는 이 소개의 주인이다.
  Uint8List seal(Identity me, Uint8List secret, String use) {
    final sodium = me.sodium;
    final intro = jsonEncode({
      'name': name,
      'sign': encodeId(signPublic),
      'box': encodeId(boxPublic),
      if (photo case final photo?) 'photo': base64.encode(photo),
    });
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final nonce = sodium.randombytes.buf(aead.nonceBytes);
    final sealed = _withKey(
      sodium,
      secret,
      (key) => aead.encrypt(
        message: utf8.encode(
          jsonEncode({
            'v': 1,
            'intro': intro,
            'signature': encodeId(me.sign(_signed(sodium, secret, use, intro))),
          }),
        ),
        nonce: nonce,
        key: key,
        additionalData: utf8.encode(use),
      ),
    );
    return Uint8List.fromList([...nonce, ...sealed]);
  }

  /// 비밀 값이 맞고, 안에 든 열쇠의 이름표가 서버가 말한 [uid]와 같고, 그 열쇠로
  /// 서명했을 때만 연다.
  /// 아니면 [FormatException].
  static Intro open(
    Sodium sodium,
    Uint8List sealed,
    Uint8List secret,
    String use, {
    required String uid,
  }) {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    if (sealed.length < aead.nonceBytes + aead.aBytes) {
      throw const FormatException('Too short');
    }
    final Uint8List plain;
    try {
      plain = _withKey(
        sodium,
        secret,
        (key) => aead.decrypt(
          cipherText: Uint8List.sublistView(sealed, aead.nonceBytes),
          nonce: Uint8List.sublistView(sealed, 0, aead.nonceBytes),
          key: key,
          additionalData: utf8.encode(use),
        ),
      );
    } on SodiumException {
      throw const FormatException('Does not open');
    }
    final (text, signature) = switch (jsonDecode(utf8.decode(plain))) {
      {
        'v': 1,
        'intro': final String intro,
        'signature': final String signature,
      } =>
        (intro, decodeId(signature, sodium.crypto.sign.bytes)),
      _ => throw const FormatException('Unknown intro'),
    };
    if (jsonDecode(text)
        case {
              'name': final String name,
              'sign': final String sign,
              'box': final String box,
            } &&
            final Map<String, dynamic> map) {
      final clean = cleanName(name);
      final signPublic = decodeId(sign, 32);
      if (clean.isEmpty || uidOf(sodium, signPublic) != uid) {
        throw const FormatException('Wrong person');
      }
      if (!sodium.crypto.sign.verifyDetached(
        message: utf8.encode(_signed(sodium, secret, use, text)),
        signature: signature,
        publicKey: signPublic,
      )) {
        throw const FormatException('Not signed by its owner');
      }
      return Intro(
        name: clean,
        signPublic: signPublic,
        boxPublic: decodeId(box, 32),
        photo: switch (map['photo']) {
          final String photo => _checkPhoto(base64.decode(photo)),
          _ => null,
        },
      );
    }
    throw const FormatException('Unknown intro');
  }

  /// 펼치면 아주 커지는 그림과 깨진 그림을 막는다. 그런 사진은 없는 것으로 친다.
  static Uint8List? _checkPhoto(Uint8List bytes) {
    try {
      final info = img.JpegDecoder().startDecode(bytes);
      return info != null &&
              info.width <= _maxPhotoSide &&
              info.height <= _maxPhotoSide
          ? bytes
          : null;
    } on Object {
      // 깨진 그림에 어떤 오류가 날지 부품이 정해 두지 않았다.
      return null;
    }
  }

  static T _withKey<T>(
    Sodium sodium,
    Uint8List secret,
    T Function(SecureKey) use,
  ) {
    final key = sodium.secureCopy(secret);
    try {
      return use(key);
    } finally {
      key.dispose();
    }
  }
}

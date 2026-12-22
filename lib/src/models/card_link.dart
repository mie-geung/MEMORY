import 'dart:typed_data';

import '../crypto/identity.dart';
import 'memory_link.dart';

/// 앱 밖으로 보낸 사진의 링크. 여는 열쇠는 # 뒤에 있어서 서버로 가지 않는다.
class CardLink implements MemoryLink {
  const CardLink(this.id, this.key);

  @override
  final String id;

  /// 링크가 잘려서 쓸 수 없으면 null.
  final Uint8List? key;

  Uri on(Uri server) =>
      server.replace(path: '/l/$id', fragment: encodeId(key!));

  /// 복사한 글 속에 섞여 있어도 찾는다. 다른 서버의 링크이거나 없으면 null.
  /// 뒤가 잘렸거나 글자가 더 붙었으면 열쇠 없이 준다. 다른 앱이 # 앞에 붙인
  /// ?fbclid=… 같은 것은 무시한다.
  static CardLink? find(String text, Uri server) {
    final match = RegExp(
      '(?:${RegExp.escape(server.origin)}|memory:/)'
      r'/l/([\w-]*)(?:\?[^\s#]*)?(?:#([\w-]*))?',
    ).firstMatch(text);
    if (match == null) return null;
    final id = match[1]!;
    try {
      decodeId(id, 16);
      return CardLink(id, decodeId(match[2] ?? '', 32));
    } on FormatException {
      return CardLink(id, null);
    }
  }
}

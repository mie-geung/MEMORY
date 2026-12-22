import 'card_link.dart';
import 'friend.dart';

/// 앱을 여는 링크. 친구 초대([InviteLink])이거나 사진([CardLink])이다.
abstract interface class MemoryLink {
  String get id;

  /// 글 속에서 찾는다. 없으면 null.
  static MemoryLink? find(String text, Uri server) =>
      InviteLink.find(text, server) ?? CardLink.find(text, server);
}

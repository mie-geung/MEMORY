import 'dart:typed_data';

import 'package:characters/characters.dart';

import '../crypto/identity.dart';
import 'memory_link.dart';

const maxNameLength = 20;

/// 이름에서 줄바꿈, 보이지 않는 글자, 글 방향을 뒤집는 글자를 빼고 길이를 맞춘다.
/// 내 이름과 받은 이름에 똑같이 쓴다. 눈에 보이는 것이 없으면 빈 글이다.
String cleanName(String text) {
  final clean = text
      .replaceAll(_hidden, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .characters
      .take(maxNameLength)
      .map((c) => String.fromCharCodes(c.runes.take(_maxCodesInLetter)))
      .join()
      .trim();
  return _visible.hasMatch(clean) ? clean : '';
}

/// 빈칸처럼 보이는 글자(한글 채움 글자, 빈 점자)도 뺀다.
final _hidden = RegExp(
  r'[\p{Cc}\u00AD\u034F\u061C\u115F\u1160\u180E\u200B\u200E\u200F'
  r'\u2028-\u202E\u2060-\u206F\u2800\u3164\uFEFF\uFFA0]',
  unicode: true,
);

/// 이모지를 잇는 글자(U+200D)는 남기지만, 그런 것만 있으면 이름이 아니다.
final _visible = RegExp(r'[^\p{C}\p{M}\p{Z}]', unicode: true);

/// 한 글자에 기호를 끝없이 붙이지 못하게 한다. 가장 긴 가족 이모지는 들어간다.
const _maxCodesInLetter = 16;

/// 나. 서버는 이 이름과 사진을 모른다.
class Me {
  const Me({required this.name, this.photo, this.version = 0});

  final String name;
  final Uint8List? photo;

  /// 마지막으로 바꾼 때(밀리초). 친구들은 이것이 더 큰 것만 받아들인다.
  final int version;
}

enum FriendState { friend, ended, blocked }

class Friend {
  const Friend({
    required this.uid,
    required this.signPublic,
    required this.boxPublic,
    required this.name,
    required this.addedAt,
    this.nickname,
    this.photo,
    this.state = FriendState.friend,
    this.lastAt,
  });

  final String uid;
  final Uint8List signPublic;
  final Uint8List boxPublic;

  /// 친구가 정한 이름.
  final String name;

  /// 내가 바꿔 부르는 이름. 나만 본다.
  final String? nickname;
  final Uint8List? photo;
  final FriendState state;
  final DateTime addedAt;

  /// 마지막으로 사진을 주고받은 때.
  final DateTime? lastAt;

  String get shownName => nickname ?? name;
}

/// 초대 링크. 비밀 값은 # 뒤에 있어서 서버로 가지 않는다.
class InviteLink implements MemoryLink {
  const InviteLink(this.id, this.secret);

  @override
  final String id;
  final Uint8List secret;

  Uri on(Uri server) =>
      server.replace(path: '/i/$id', fragment: encodeId(secret));

  /// 복사한 글 속에 링크가 섞여 있어도 찾는다. 다른 서버의 링크이거나 없으면 null.
  static InviteLink? find(String text, Uri server) {
    final match = RegExp(
      '(?:${RegExp.escape(server.origin)}|memory:/)'
      r'/i/([\w-]{22})(?:\?[^\s#]*)?#([\w-]{43})(?![\w-])',
    ).firstMatch(text);
    if (match == null) return null;
    try {
      decodeId(match[1]!, 16);
      return InviteLink(match[1]!, decodeId(match[2]!, 32));
    } on FormatException {
      return null;
    }
  }
}

/// 내가 만든 초대.
class Invite {
  const Invite({
    required this.link,
    required this.expiresAt,
    this.shared = false,
  });

  final InviteLink link;
  final DateTime expiresAt;

  /// 링크를 이미 누군가에게 보냈다. 다음 사람에게는 새 초대를 만든다.
  final bool shared;
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sodium/sodium.dart';

import '../crypto/identity.dart';
import '../crypto/intro.dart';
import '../data/friend_repository.dart';
import '../data/key_store.dart';
import '../models/friend.dart';
import '../net/post_office.dart';

/// 받은 초대를 열어 본 것. 누르기 전에는 아직 친구가 아니다.
typedef Invitation = ({InviteLink link, String owner, Intro intro});

/// 나와 친구들. 서버와 이야기하는 일도 여기서 시작한다.
class Friends extends ChangeNotifier {
  Friends._(this._sodium, this._keys, this._repository, this._connect);

  /// 열쇠와 기록을 읽는다. 열쇠를 읽지 못하면 오류를 그대로 던진다.
  /// 없는 것으로 치면 멀쩡한 열쇠를 새것으로 덮어쓰게 된다.
  static Future<Friends> open(
    Sodium sodium,
    KeyStore keys,
    FriendRepository repository, {
    PostOffice Function(Identity) connect = PostOffice.new,
  }) async {
    final friends = Friends._(sodium, keys, repository, connect);
    friends._me = await repository.me();
    final key = await keys.read();
    if (friends._me == null) {
      // 앱을 지웠다 다시 깔면 iPhone에 옛 열쇠만 남는다.
      if (key != null) await keys.delete();
    } else if (key != null) {
      friends._post = connect(Identity.decode(sodium, key));
    }
    await friends._load();
    return friends;
  }

  final Sodium _sodium;
  final KeyStore _keys;
  final FriendRepository _repository;
  final PostOffice Function(Identity) _connect;

  Me? _me;
  PostOffice? _post;
  List<Friend> _all = [];
  final _joined = <String, Friend>{};
  Future<void>? _syncing;

  /// 아직 이름을 정하지 않았으면 null.
  Me? get me => _me;

  /// 이름은 있는데 열쇠가 없다. 다른 휴대폰의 백업으로 옮겨 온 경우다.
  bool get keyLost => _me != null && _post == null;

  bool get ready => _post != null;

  Uri get server => _post?.server ?? memoryServer;

  List<Friend> get friends => [
    for (final f in _all)
      if (f.state == FriendState.friend) f,
  ];

  /// 이번에 앱을 켠 뒤 내 초대 [inviteId]로 친구가 된 사람.
  Friend? joinedBy(String inviteId) => _joined[inviteId];

  Friend? _find(String uid) {
    for (final f in _all) {
      if (f.uid == uid) return f;
    }
    return null;
  }

  Future<void> _load() async {
    _all = await _repository.friends();
    notifyListeners();
  }

  /// 이름표를 새로 만들어 시작한다. 인터넷이 없어도 된다.
  Future<void> start(Me me) async {
    final identity = Identity.create(_sodium);
    // 열쇠를 먼저 넣는다. 도중에 꺼지면 다음에 켤 때 처음부터 다시 한다.
    await _keys.write(identity.encode());
    await _repository.start(me);
    _me = me;
    _post?.close();
    _post = _connect(identity);
    await _load();
  }

  Intro get _intro => Intro(
    name: _me!.name,
    signPublic: _identity.signPublic,
    boxPublic: _identity.boxPublic,
    photo: _me!.photo,
  );

  PostOffice get _office => _post ?? (throw StateError('Not started'));
  Identity get _identity => _office.me;

  /// 보여 줄 내 초대. 아직 아무에게도 보내지 않은 것이 있으면 다시 쓴다.
  Future<Invite> invite() async {
    // 앞서 보여 준 QR을 누가 이미 찍었는지 먼저 본다.
    await sync();
    final tomorrow = _office.now().add(const Duration(days: 1));
    for (final invite in await _repository.invites()) {
      if (!invite.shared && invite.expiresAt.isAfter(tomorrow)) return invite;
    }
    final secret = _sodium.randombytes.buf(Intro.secretBytes);
    final answer = await _office.send('POST', '/v1/invites', {
      'sealed': base64.encode(_intro.seal(_sodium, secret, Intro.forInvite)),
    });
    final (id, expires) = switch (answer) {
      {'id': final String id, 'expires_at': final int at} => (id, at),
      _ => throw const PostError(PostError.offline),
    };
    final invite = Invite(
      link: InviteLink(id, secret),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires * 1000),
    );
    // 비밀 값을 저장한 뒤에만 화면에 보여 준다.
    await _repository.addInvite(invite);
    return invite;
  }

  Future<void> setShared(Invite invite, {required bool shared}) =>
      _repository.setShared(invite.link.id, shared: shared);

  /// 받은 초대를 연다. 열 수 없는 까닭은 [PostError]로 알려 준다.
  Future<Invitation> read(InviteLink link) async {
    final answer = await _office.send('GET', '/v1/invites/${link.id}');
    final (owner, sealed) = _sealed(answer, 'owner');
    if (owner == _identity.uid) throw const PostError('own_invite');
    final Intro intro;
    try {
      intro = Intro.open(
        _sodium,
        sealed,
        link.secret,
        Intro.forInvite,
        uid: owner,
      );
    } on FormatException {
      throw const PostError(brokenInvite);
    }
    final invitation = (link: link, owner: owner, intro: intro);
    switch (_find(owner)?.state) {
      case FriendState.friend:
        // 상대가 나를 끊었다가 다시 초대했을 수 있다. 이미 친구로 지내기로 한
        // 사람이므로 묻지 않고 이어 둔다.
        await accept(invitation);
        throw const PostError('already_friends');
      case FriendState.blocked:
        throw PostError('you_blocked', uid: owner);
      case FriendState.ended || null:
        return invitation;
    }
  }

  /// 잠긴 소개가 열리지 않는다. 링크가 잘렸거나 누군가 내용을 바꿨다.
  static const brokenInvite = 'broken_invite';

  /// 친구가 된다. [PostError.offline]처럼 다시 해 볼 수 있는 오류면, 적어 두었다가
  /// 다음 [sync] 때 이어서 한다.
  Future<void> accept(Invitation invitation) async {
    final (:link, :owner, :intro) = invitation;
    final sealed = _intro.seal(_sodium, link.secret, Intro.forAccept(link.id));
    // 답을 받기 전에 앱이 꺼져도 서버에만 친구로 남지 않게 먼저 적는다.
    await _repository.addAccept((
      link: link,
      owner: owner,
      // 상대의 소개다. 내 소개는 다시 보낼 때 새로 잠근다.
      sealed: intro.seal(_sodium, link.secret, Intro.forInvite),
    ));
    await _accept(link, owner, intro, sealed);
  }

  Future<void> _accept(
    InviteLink link,
    String owner,
    Intro intro,
    Uint8List sealed,
  ) async {
    try {
      await _office.send('POST', '/v1/invites/${link.id}/accept', {
        'sealed': base64.encode(sealed),
      });
    } on PostError catch (e) {
      // 서버에는 이미 친구인데 이 휴대폰에만 없으면 여기서 채운다.
      if (e.code != 'already_friends') {
        if (!e.canRetry) await _repository.deleteAccept(link.id);
        rethrow;
      }
    }
    await _repository.addFriend(owner, intro, link.id);
    await _load();
  }

  /// 못 끝낸 수락을 다시 보내고 우편함을 확인한다. 여러 번 불러도 한 번에 하나만 돈다.
  Future<void> sync() =>
      _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    for (final pending in await _repository.accepts()) {
      try {
        final intro = Intro.open(
          _sodium,
          pending.sealed,
          pending.link.secret,
          Intro.forInvite,
          uid: pending.owner,
        );
        await _accept(
          pending.link,
          pending.owner,
          intro,
          _intro.seal(
            _sodium,
            pending.link.secret,
            Intro.forAccept(pending.link.id),
          ),
        );
      } on PostError catch (e) {
        if (e.canRetry) rethrow;
      }
    }

    var after = '0';
    while (true) {
      final box = await _office.send('GET', '/v1/inbox?after=$after');
      final items = box['items'];
      if (items is! List) throw const PostError(PostError.offline);
      for (final item in items) {
        if (item is! Map<String, dynamic>) {
          throw const PostError(PostError.offline);
        }
        after = item['id'] as String;
        if (item['kind'] == 'accept') await _receiveAccept(item);
      }
      if (box['more'] != true || items.isEmpty) break;
    }
    // 여기까지 왔으면 한 시간 전에 끝난 초대의 답은 모두 받았다. 서버와 이야기한
    // 뒤라서 휴대폰 시계가 틀려도 시각이 맞다.
    await _repository.deleteInvitesBefore(
      _office.now().subtract(const Duration(hours: 1)),
    );
  }

  /// 누군가 내 초대를 수락했다. 소개가 열리지 않으면 친구로 넣지 않고 서버에서도 끊는다.
  Future<void> _receiveAccept(Map<String, dynamic> item) async {
    final (from, sealed) = _sealed(item, 'from');
    final inviteId = item['mid'] as String;
    final invite = (await _repository.invites())
        .where((i) => i.link.id == inviteId)
        .firstOrNull;
    if (invite == null) {
      final known = _find(from)?.state;
      if (known == null || known == FriendState.ended) {
        await _office.send('DELETE', '/v1/friends/$from');
        return;
      }
      // 지난번에 저장까지 하고 '받았음'만 못 보냈다.
    } else {
      final Intro intro;
      try {
        intro = Intro.open(
          _sodium,
          sealed,
          invite.link.secret,
          Intro.forAccept(inviteId),
          uid: from,
        );
      } on FormatException {
        debugPrint('intro refused');
        await _office.send('DELETE', '/v1/friends/$from');
        return;
      }
      await _repository.addFriend(from, intro, inviteId);
      await _load();
      if (_find(from) case final friend?) _joined[inviteId] = friend;
      notifyListeners();
    }
    await _office.send('POST', '/v1/inbox/${item['id']}/ack');
  }

  static (String, Uint8List) _sealed(Map<String, dynamic> json, String who) {
    if (json case {'sealed': final String sealed}) {
      if (json[who] case final String uid) {
        try {
          decodeId(uid, 16);
          return (uid, base64.decode(sealed));
        } on FormatException {
          // 아래에서 한꺼번에 알린다.
        }
      }
    }
    throw const PostError(PostError.offline);
  }

  /// 서버에서 먼저 끊고 나서 목록에서 뺀다. 연결되지 않으면 아무것도 바뀌지 않는다.
  Future<void> unfriend(Friend friend) => _change(
    'DELETE',
    '/v1/friends/${friend.uid}',
    friend.uid,
    FriendState.ended,
  );

  Future<void> block(Friend friend) => _change(
    'PUT',
    '/v1/blocks/${friend.uid}',
    friend.uid,
    FriendState.blocked,
  );

  /// 차단하기 전에 친구였으므로 다시 친구가 된다.
  Future<void> unblock(String uid) =>
      _change('DELETE', '/v1/blocks/$uid', uid, FriendState.friend);

  Future<void> _change(
    String method,
    String path,
    String uid,
    FriendState state,
  ) async {
    await _office.send(method, path);
    await _repository.setState(uid, state);
    await _load();
  }

  /// 나만 보는 이름. 비우면 친구가 정한 이름으로 돌아간다.
  Future<void> rename(Friend friend, String name) async {
    final clean = cleanName(name);
    await _repository.setNickname(
      friend.uid,
      clean.isEmpty || clean == friend.name ? null : clean,
    );
    await _load();
  }
}

class FriendsScope extends InheritedNotifier<Friends> {
  const FriendsScope({
    super.key,
    required Friends friends,
    required super.child,
  }) : super(notifier: friends);

  static Friends of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FriendsScope>()!.notifier!;

  /// 바뀌어도 다시 그리지 않아도 되는 곳에서 쓴다.
  static Friends read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FriendsScope>()!.notifier!;
}

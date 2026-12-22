import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sodium/sodium.dart';

import '../config.dart';
import '../crypto/identity.dart';
import '../crypto/intro.dart';
import '../data/friend_repository.dart';
import '../data/key_store.dart';
import '../models/friend.dart';
import '../net/post_office.dart';
import 'one_at_a_time.dart';

/// 받은 초대를 열어 본 것. 누르기 전에는 아직 친구가 아니다.
/// [sealed]는 서버에서 받은 그대로의 잠긴 소개다.
typedef Invitation = ({
  InviteLink link,
  String owner,
  Intro intro,
  Uint8List sealed,
});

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
    friends._moved = await repository.setting(_movedKey) != null;
    friends._tellSeen = await repository.setting(_seenKey) != null;
    final key = await keys.read();
    if (friends._me == null) {
      // 앱을 지웠다 다시 깔면 iPhone에 옛 열쇠만 남는다.
      if (key != null) await keys.delete();
    } else if (key != null) {
      friends._post = friends._opened(
        Identity.decode(sodium, key),
        claim: await repository.setting(claimKey) != null,
      );
    }
    await friends._load();
    return friends;
  }

  final Sodium _sodium;
  final KeyStore _keys;
  final FriendRepository _repository;
  final PostOffice Function(Identity) _connect;

  /// 백업을 가져왔고, 서버에서 이름표를 아직 이어받지 않았다.
  static const claimKey = 'claim';
  static const _movedKey = 'moved', _seenKey = 'seen';

  /// 이 휴대폰에만 맞는 것. 백업에 넣지 않는다.
  static const ownKeys = {claimKey, _movedKey};

  PostOffice _opened(Identity me, {bool claim = false}) {
    final post = _connect(me)..onMoved = _onMoved;
    if (claim) post.onClaimed = () => _repository.set(claimKey, null);
    return post;
  }

  /// 다른 휴대폰이 이 이름표를 이어받았다. 주고받을 수 없고 사진만 볼 수 있다.
  bool get moved => _moved;
  bool _moved = false;

  Future<void> _onMoved() async {
    if (_moved) return;
    _moved = true;
    await _repository.set(_movedKey, '1');
    notifyListeners();
  }

  /// 받은 사진을 열면 보낸 친구에게 알릴지. 처음에는 꺼져 있다.
  bool get tellSeen => _tellSeen;
  bool _tellSeen = false;

  Future<void> setTellSeen(bool value) async {
    await _repository.set(_seenKey, value ? '1' : null);
    _tellSeen = value;
    notifyListeners();
  }

  /// 이름이나 사진을 바꾼다. 친구들에게는 [Mail.tell]이 알린다.
  Future<void> change(String name, Uint8List? photo) async {
    final now = office.now().millisecondsSinceEpoch;
    final last = _me!.version;
    final me = Me(
      name: name,
      photo: photo,
      version: now > last ? now : last + 1,
    );
    await _repository.setMe(me);
    await _repository.retireInvites();
    _me = me;
    notifyListeners();
  }

  /// 바뀐 내 이름과 사진을 아직 모르는 친구들.
  Future<List<Friend>> untold() async => [
    for (final uid in await _repository.untold(_me!.version)) ?find(uid),
  ];

  Future<void> setTold(Iterable<Friend> to, int version) =>
      _repository.setTold([for (final f in to) f.uid], version);

  /// 친구가 바꾼 이름과 사진을 적는다. 믿을 수 없으면 [FormatException].
  Future<void> receiveProfile(
    Friend from,
    Map<String, dynamic> json,
    int version,
  ) async {
    final name = cleanName('${json['name'] ?? ''}');
    if (json['v'] != 1 || name.isEmpty) {
      throw const FormatException('Bad profile');
    }
    final photo = switch (json['photo']) {
      final String photo => Intro.checkPhoto(base64.decode(photo)),
      _ => null,
    };
    await _repository.setProfile(from.uid, name, photo, version);
    await _load();
  }

  List<Friend> get blocked => [
    for (final f in _all)
      if (f.state == FriendState.blocked) f,
  ];

  Me? _me;
  PostOffice? _post;
  List<Friend> _all = [];
  final _joined = <String, Friend>{};

  /// 아직 이름을 정하지 않았으면 null.
  Me? get me => _me;

  /// 이름은 있는데 열쇠가 없다. 다른 휴대폰의 백업으로 옮겨 온 경우다.
  bool get keyLost => _me != null && _post == null;

  bool get ready => _post != null;

  Uri get server => _post?.server ?? Config.serverUri();

  List<Friend> get friends => [
    for (final f in _all)
      if (f.state == FriendState.friend) f,
  ];

  /// 이번에 앱을 켠 뒤 내 초대 [inviteId]로 친구가 된 사람.
  Friend? joinedBy(String inviteId) => _joined[inviteId];

  /// 끊거나 차단한 사람도 찾는다. 받은 사진에 이름을 적을 때 쓴다.
  Friend? find(String uid) {
    for (final f in _all) {
      if (f.uid == uid) return f;
    }
    return null;
  }

  /// 사진을 주고받은 때가 바뀌었다.
  Future<void> refresh() => _load();

  Future<void> _load() async {
    _all = await _repository.friends();
    notifyListeners();
  }

  /// 이름표를 새로 만들어 시작한다. 인터넷이 없어도 된다.
  Future<void> start(Me me) async {
    final identity = Identity.create(_sodium);
    // 어디서 꺼져도 새 열쇠와 옛 친구가 섞이지 않는 순서다. 처음 시작하다 꺼지면
    // 이름이 없어 다음에 켤 때 열쇠를 지우고 처음부터 다시 한다.
    await _repository.endAll();
    await _keys.write(identity.encode());
    await _repository.set(_movedKey, null);
    await _repository.set(claimKey, null);
    await _repository.setMe(me);
    _me = me;
    _moved = false;
    _post?.close();
    _post = _opened(identity);
    await _load();
  }

  Intro get _intro => Intro(
    name: _me!.name,
    signPublic: _identity.signPublic,
    boxPublic: _identity.boxPublic,
    photo: _me!.photo,
  );

  /// 서버와 더는 이야기하지 않는다.
  void stop() => _post?.close();

  PostOffice get office => _post ?? (throw StateError('Not started'));
  Identity get _identity => office.me;

  /// 보여 줄 내 초대. 아직 아무에게도 보내지 않은 것이 있으면 다시 쓴다.
  Future<Invite> invite() async {
    // 앞서 보여 준 QR을 누가 이미 찍었는지 먼저 본다.
    await sync();
    final tomorrow = office.now().add(const Duration(days: 1));
    for (final invite in await _repository.invites()) {
      if (!invite.shared && invite.expiresAt.isAfter(tomorrow)) return invite;
    }
    final secret = _sodium.randombytes.buf(Intro.secretBytes);
    final answer = await office.send('POST', '/v1/invites', {
      'sealed': base64.encode(_intro.seal(_identity, secret, Intro.forInvite)),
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

  /// 앱 밖으로 보내는 사진에 넣는 소개. 얼굴 사진은 넣지 않는다.
  Uint8List introduce(Uint8List secret, String use) => Intro(
    name: _me!.name,
    signPublic: _identity.signPublic,
    boxPublic: _identity.boxPublic,
  ).seal(_identity, secret, use);

  /// 초대를 잊는다. 그 뒤에 수락한 사람은 친구가 되지 않는다.
  Future<void> dropInvite(String id) => _repository.deleteInvite(id);

  /// 받은 초대를 연다. 열 수 없는 까닭은 [PostError]로 알려 준다.
  Future<Invitation> read(InviteLink link) async {
    final answer = await office.send('GET', '/v1/invites/${link.id}');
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
    final invitation = (link: link, owner: owner, intro: intro, sealed: sealed);
    switch (find(owner)?.state) {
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
    final (:link, :owner, :intro, :sealed) = invitation;
    // 답을 받기 전에 앱이 꺼져도 서버에만 친구로 남지 않게 먼저 적는다.
    await _repository.addAccept((link: link, owner: owner, sealed: sealed));
    await _accept(link, owner, intro);
  }

  Future<void> _accept(InviteLink link, String owner, Intro intro) async {
    final sealed = _intro.seal(
      _identity,
      link.secret,
      Intro.forAccept(link.id),
    );
    try {
      await office.send('POST', '/v1/invites/${link.id}/accept', {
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

  /// 수락을 눌렀지만 아직 끝내지 못한 사람인지. 서버에서는 이미 친구일 수 있다.
  Future<bool> isJoining(String uid) async =>
      (await _repository.accepts()).any((a) => a.owner == uid);

  /// 못 끝낸 수락을 다시 보내고 우편함을 확인한다. 도는 중에 부르면 끝난 뒤 한 번 더 한다.
  /// 친구가 보낸 봉투는 열지 않고 돌려준다. '받았음'을 보내기 전까지 서버에 남는다.
  Future<List<Map<String, dynamic>>> sync() => _syncing();
  late final _syncing = OneAtATime(_sync);

  Future<List<Map<String, dynamic>>> _sync() async {
    final envelopes = <Map<String, dynamic>>[];
    for (final pending in await _repository.accepts()) {
      try {
        final intro = Intro.open(
          _sodium,
          pending.sealed,
          pending.link.secret,
          Intro.forInvite,
          uid: pending.owner,
        );
        await _accept(pending.link, pending.owner, intro);
      } on PostError catch (e) {
        if (e.code == PostError.offline) rethrow;
        // 서버가 가득 찼어도 우편함은 연다. 받아야 서버에 자리가 난다.
        debugPrint('accept failed: ${e.code}');
      }
    }

    var after = '0';
    while (true) {
      final box = await office.send('GET', '/v1/inbox?after=$after');
      final items = box['items'];
      if (items is! List) throw const PostError(PostError.offline);
      for (final item in items) {
        if (item case {'id': final String id, 'mid': final String mid}) {
          after = id;
          switch (item['kind']) {
            case 'accept':
              await _receiveAccept(item as Map<String, dynamic>, mid);
            case 'envelope':
              envelopes.add(item as Map<String, dynamic>);
          }
        } else {
          throw const PostError(PostError.offline);
        }
      }
      if (box['more'] != true || items.isEmpty) break;
    }
    // 여기까지 왔으면 한 시간 전에 끝난 초대의 답은 모두 받았다. 서버와 이야기한
    // 뒤라서 휴대폰 시계가 틀려도 시각이 맞다.
    await _repository.deleteInvitesBefore(
      office.now().subtract(const Duration(hours: 1)),
    );
    return envelopes;
  }

  /// 누군가 내 초대를 수락했다. 소개가 열리지 않으면 친구로 넣지 않고 서버에서도 끊는다.
  Future<void> _receiveAccept(
    Map<String, dynamic> item,
    String inviteId,
  ) async {
    final (from, sealed) = _sealed(item, 'from');
    final invite = (await _repository.invites())
        .where((i) => i.link.id == inviteId)
        .firstOrNull;
    if (invite == null) {
      final known = find(from)?.state;
      if (known == null || known == FriendState.ended) {
        await office.send('DELETE', '/v1/friends/$from');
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
        await office.send('DELETE', '/v1/friends/$from');
        return;
      }
      await _repository.addFriend(from, intro, inviteId);
      await _load();
      if (find(from) case final friend?) _joined[inviteId] = friend;
      notifyListeners();
    }
    await office.send('POST', '/v1/inbox/${item['id']}/ack');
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
    await office.send(method, path);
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

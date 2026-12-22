import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../crypto/intro.dart';
import '../models/friend.dart';

/// 내가 수락했지만 서버의 답을 아직 못 받은 초대.
typedef PendingAccept = ({InviteLink link, String owner, Uint8List sealed});

/// 나, 친구, 초대의 기록.
class FriendRepository {
  FriendRepository(this._db);

  final Database _db;

  Future<Me?> me() async => switch (await _db.query('me')) {
    [final row] => Me(
      name: row['name']! as String,
      photo: row['photo'] as Uint8List?,
    ),
    _ => null,
  };

  /// 옛 이름표로 맺은 친구와 초대를 끝낸다. 새 이름표로는 쓸 수 없다.
  Future<void> endAll() => _db.transaction((txn) async {
    await txn.update('friends', {'state': FriendState.ended.name});
    await txn.delete('invites');
    await txn.delete('accepts');
  });

  Future<void> setMe(Me me) => _db.insert('me', {
    'id': 1,
    'name': me.name,
    'photo': me.photo,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// 끊거나 차단한 사람까지 모두. 최근에 주고받은 사람부터.
  Future<List<Friend>> friends() async => [
    for (final r in await _db.query(
      'friends',
      orderBy: 'coalesce(last_at, added_at) DESC, uid',
    ))
      Friend(
        uid: r['uid']! as String,
        signPublic: r['sign_pub']! as Uint8List,
        boxPublic: r['box_pub']! as Uint8List,
        name: r['name']! as String,
        nickname: r['nickname'] as String?,
        photo: r['photo'] as Uint8List?,
        state: FriendState.values.byName(r['state']! as String),
        addedAt: _time(r['added_at']! as int),
        lastAt: switch (r['last_at']) {
          final int at => _time(at),
          _ => null,
        },
      ),
  ];

  /// 친구를 넣고, 쓴 초대를 한 묶음으로 지운다. 다시 맺은 친구는 내가 바꿔 부르던
  /// 이름과 주고받은 날을 그대로 둔다.
  Future<void> addFriend(String uid, Intro intro, String inviteId) =>
      _db.transaction((txn) async {
        final row = {
          'sign_pub': intro.signPublic,
          'box_pub': intro.boxPublic,
          'name': intro.name,
          'photo': intro.photo,
          'state': FriendState.friend.name,
        };
        final known = await txn.update(
          'friends',
          row,
          where: 'uid = ?',
          whereArgs: [uid],
        );
        if (known == 0) {
          await txn.insert('friends', {
            ...row,
            'uid': uid,
            'added_at': DateTime.now().millisecondsSinceEpoch,
          });
        }
        await txn.delete('invites', where: 'id = ?', whereArgs: [inviteId]);
        await txn.delete('accepts', where: 'id = ?', whereArgs: [inviteId]);
      });

  Future<void> setState(String uid, FriendState state) => _db.update(
    'friends',
    {'state': state.name},
    where: 'uid = ?',
    whereArgs: [uid],
  );

  Future<void> setNickname(String uid, String? nickname) => _db.update(
    'friends',
    {'nickname': nickname},
    where: 'uid = ?',
    whereArgs: [uid],
  );

  Future<List<Invite>> invites() async => [
    for (final r in await _db.query('invites', orderBy: 'expires_at DESC'))
      Invite(
        link: InviteLink(r['id']! as String, r['secret']! as Uint8List),
        expiresAt: _time(r['expires_at']! as int),
        shared: r['shared'] == 1,
      ),
  ];

  Future<void> addInvite(Invite invite) => _db.insert('invites', {
    'id': invite.link.id,
    'secret': invite.link.secret,
    'expires_at': invite.expiresAt.millisecondsSinceEpoch,
  });

  Future<void> setShared(String id, {required bool shared}) => _db.update(
    'invites',
    {'shared': shared ? 1 : 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> deleteInvite(String id) =>
      _db.delete('invites', where: 'id = ?', whereArgs: [id]);

  Future<void> deleteInvitesBefore(DateTime time) => _db.delete(
    'invites',
    where: 'expires_at < ?',
    whereArgs: [time.millisecondsSinceEpoch],
  );

  Future<List<PendingAccept>> accepts() async => [
    for (final r in await _db.query('accepts'))
      (
        link: InviteLink(r['id']! as String, r['secret']! as Uint8List),
        owner: r['owner']! as String,
        sealed: r['sealed']! as Uint8List,
      ),
  ];

  Future<void> addAccept(PendingAccept a) => _db.insert('accepts', {
    'id': a.link.id,
    'secret': a.link.secret,
    'owner': a.owner,
    'sealed': a.sealed,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> deleteAccept(String id) =>
      _db.delete('accepts', where: 'id = ?', whereArgs: [id]);

  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
}

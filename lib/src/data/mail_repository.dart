import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';

/// 아직 다 보내지 못한 사진 하나. 받는 사람이 여럿이어도 꾸러미는 하나다.
class Outgoing {
  const Outgoing({
    required this.mid,
    required this.cardId,
    required this.key,
    required this.addedAt,
    required this.nextAt,
    this.tries = 0,
    this.blob,
    this.uploaded = false,
  });

  final String mid;
  final String cardId;
  final Uint8List key;

  /// 보내기를 누른 때. 30일이 지나면 그만둔다.
  final DateTime addedAt;

  /// 이때부터 보낸다. 되돌리기 5초와 다시 시도할 간격이 여기에 들어간다.
  /// 더는 스스로 보내지 않으면 null.
  final DateTime? nextAt;
  final int tries;

  /// 서버에 잡아 둔 자리.
  final String? blob;
  final bool uploaded;

  String get file => fileOf(mid);

  /// 잠근 꾸러미를 두는 파일. 다시 보낼 때도 같은 것을 써서 서버 자리를 아낀다.
  static String fileOf(String mid) => '$filePrefix$mid';
  static const filePrefix = 'send_';
}

/// 보낼 것과 받은 것의 기록.
class MailRepository {
  MailRepository(this._db);

  final Database _db;

  /// 보낼 것과 받는 사람을 한 묶음으로 적는다. 카드가 그사이 지워졌으면 false.
  Future<bool> add(Outgoing o, Iterable<String> to) =>
      _db.transaction((txn) async {
        final card = await txn.update(
          'cards',
          {'is_draft': 0},
          where: 'id = ? AND peer IS NULL',
          whereArgs: [o.cardId],
        );
        if (card == 0) return false;
        await txn.insert('outbox', {
          'mid': o.mid,
          'card_id': o.cardId,
          'key': o.key,
          'added_at': _ms(o.addedAt),
          'next_at': _ms(o.nextAt!),
        });
        for (final uid in to) {
          await txn.insert('deliveries', {
            'card_id': o.cardId,
            'uid': uid,
            'mid': o.mid,
            'state': DeliveryState.waiting.name,
            'at': _ms(o.addedAt),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        return true;
      });

  Future<List<Outgoing>> waiting() async => [
    for (final r in await _db.query(
      'outbox',
      where: 'next_at IS NOT NULL',
      orderBy: 'next_at, added_at',
    ))
      _outgoing(r),
  ];

  Future<Outgoing?> find(String mid) async =>
      switch (await _db.query('outbox', where: 'mid = ?', whereArgs: [mid])) {
        [final row] => _outgoing(row),
        _ => null,
      };

  static Outgoing _outgoing(Map<String, Object?> r) => Outgoing(
    mid: r['mid']! as String,
    cardId: r['card_id']! as String,
    key: r['key']! as Uint8List,
    addedAt: _time(r['added_at']! as int),
    nextAt: switch (r['next_at']) {
      final int at => _time(at),
      _ => null,
    },
    tries: r['tries']! as int,
    blob: r['blob'] as String?,
    uploaded: r['uploaded'] == 1,
  );

  Future<void> _update(String mid, Map<String, Object?> values) =>
      _db.update('outbox', values, where: 'mid = ?', whereArgs: [mid]);

  Future<void> setBlob(String mid, String? blob, {bool uploaded = false}) =>
      _update(mid, {'blob': blob, 'uploaded': uploaded ? 1 : 0});

  Future<void> setKey(String mid, Uint8List key) =>
      _update(mid, {'key': key, 'blob': null, 'uploaded': 0});

  Future<void> delay(String mid, int tries, DateTime nextAt) =>
      _update(mid, {'tries': tries, 'next_at': _ms(nextAt)});

  /// 기다리던 것을 바로 보내게 한다. [except]는 아직 되돌릴 수 있는 것.
  Future<void> hurry(DateTime now, {Set<String> except = const {}}) =>
      _db.update(
        'outbox',
        {'next_at': _ms(now)},
        where:
            'next_at IS NOT NULL AND mid NOT IN '
            '(${List.filled(except.length, '?').join(',')})',
        whereArgs: [...except],
      );

  /// 되돌리기. 받는 사람까지 없던 일로 한다.
  Future<void> cancel(String mid) => _db.transaction((txn) async {
    await txn.delete('outbox', where: 'mid = ?', whereArgs: [mid]);
    await txn.delete('deliveries', where: 'mid = ?', whereArgs: [mid]);
  });

  Future<List<String>> waitingFor(String mid) async => [
    for (final r in await _db.query(
      'deliveries',
      columns: ['uid'],
      where: 'mid = ? AND state = ?',
      whereArgs: [mid, DeliveryState.waiting.name],
    ))
      r['uid']! as String,
  ];

  /// 결과를 적는다. 기다리는 사람이 더 없으면 대기열에서 빼고 true를 준다.
  /// 못 받은 사람이 있으면 다시 누를 때 같은 번호로 보내게 줄만 남긴다.
  Future<bool> settle(
    String mid,
    Map<String, DeliveryState> results,
    DateTime at,
  ) => _db.transaction((txn) async {
    for (final MapEntry(key: uid, value: state) in results.entries) {
      await txn.update(
        'deliveries',
        {'state': state.name, 'at': _ms(at)},
        where: 'mid = ? AND uid = ?',
        whereArgs: [mid, uid],
      );
      if (state == DeliveryState.sent) {
        await txn.update(
          'friends',
          {'last_at': _ms(at)},
          where: 'uid = ?',
          whereArgs: [uid],
        );
      }
    }
    final left = {
      for (final r in await txn.query(
        'deliveries',
        columns: ['state'],
        where: 'mid = ?',
        whereArgs: [mid],
      ))
        r['state'],
    };
    if (left.contains(DeliveryState.waiting.name)) return false;
    if (left.contains(DeliveryState.failed.name)) {
      await txn.update(
        'outbox',
        {'next_at': null, 'blob': null, 'uploaded': 0},
        where: 'mid = ?',
        whereArgs: [mid],
      );
    } else {
      await txn.delete('outbox', where: 'mid = ?', whereArgs: [mid]);
    }
    return true;
  });

  /// 보내지 못한 사람에게만 다시 보낸다.
  Future<void> retry(String cardId, DateTime now) => _db.transaction((
    txn,
  ) async {
    await txn.update(
      'deliveries',
      {'state': DeliveryState.waiting.name, 'at': _ms(now)},
      where: 'card_id = ? AND state = ? AND mid IN (SELECT mid FROM outbox)',
      whereArgs: [cardId, DeliveryState.failed.name],
    );
    await txn.update(
      'outbox',
      {'next_at': _ms(now), 'added_at': _ms(now), 'tries': 0},
      where: 'card_id = ? AND next_at IS NULL',
      whereArgs: [cardId],
    );
  });

  Future<bool> hasReceived(String sender, String mid) async => (await _db.query(
    'received',
    where: 'sender = ? AND mid = ?',
    whereArgs: [sender, mid],
  )).isNotEmpty;

  /// 받은 카드와 '받은 적 있음'을 한 묶음으로 적는다. 도중에 꺼져도 사라지거나
  /// 두 장이 되지 않는다.
  Future<void> receive(PhotoCard card, String mid) =>
      _db.transaction((txn) async {
        await txn.insert('received', {
          'sender': card.from,
          'mid': mid,
          'at': _ms(DateTime.now()),
        });
        await txn.insert('cards', card.toRow());
        await txn.update(
          'friends',
          {'last_at': _ms(card.createdAt)},
          where: 'uid = ?',
          whereArgs: [card.from],
        );
      });

  Future<void> forgetReceivedBefore(DateTime time) async {
    for (final table in ['received', 'newer']) {
      await _db.delete(table, where: 'at < ?', whereArgs: [_ms(time)]);
    }
  }

  /// 꾸러미 버전 [known]까지만 아는 이 앱으로는 열 수 없는 것인지.
  Future<bool> isNewer(String sender, String mid, int known) async =>
      (await _db.query(
        'newer',
        where: 'sender = ? AND mid = ? AND known >= ?',
        whereArgs: [sender, mid, known],
      )).isNotEmpty;

  Future<void> addNewer(String sender, String mid, int known) => _db.insert(
    'newer',
    {'sender': sender, 'mid': mid, 'known': known, 'at': _ms(DateTime.now())},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  static int _ms(DateTime t) => t.millisecondsSinceEpoch;
  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
}

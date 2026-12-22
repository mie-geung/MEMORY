import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';
import '../models/reaction.dart';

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

/// 앱 밖으로 보낸 링크. [invite]는 함께 넣은 초대의 번호다.
typedef CardLinkRow = ({
  String id,
  String cardId,
  String? invite,
  DateTime expiresAt,
});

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
        await _queue(txn, o);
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

  static Future<void> _queue(Transaction txn, Outgoing o) =>
      txn.insert('outbox', {
        'mid': o.mid,
        'card_id': o.cardId,
        'key': o.key,
        'added_at': _ms(o.addedAt),
        'next_at': _ms(o.nextAt!),
      });

  /// 그리던 반응을 보낼 것에 넣는다. 카드나 반응이 그사이 지워졌으면 false.
  Future<bool> addReaction(Outgoing o, DateTime at, int weight) =>
      _db.transaction((txn) async {
        final found = await txn.update(
          'reactions',
          {
            'at': _ms(at),
            'state': DeliveryState.waiting.name,
            'weight': weight,
          },
          where: 'id = ? AND at IS NULL',
          whereArgs: [o.mid],
        );
        if (found == 0) return false;
        await _queue(txn, o);
        return true;
      });

  /// 보낼 것 [mid]가 반응이면 그 내용. 카드면 null.
  Future<DrawnReaction?> reaction(String mid) async {
    final rows = await _db.rawQuery(
      'SELECT r.*, c.photo, c.created_at FROM reactions r '
      'JOIN cards c ON c.id = r.card_id WHERE r.id = ?',
      [mid],
    );
    return rows.isEmpty ? null : drawnReaction(rows.single);
  }

  static DrawnReaction drawnReaction(Map<String, Object?> r) {
    final (front, frontMeta) = PhotoCard.decodeSide(r['front']! as String);
    final (back, backMeta) = PhotoCard.decodeSide(r['back']! as String);
    final at = _time(r['created_at']! as int);
    return (
      info: Reaction.fromRow(r),
      drawing: PhotoCard(
        id: r['id']! as String,
        photo: r['photo']! as String,
        createdAt: at,
        updatedAt: at,
        front: front,
        back: back,
        frontMeta: frontMeta,
        backMeta: backMeta,
      ),
    );
  }

  /// 친구 [uid]와 주고받은 카드 가운데 번호가 [ref]인 것. 지운 카드면 null.
  Future<String?> cardOf(String ref, String uid) async {
    final rows = await _db.rawQuery(
      'SELECT card_id FROM deliveries WHERE mid = ?1 AND uid = ?2 '
      'UNION SELECT id FROM cards WHERE mid = ?1 AND peer = ?2 '
      'UNION SELECT l.card_id FROM links l JOIN cards c ON c.id = l.card_id '
      'WHERE l.id = ?1',
      [ref, uid],
    );
    return rows.firstOrNull?['card_id'] as String?;
  }

  /// 한 친구와 한 카드에서 주고받은 반응의 수와, 여는 데 드는 힘을 합한 것.
  Future<({int count, int weight})> reactionTotals(
    String cardId,
    String peer,
  ) async {
    final row = (await _db.rawQuery(
      'SELECT count(*) AS n, coalesce(sum(weight), 0) AS p FROM reactions '
      'WHERE card_id = ? AND peer = ? AND at IS NOT NULL',
      [cardId, peer],
    )).single;
    return (count: row['n']! as int, weight: row['p']! as int);
  }

  /// 받은 반응과 '받은 적 있음'을 한 묶음으로 적는다.
  Future<void> receiveReaction(Reaction r, PhotoCard drawing, int weight) =>
      _db.transaction((txn) async {
        await txn.insert('received', {
          'sender': r.peer,
          'mid': r.id,
          'at': _ms(DateTime.now()),
        });
        // 다른 친구가 같은 번호를 지어 보냈으면 먼저 온 것을 둔다.
        await txn.insert('reactions', {
          ...r.toRow(drawing),
          'weight': weight,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.update(
          'friends',
          {'last_at': _ms(r.at!)},
          where: 'uid = ?',
          whereArgs: [r.peer],
        );
      });

  /// 열어 봤다고 알려 줄 카드의 번호. 보낸 친구마다 묶는다.
  Future<Map<String, List<String>>> receipts() async {
    final all = <String, List<String>>{};
    for (final r in await _db.rawQuery(
      'SELECT c.peer, c.mid FROM cards c JOIN friends f ON f.uid = c.peer '
      "WHERE c.receipt = 0 AND c.mid IS NOT NULL AND f.state = 'friend'",
    )) {
      (all[r['peer']! as String] ??= []).add(r['mid']! as String);
    }
    return all;
  }

  Future<void> setReceiptsSent(String uid, List<String> mids) => _db.update(
    'cards',
    {'receipt': 1},
    where:
        'receipt = 0 AND peer = ? AND mid IN '
        '(${List.filled(mids.length, '?').join(',')})',
    whereArgs: [uid, ...mids],
  );

  /// '열어 봤어요'를 껐다. 아직 보내지 않은 것은 보내지 않는다.
  Future<void> dropReceipts() =>
      _db.update('cards', {'receipt': null}, where: 'receipt = 0');

  /// 친구 [uid]가 내가 보낸 [mids]를 열어 봤다.
  Future<void> setOpenedBy(String uid, List<String> mids, DateTime at) =>
      _db.update(
        'deliveries',
        {'seen_at': _ms(at)},
        where:
            'seen_at IS NULL AND uid = ? AND mid IN '
            '(${List.filled(mids.length, '?').join(',')})',
        whereArgs: [uid, ...mids],
      );

  Future<void> addLink(CardLinkRow link) => _db.insert('links', {
    'id': link.id,
    'card_id': link.cardId,
    'invite': link.invite,
    'expires_at': _ms(link.expiresAt),
  });

  /// 휴대폰의 시계와 상관없이 끝난 것으로 적는다.
  Future<void> expireLink(String id) =>
      _db.update('links', {'expires_at': 0}, where: 'id = ?', whereArgs: [id]);

  /// 내가 만든 링크 [id]의 카드.
  Future<String?> linkedCard(String id) async =>
      (await _db.rawQuery(
            'SELECT l.card_id FROM links l JOIN cards c ON c.id = l.card_id '
            'WHERE l.id = ?',
            [id],
          )).firstOrNull?['card_id']
          as String?;

  Future<void> deleteLink(String id) =>
      _db.delete('links', where: 'id = ?', whereArgs: [id]);

  /// 카드를 지운 뒤에 남은 링크.
  Future<List<CardLinkRow>> orphanLinks() async => [
    for (final r in await _db.query(
      'links',
      where: 'card_id NOT IN (SELECT id FROM cards)',
    ))
      linkOf(r),
  ];

  static CardLinkRow linkOf(Map<String, Object?> r) => (
    id: r['id']! as String,
    cardId: r['card_id']! as String,
    invite: r['invite'] as String?,
    expiresAt: _time(r['expires_at']! as int),
  );

  /// 받은 카드의 번호로 찾는다. 같은 링크를 다시 열었을 때 쓴다.
  Future<String?> receivedCard(String uid, String mid) async =>
      (await _db.query(
            'cards',
            columns: ['id'],
            where: 'peer = ? AND mid = ?',
            whereArgs: [uid, mid],
          )).firstOrNull?['id']
          as String?;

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
    await txn.update(
      'reactions',
      {'at': null, 'state': null},
      where: 'id = ? AND mine = 1',
      whereArgs: [mid],
    );
  });

  Future<List<String>> waitingFor(String mid) async => [
    for (final r in await _db.rawQuery(
      'SELECT uid FROM deliveries WHERE mid = ?1 AND state = ?2 UNION ALL '
      'SELECT peer FROM reactions WHERE id = ?1 AND state = ?2',
      [mid, DeliveryState.waiting.name],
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
      await txn.update(
        'reactions',
        {'state': state.name},
        where: 'id = ? AND peer = ? AND mine = 1',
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
      for (final r in await txn.rawQuery(
        'SELECT state FROM deliveries WHERE mid = ?1 UNION '
        'SELECT state FROM reactions WHERE id = ?1',
        [mid],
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
      'reactions',
      {'state': DeliveryState.waiting.name},
      where: 'card_id = ? AND state = ? AND id IN (SELECT mid FROM outbox)',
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
          // 지운 뒤에 같은 링크를 다시 열었다.
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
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

import 'dart:ui' show Size;

import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';
import '../models/reaction.dart';
import 'mail_repository.dart';

/// 지운 카드와 보낸 기록. 표 이름마다 지우기 전의 줄이 있다.
typedef DeletedCard = Map<String, List<Map<String, Object?>>>;

/// 카드와 오린 사진의 기록.
class CardRepository {
  CardRepository(this._db);

  final Database _db;

  Future<List<CardInfo>> cards() async => [
    for (final row in await _db.query(
      'cards',
      columns: [
        'id',
        'photo',
        'created_at',
        'updated_at',
        'is_draft',
        'peer',
        'seen_at',
        'mid',
        'sensitive',
      ],
      orderBy: 'created_at DESC, id DESC',
    ))
      CardInfo.fromRow(row),
  ];

  /// 지워졌거나 기록이 깨져 읽을 수 없으면 null. 깨진 기록은 지우지 않는다.
  Future<PhotoCard?> card(String id) async {
    final rows = await _db.query('cards', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    try {
      return PhotoCard.fromRow(rows.single);
    } on FormatException {
      return null;
    }
  }

  Future<void> save(PhotoCard card) => _db.insert(
    'cards',
    card.toRow(),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  /// 지우고, 되돌릴 때 쓸 기록을 돌려준다. 읽을 수 없는 카드도 그대로 돌아오게
  /// 풀어 보지 않은 원래 값을 준다. 아직 보내지 않은 것도 함께 멈춘다.
  Future<DeletedCard> delete(String id) => _db.transaction((txn) async {
    final deleted = <String, List<Map<String, Object?>>>{};
    for (final (table, column) in const [
      ('cards', 'id'),
      ('outbox', 'card_id'),
      ('deliveries', 'card_id'),
      ('reactions', 'card_id'),
    ]) {
      deleted[table] = await txn.query(
        table,
        where: '$column = ?',
        whereArgs: [id],
      );
      await txn.delete(table, where: '$column = ?', whereArgs: [id]);
    }
    return deleted;
  });

  Future<void> restore(DeletedCard deleted) => _db.transaction((txn) async {
    for (final MapEntry(key: table, value: rows) in deleted.entries) {
      for (final row in rows) {
        await txn.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
  });

  /// 처음 열어 봤다. [tell]이면 보낸 친구에게 '열어 봤어요'를 보낼 것으로 적는다.
  Future<void> setSeen(String id, DateTime at, {required bool tell}) =>
      _db.transaction((txn) async {
        await txn.update(
          'cards',
          {'seen_at': at.millisecondsSinceEpoch, 'receipt': tell ? 0 : null},
          where: 'id = ? AND seen_at IS NULL',
          whereArgs: [id],
        );
        await txn.rawUpdate(
          'UPDATE friends SET opened = 1 '
          'WHERE uid = (SELECT peer FROM cards WHERE id = ?)',
          [id],
        );
      });

  /// 사진을 연 적이 있는 친구들.
  Future<Set<String>> opened() async => {
    for (final r in await _db.query(
      'friends',
      columns: ['uid'],
      where: 'opened = 1',
    ))
      r['uid']! as String,
  };

  /// 카드마다 누구에게 보냈는지. 먼저 보낸 사람부터.
  Future<Map<String, List<Delivery>>> deliveries() async {
    final all = <String, List<Delivery>>{};
    for (final r in await _db.query('deliveries', orderBy: 'rowid')) {
      (all[r['card_id']! as String] ??= []).add((
        uid: r['uid']! as String,
        state: DeliveryState.values.byName(r['state']! as String),
        seenAt: switch (r['seen_at']) {
          final int at => DateTime.fromMillisecondsSinceEpoch(at),
          _ => null,
        },
      ));
    }
    return all;
  }

  /// 카드마다 주고받은 반응. 던진 차례대로이고, 그리는 중인 것은 맨 뒤다.
  Future<Map<String, List<Reaction>>> reactions() async {
    final all = <String, List<Reaction>>{};
    for (final r in await _db.query(
      'reactions',
      columns: _reactionColumns,
      orderBy: 'at IS NULL, at, id',
    )) {
      (all[r['card_id']! as String] ??= []).add(Reaction.fromRow(r));
    }
    return all;
  }

  static const _reactionColumns = [
    'id',
    'card_id',
    'peer',
    'mine',
    'ref',
    'at',
    'seen_at',
    'state',
    'sensitive',
  ];

  /// 그림까지 읽는다. 깨진 것은 빼고 준다.
  Future<List<DrawnReaction>> drawnReactions(String cardId) async {
    final all = <DrawnReaction>[];
    for (final r in await _db.rawQuery(
      'SELECT r.*, c.photo, c.created_at FROM reactions r '
      'JOIN cards c ON c.id = r.card_id WHERE r.card_id = ? '
      'ORDER BY r.at IS NULL, r.at, r.id',
      [cardId],
    )) {
      try {
        all.add(MailRepository.drawnReaction(r));
      } on FormatException {
        // 나머지는 볼 수 있게 이것만 뺀다.
      }
    }
    return all;
  }

  Future<void> saveReaction(Reaction r, PhotoCard drawing) => _db.insert(
    'reactions',
    r.toRow(drawing),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  Future<void> deleteReaction(String id) =>
      _db.delete('reactions', where: 'id = ?', whereArgs: [id]);

  Future<void> setReactionSeen(String id, DateTime at) => _db.update(
    'reactions',
    {'seen_at': at.millisecondsSinceEpoch},
    where: 'id = ? AND seen_at IS NULL',
    whereArgs: [id],
  );

  /// 아직 끝나지 않은 링크. 카드 번호마다 있다.
  Future<Map<String, List<CardLinkRow>>> links() async {
    final all = <String, List<CardLinkRow>>{};
    for (final r in await _db.query('links', orderBy: 'expires_at')) {
      final link = MailRepository.linkOf(r);
      (all[link.cardId] ??= []).add(link);
    }
    return all;
  }

  /// 아직 보낼 것이 남은 꾸러미 파일.
  Future<Set<String>> outgoingFiles() async => {
    for (final r in await _db.query('outbox', columns: ['mid']))
      Outgoing.fileOf(r['mid']! as String),
  };

  Future<List<Cutout>> cutouts() async => [
    for (final r in await _db.query('cutouts', orderBy: 'added_at DESC'))
      Cutout(
        file: r['file'] as String,
        size: Size(
          (r['width'] as num).toDouble(),
          (r['height'] as num).toDouble(),
        ),
        addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
      ),
  ];

  /// 모아 둔 것에서만 뺀다. 이미 붙인 카드가 쓰므로 파일은 여기서 지우지 않는다.
  Future<void> deleteCutout(String file) =>
      _db.delete('cutouts', where: 'file = ?', whereArgs: [file]);

  /// 카드나 반응에 붙어 있거나 모아 둔 오린 사진인지.
  Future<bool> usesCutout(String file) async => (await _db.rawQuery(
    'SELECT 1 FROM cutouts WHERE file = ?1 UNION ALL '
    'SELECT 1 FROM cards WHERE instr(front, ?1) OR instr(back, ?1) UNION ALL '
    'SELECT 1 FROM reactions WHERE instr(front, ?1) OR instr(back, ?1) LIMIT 1',
    [file],
  )).isNotEmpty;

  Future<void> addCutout(Cutout c) => _db.insert('cutouts', {
    'file': c.file,
    'width': c.size.width,
    'height': c.size.height,
    'added_at': c.addedAt.millisecondsSinceEpoch,
  });
}

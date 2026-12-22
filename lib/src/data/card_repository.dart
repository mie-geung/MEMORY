import 'dart:ui' show Size;

import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';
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

  Future<void> setSeen(String id, DateTime at) => _db.update(
    'cards',
    {'seen_at': at.millisecondsSinceEpoch},
    where: 'id = ? AND seen_at IS NULL',
    whereArgs: [id],
  );

  /// 카드마다 누구에게 보냈는지. 먼저 보낸 사람부터.
  Future<Map<String, List<Delivery>>> deliveries() async {
    final all = <String, List<Delivery>>{};
    for (final r in await _db.query('deliveries', orderBy: 'rowid')) {
      (all[r['card_id']! as String] ??= []).add((
        uid: r['uid']! as String,
        state: DeliveryState.values.byName(r['state']! as String),
      ));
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

  Future<void> addCutout(Cutout c) => _db.insert('cutouts', {
    'file': c.file,
    'width': c.size.width,
    'height': c.size.height,
    'added_at': c.addedAt.millisecondsSinceEpoch,
  });
}

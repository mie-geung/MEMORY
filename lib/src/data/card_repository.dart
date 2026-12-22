import 'dart:ui' show Size;

import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';

/// 카드와 오린 사진의 기록.
class CardRepository {
  CardRepository(this._db);

  final Database _db;

  Future<List<CardInfo>> cards() async => [
    for (final row in await _db.query(
      'cards',
      columns: ['id', 'photo', 'created_at', 'updated_at', 'is_draft'],
      orderBy: 'created_at DESC',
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
  /// 풀어 보지 않은 원래 값을 준다. 이미 없으면 null.
  Future<Map<String, Object?>?> delete(String id) =>
      _db.transaction((txn) async {
        final rows = await txn.query('cards', where: 'id = ?', whereArgs: [id]);
        await txn.delete('cards', where: 'id = ?', whereArgs: [id]);
        return rows.isEmpty ? null : rows.single;
      });

  Future<void> restore(Map<String, Object?> deleted) => _db.insert(
    'cards',
    deleted,
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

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

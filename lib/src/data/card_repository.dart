import 'dart:ui' show Size;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';

/// 휴대폰 안 SQLite(`memory.db`). SQL은 이 파일에만 쓴다.
class CardRepository {
  CardRepository(this._db, {this.isNew = false});

  final Database _db;

  /// 기록 파일을 방금 새로 만들었는지. 처음 설치했거나 파일이 없어진 것이다.
  final bool isNew;

  /// 표를 바꾸면 1 올리고 onUpgrade를 적는다(사용자 기록이 지워지지 않게).
  static const schemaVersion = 1;

  /// [factory]와 [path]는 테스트에서 PC용 SQLite를 넘길 때 쓴다.
  static Future<CardRepository> open({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final f = factory ?? databaseFactory;
    var isNew = false;
    final db = await f.openDatabase(
      path ?? p.join(await f.getDatabasesPath(), 'memory.db'),
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (db, _) async {
          isNew = true;
          await db.execute('''
            CREATE TABLE cards (
              id         TEXT    PRIMARY KEY NOT NULL,
              photo      TEXT    NOT NULL,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              is_draft   INTEGER NOT NULL CHECK (is_draft IN (0, 1)),
              front      TEXT    NOT NULL,
              back       TEXT    NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE cutouts (
              file     TEXT    PRIMARY KEY NOT NULL,
              width    REAL    NOT NULL,
              height   REAL    NOT NULL,
              added_at INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    return CardRepository(db, isNew: isNew);
  }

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

  Future<void> close() => _db.close();
}

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';

/// 표를 바꾸면 1 올리고 [_upgrades]에 한 묶음을 더한다. 이미 나간 묶음은 고치지 않는다.
const schemaVersion = 2;

/// 휴대폰 안 SQLite(`memory.db`)를 연다.
///
/// 기록 파일이 없어서 새로 만들 때는 [leftovers]의 카드를 함께 넣는다.
/// 표 만들기와 한 묶음이라, 도중에 꺼지거나 오류가 나면 새 파일도 없던 일이
/// 되고 다음에 처음부터 다시 한다. [factory]와 [path]는 테스트에서 쓴다.
Future<Database> openMemoryDatabase({
  required Future<List<PhotoCard>> Function() leftovers,
  DatabaseFactory? factory,
  String? path,
}) async {
  final f = factory ?? databaseFactory;
  Future<void> upgrade(Database db, int from, int to) async {
    for (final sql in _upgrades.skip(from).take(to - from).expand((v) => v)) {
      await db.execute(sql);
    }
  }

  return f.openDatabase(
    path ?? p.join(await f.getDatabasesPath(), 'memory.db'),
    options: OpenDatabaseOptions(
      version: schemaVersion,
      onCreate: (db, version) async {
        await upgrade(db, 0, version);
        for (final card in await leftovers()) {
          await db.insert('cards', card.toRow());
        }
      },
      onUpgrade: upgrade,
    ),
  );
}

const _upgrades = [
  // 1: 카드와 오린 사진
  [
    '''
    CREATE TABLE cards (
      id         TEXT    PRIMARY KEY NOT NULL,
      photo      TEXT    NOT NULL,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      is_draft   INTEGER NOT NULL CHECK (is_draft IN (0, 1)),
      front      TEXT    NOT NULL,
      back       TEXT    NOT NULL
    )
    ''',
    '''
    CREATE TABLE cutouts (
      file     TEXT    PRIMARY KEY NOT NULL,
      width    REAL    NOT NULL,
      height   REAL    NOT NULL,
      added_at INTEGER NOT NULL
    )
    ''',
  ],
  // 2: 나, 친구, 초대
  [
    // 한 줄뿐이다. 비밀 열쇠는 여기가 아니라 휴대폰의 보안 저장소에 있다.
    '''
    CREATE TABLE me (
      id    INTEGER PRIMARY KEY NOT NULL CHECK (id = 1),
      name  TEXT    NOT NULL,
      photo BLOB
    )
    ''',
    '''
    CREATE TABLE friends (
      uid      TEXT    PRIMARY KEY NOT NULL,
      sign_pub BLOB    NOT NULL,
      box_pub  BLOB    NOT NULL,
      name     TEXT    NOT NULL,
      nickname TEXT,
      photo    BLOB,
      state    TEXT    NOT NULL CHECK (state IN ('friend', 'ended', 'blocked')),
      added_at INTEGER NOT NULL,
      last_at  INTEGER
    )
    ''',
    // 내가 만든 초대. 수락한 소개를 푸는 데 필요해서 끝난 뒤에도 잠시 둔다.
    '''
    CREATE TABLE invites (
      id         TEXT    PRIMARY KEY NOT NULL,
      secret     BLOB    NOT NULL,
      expires_at INTEGER NOT NULL,
      shared     INTEGER NOT NULL DEFAULT 0 CHECK (shared IN (0, 1))
    )
    ''',
    // 내가 수락했지만 서버의 답을 아직 못 받은 초대. 연결되면 다시 보낸다.
    '''
    CREATE TABLE accepts (
      id     TEXT PRIMARY KEY NOT NULL,
      secret BLOB NOT NULL,
      owner  TEXT NOT NULL,
      sealed BLOB NOT NULL
    )
    ''',
  ],
];

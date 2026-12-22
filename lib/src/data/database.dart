import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/photo_card.dart';

/// 표를 바꾸면 1 올리고 [_upgrades]에 한 묶음을 더한다. 이미 나간 묶음은 고치지 않는다.
const schemaVersion = 6;

Future<String> memoryDatabasePath() async =>
    p.join(await getDatabasesPath(), 'memory.db');

/// 휴대폰 안 SQLite(`memory.db`)를 연다.
///
/// 기록 파일이 없어서 새로 만들 때는 [leftovers]의 카드를 함께 넣는다.
/// 표 만들기와 한 묶음이라, 도중에 꺼지거나 오류가 나면 새 파일도 없던 일이
/// 되고 다음에 처음부터 다시 한다. [factory]와 [path]는 테스트에서 쓴다.
Future<Database> openMemoryDatabase({
  required Future<List<PhotoCard>> Function() leftovers,
  DatabaseFactory? factory,
  String? path,
  int version = schemaVersion,
}) async {
  final f = factory ?? databaseFactory;
  Future<void> upgrade(Database db, int from, int to) async {
    for (final sql in _upgrades.skip(from).take(to - from).expand((v) => v)) {
      await db.execute(sql);
    }
  }

  return f.openDatabase(
    path ?? await memoryDatabasePath(),
    options: OpenDatabaseOptions(
      version: version,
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
  // 3: 보내기와 받기
  [
    // 보내 준 친구. 내가 만든 카드는 비어 있다.
    'ALTER TABLE cards ADD COLUMN peer TEXT',
    'ALTER TABLE cards ADD COLUMN seen_at INTEGER',
    // 다 보내지 못한 사진. next_at이 비면 다시 누를 때까지 기다린다.
    '''
    CREATE TABLE outbox (
      mid      TEXT    PRIMARY KEY NOT NULL,
      card_id  TEXT    NOT NULL,
      key      BLOB    NOT NULL,
      blob     TEXT,
      uploaded INTEGER NOT NULL DEFAULT 0 CHECK (uploaded IN (0, 1)),
      tries    INTEGER NOT NULL DEFAULT 0,
      added_at INTEGER NOT NULL,
      next_at  INTEGER
    )
    ''',
    '''
    CREATE TABLE deliveries (
      card_id TEXT    NOT NULL,
      uid     TEXT    NOT NULL,
      mid     TEXT    NOT NULL,
      state   TEXT    NOT NULL CHECK (state IN ('waiting', 'sent', 'failed')),
      at      INTEGER NOT NULL,
      PRIMARY KEY (card_id, uid)
    )
    ''',
    // 이미 받은 것. 서버가 같은 것을 또 줘도 한 장만 남긴다.
    '''
    CREATE TABLE received (
      sender TEXT    NOT NULL,
      mid    TEXT    NOT NULL,
      at     INTEGER NOT NULL,
      PRIMARY KEY (sender, mid)
    )
    ''',
  ],
  // 4: 더 새 버전의 앱이 보낸 것. 앱을 업데이트할 때까지 다시 내려받지 않는다.
  [
    // known은 열지 못했을 때 이 앱이 알던 꾸러미 버전이다.
    '''
    CREATE TABLE newer (
      sender TEXT    NOT NULL,
      mid    TEXT    NOT NULL,
      known  INTEGER NOT NULL,
      at     INTEGER NOT NULL,
      PRIMARY KEY (sender, mid)
    )
    ''',
  ],
  // 5: 반응과 앱 밖 공유
  [
    // 받은 카드를 보낸 사람과 함께 부르는 번호. 반응이 어느 카드의 것인지 알린다.
    'ALTER TABLE cards ADD COLUMN mid TEXT',
    // at이 비면 아직 그리는 중이다. peer는 주고받는 친구, mine은 내가 그린 것.
    // weight는 여는 데 드는 힘. CardPackage.weightOf를 본다.
    '''
    CREATE TABLE reactions (
      id      TEXT    PRIMARY KEY NOT NULL,
      card_id TEXT    NOT NULL,
      peer    TEXT    NOT NULL,
      mine    INTEGER NOT NULL CHECK (mine IN (0, 1)),
      ref     TEXT    NOT NULL,
      at      INTEGER,
      seen_at INTEGER,
      state   TEXT    CHECK (state IN ('waiting', 'sent', 'failed')),
      front   TEXT    NOT NULL,
      back    TEXT    NOT NULL,
      weight  INTEGER NOT NULL DEFAULT 0
    )
    ''',
    'CREATE INDEX reactions_card ON reactions (card_id)',
    // 앱 밖으로 보낸 링크. 여는 열쇠는 적지 않는다.
    '''
    CREATE TABLE links (
      id         TEXT    PRIMARY KEY NOT NULL,
      card_id    TEXT    NOT NULL,
      invite     TEXT,
      expires_at INTEGER NOT NULL
    )
    ''',
  ],
  // 6: 설정과 안전
  [
    // '열어 봤어요'를 보낼 카드면 0, 보냈으면 1.
    'ALTER TABLE cards ADD COLUMN receipt INTEGER',
    // 휴대폰이 민감할 수 있다고 본 것. 열기 전에 흐리게 보여 준다.
    'ALTER TABLE cards ADD COLUMN sensitive INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE reactions ADD COLUMN sensitive INTEGER NOT NULL DEFAULT 0',
    // 친구가 열어 본 때.
    'ALTER TABLE deliveries ADD COLUMN seen_at INTEGER',
    // 이름이나 사진을 바꾼 때. 바꾼 적이 없으면 0이다.
    'ALTER TABLE me ADD COLUMN version INTEGER NOT NULL DEFAULT 0',
    // 이 친구에게 알려 준 내 version과, 이 친구가 알려 준 그의 version.
    'ALTER TABLE friends ADD COLUMN told INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE friends ADD COLUMN profile_at INTEGER NOT NULL DEFAULT 0',
    // 이 친구의 사진을 연 적이 있다. 없으면 첫 사진을 흐리게 보여 준다.
    'ALTER TABLE friends ADD COLUMN opened INTEGER NOT NULL DEFAULT 0',
    'UPDATE friends SET opened = 1 '
        'WHERE uid IN (SELECT peer FROM cards WHERE seen_at IS NOT NULL)',
    '''
    CREATE TABLE settings (
      name  TEXT PRIMARY KEY NOT NULL,
      value TEXT NOT NULL
    )
    ''',
  ],
];

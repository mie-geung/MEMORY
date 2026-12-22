import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite/sqflite.dart';

import '../crypto/identity.dart';
import '../state/friends.dart' show Friends;
import 'database.dart';
import 'file_store.dart';
import 'key_store.dart';

/// 백업을 가져오지 못한 까닭. 어느 것이든 이 휴대폰의 기록은 그대로다.
enum BackupProblem { notBackup, newer, password, damaged }

class BackupError implements Exception {
  const BackupError(this.problem);

  final BackupProblem problem;

  @override
  String toString() => 'BackupError(${problem.name})';
}

/// 휴대폰에 저장한 것 전체. 백업 파일로 담고, 가져오고, 모두 지운다.
///
/// 백업 파일은 `MEMORYBK`, 버전(1바이트), 소금(16), 확인 값(16) 뒤에 secretstream으로
/// 잠근 내용이 온다. 열쇠는 비밀번호를 Argon2id로 늘려 만든다. 풀면
/// `종류(1바이트) + 길이(4바이트) + 내용`이 이어진다.
class Vault {
  Vault({
    required this.docs,
    required this.database,
    required this._keys,
    required this._newKeys,
    required this._sodium,
    this._factory,
  });

  final Directory docs;

  /// `memory.db`의 자리.
  final String database;
  final KeyStore _keys;

  /// 가져온 열쇠를 기록과 함께 바꿀 때까지 두는 곳.
  final KeyStore _newKeys;
  final Sodium _sodium;
  final DatabaseFactory? _factory;

  static const _magic = 'MEMORYBK', _version = 1;
  static const _salt = 16, _check = 16, _chunk = 64 * 1024;
  static const _head = _magic.length + 1 + _salt + _check;
  static const _ops = 3, _memory = 128 << 20;
  static const _maxRecord = 64 << 20;
  static const _tHead = 0, _tRow = 1, _tName = 2, _tFile = 3, _tEnd = 4;

  /// 짧은 비밀번호는 파일을 얻은 사람이 하나씩 넣어 볼 수 있다.
  static const shortest = 8;

  static const _tables = [
    'me',
    'friends',
    'invites',
    'accepts',
    'cards',
    'cutouts',
    'outbox',
    'deliveries',
    'received',
    'newer',
    'reactions',
    'links',
    'settings',
  ];

  Directory get _images => Directory(p.join(docs.path, 'images'));
  Directory get _staging => Directory(p.join(docs.path, 'restoring'));

  /// 다 확인한 백업. 이 이름이 붙은 뒤에는 꺼졌다 켜져도 끝까지 바꾼다.
  Directory get _ready => Directory(p.join(docs.path, 'restored'));
  File get _erasing => File(p.join(docs.path, 'erasing'));

  /// 앱을 켤 때 기록을 열기 전에 부른다. 바꾸거나 지우다 꺼졌으면 마저 한다.
  Future<void> settle() async {
    if (await _erasing.exists()) return _wipe();
    await _delete(_staging);
    final key = await _newKeys.read();
    if (await _ready.exists() && key != null) {
      await _keys.write(key);
      final db = File(p.join(_ready.path, 'memory.db'));
      if (await db.exists()) {
        await _deleteDatabase();
        await db.rename(database);
      }
      final images = Directory(p.join(_ready.path, 'images'));
      if (await images.exists()) {
        if (await _images.exists()) {
          await _images.rename(p.join(_ready.path, 'old'));
        }
        await images.rename(_images.path);
      }
    }
    await _delete(_ready);
    if (key != null) await _newKeys.delete();
  }

  /// 서버에서 지운 뒤에 부른다. 기록 파일은 닫혀 있어야 한다.
  Future<void> erase() async {
    await _erasing.create();
    await _wipe();
  }

  Future<void> _wipe() async {
    await _keys.delete();
    await _newKeys.delete();
    await _deleteDatabase();
    for (final dir in [_images, _staging, _ready]) {
      await _delete(dir);
    }
    await _erasing.delete();
  }

  Future<void> _deleteDatabase() async {
    for (final end in ['', '-journal', '-wal', '-shm']) {
      final file = File('$database$end');
      if (await file.exists()) await file.delete();
    }
  }

  static Future<void> _delete(Directory dir) async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// 1초쯤 걸리므로 화면이 멈추지 않게 따로 셈한다.
  Future<SecureKey> _keyOf(String password, Uint8List salt) async {
    final bytes = await Isolate.run(() => _stretch(password, salt));
    try {
      return _sodium.secureCopy(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Future<Uint8List> _stretch(String password, Uint8List salt) async {
    final sodium = await SodiumSumoInit.init();
    final key = sodium.crypto.pwhash.callStr(
      outLen: 32,
      password: password,
      salt: salt,
      opsLimit: _ops,
      memLimit: _memory,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      return key.extractBytes();
    } finally {
      key.dispose();
    }
  }

  Uint8List _checkOf(SecureKey key) => _sodium.crypto.genericHash(
    message: utf8.encode('memory-backup-v1'),
    outLen: _check,
    key: key,
  );

  /// 사진, 친구, 이름표를 [to]에 담는다. 실패하면 [to]를 지운다.
  Future<void> backup(Database db, String password, File to) async {
    final identity = await _keys.read();
    if (identity == null) throw StateError('No key');
    final salt = _sodium.randombytes.buf(_salt);
    final key = await _keyOf(password, salt);
    try {
      final out = to.openWrite()
        ..add([...utf8.encode(_magic), _version, ...salt, ..._checkOf(key)]);
      try {
        // 담는 사이에 사진이 오가도 앞뒤가 맞게 한 묶음으로 읽는다.
        await db.transaction(
          (txn) => out.addStream(
            _sodium.crypto.secretStream.pushChunked(
              messageStream: _records(txn, identity),
              key: key,
              chunkSize: _chunk,
            ),
          ),
        );
        await out.flush();
      } finally {
        await out.close();
      }
    } on Object {
      if (await to.exists()) await to.delete();
      rethrow;
    } finally {
      key.dispose();
    }
  }

  Stream<List<int>> _records(Transaction txn, String identity) async* {
    Iterable<List<int>> record(int kind, List<int> bytes) => [
      Uint8List(5)
        ..[0] = kind
        ..buffer.asByteData().setUint32(1, bytes.length),
      bytes,
    ];
    Iterable<List<int>> json(int kind, Object? value) =>
        record(kind, utf8.encode(jsonEncode(value)));

    // 설치 번호는 넣지 않는다. 가져온 휴대폰이 새로 만든다.
    final id = (jsonDecode(identity) as Map<String, dynamic>)
      ..remove('install');
    yield* Stream.fromIterable(
      json(_tHead, {'schema': schemaVersion, 'identity': id}),
    );
    for (final table in _tables) {
      final ids = await txn.rawQuery('SELECT rowid AS n FROM $table');
      for (final row in ids) {
        final values = (await txn.query(
          table,
          where: 'rowid = ?',
          whereArgs: [row['n']],
        )).single;
        if (table == 'settings' && Friends.ownKeys.contains(values['name'])) {
          continue;
        }
        yield* Stream.fromIterable(
          json(_tRow, [
            table,
            {
              for (final MapEntry(:key, :value) in values.entries)
                key: value is Uint8List ? [base64.encode(value)] : value,
            },
          ]),
        );
      }
    }
    await for (final entry in _images.list()) {
      final name = p.basename(entry.path);
      if (entry is! File || !backupFileName.hasMatch(name)) continue;
      yield* Stream.fromIterable(record(_tName, utf8.encode(name)));
      yield* Stream.fromIterable(record(_tFile, await entry.readAsBytes()));
    }
    yield* Stream.fromIterable(record(_tEnd, const []));
  }

  /// 전체를 따로 풀어 확인하고, 이상이 없을 때만 지금 것과 바꿀 준비를 마친다.
  /// 그다음 기록 파일을 닫고 [settle]을 부르면 바뀐다. 가져올 수 없으면 [BackupError].
  Future<void> restore(File from, String password) async {
    await _delete(_staging);
    try {
      final identity = await _unpack(from, password);
      await _newKeys.write(identity);
      await _staging.rename(_ready.path);
    } on Object {
      await _delete(_staging);
      if (!await _ready.exists()) await _newKeys.delete();
      rethrow;
    }
  }

  Future<String> _unpack(File from, String password) async {
    final head = await from
        .openRead(0, _head)
        .fold(BytesBuilder(), (all, part) => all..add(part));
    final bytes = head.takeBytes();
    final magic = utf8.encode(_magic);
    if (bytes.length < _head ||
        !listEquals(bytes.sublist(0, magic.length), magic)) {
      throw const BackupError(BackupProblem.notBackup);
    }
    if (bytes[magic.length] > _version) {
      throw const BackupError(BackupProblem.newer);
    }
    final salt = bytes.sublist(magic.length + 1, magic.length + 1 + _salt);
    final key = await _keyOf(password, salt);
    try {
      if (!listEquals(_checkOf(key), bytes.sublist(_head - _check))) {
        throw const BackupError(BackupProblem.password);
      }
      return await _read(
        _sodium.crypto.secretStream.pullChunked(
          cipherStream: from.openRead(_head),
          key: key,
          chunkSize: _chunk,
        ),
      );
    } on Object catch (e) {
      if (e is BackupError ||
          e is FileSystemException ||
          '$e'.contains('disk is full')) {
        rethrow;
      }
      // 풀리지 않거나, 잘렸거나, 표에 맞지 않는다.
      throw const BackupError(BackupProblem.damaged);
    } finally {
      key.dispose();
    }
  }

  Future<String> _read(Stream<List<int>> plain) async {
    await Directory(p.join(_staging.path, 'images')).create(recursive: true);
    final path = p.join(_staging.path, 'memory.db');
    final columns = <String, Set<String>>{};
    final records = StreamIterator(_split(plain));
    Database? db;
    try {
      if (!await records.moveNext() || records.current.$1 != _tHead) {
        throw const FormatException('No head');
      }
      final json =
          jsonDecode(utf8.decode(records.current.$2)) as Map<String, dynamic>;
      final schema = json['schema'] as int;
      if (schema > schemaVersion) throw const BackupError(BackupProblem.newer);
      if (schema < 6) throw const FormatException('Bad schema');
      final identity = jsonEncode({
        ...json['identity'] as Map<String, dynamic>,
        'install': encodeId(_sodium.randombytes.buf(16)),
      });
      Identity.decode(_sodium, identity);
      final fresh = db = await openMemoryDatabase(
        leftovers: () async => const [],
        factory: _factory,
        path: path,
        version: schema,
      );
      for (final table in _tables) {
        columns[table] = {
          for (final c in await fresh.rawQuery('PRAGMA table_info($table)'))
            c['name']! as String,
        };
      }
      await fresh.transaction((txn) => _fill(txn, records, columns));
      await fresh.close();
      // 옛 버전의 백업이면 여기서 지금 표로 바뀐다.
      db = await openMemoryDatabase(
        leftovers: () async => const [],
        factory: _factory,
        path: path,
      );
      return identity;
    } finally {
      await records.cancel();
      await db?.close();
    }
  }

  Future<void> _fill(
    Transaction txn,
    StreamIterator<(int, Uint8List)> records,
    Map<String, Set<String>> columns,
  ) async {
    String? name;
    while (await records.moveNext()) {
      final (kind, bytes) = records.current;
      switch (kind) {
        case _tRow:
          final [table as String, row as Map<String, dynamic>] =
              jsonDecode(utf8.decode(bytes)) as List;
          // 이름은 그대로 SQL에 들어가므로 아는 것만 받는다.
          if (!(columns[table]?.containsAll(row.keys) ?? false)) {
            throw const FormatException('Unknown column');
          }
          await txn.insert(table, {
            for (final MapEntry(:key, :value) in row.entries)
              key: value is List
                  ? base64.decode(value.single as String)
                  : value,
          });
        case _tName:
          name = utf8.decode(bytes);
          if (!backupFileName.hasMatch(name)) {
            throw const FormatException('Bad name');
          }
        case _tFile:
          await File(p.join(_staging.path, 'images', name!))
              .writeAsBytes(bytes, flush: true);
          name = null;
        case _tEnd:
          if (await records.moveNext()) throw const FormatException('Extra');
          if ((await txn.query('me')).length != 1) {
            throw const FormatException('Nobody');
          }
          await txn.insert('settings', {
            'name': Friends.claimKey,
            'value': '1',
          });
          return;
        default:
          throw const FormatException('Unknown record');
      }
    }
    throw const FormatException('Cut short');
  }

  /// 이어진 바이트를 하나씩 나눈다.
  static Stream<(int, Uint8List)> _split(Stream<List<int>> plain) async* {
    final all = BytesBuilder(copy: false);
    int? kind;
    var need = 5;
    await for (final part in plain) {
      all.add(part);
      while (all.length >= need) {
        final bytes = all.takeBytes();
        final head = Uint8List.sublistView(bytes, 0, need);
        final rest = Uint8List.sublistView(bytes, need);
        if (kind == null) {
          kind = head[0];
          need = ByteData.sublistView(head).getUint32(1);
          if (need > _maxRecord) throw const FormatException('Too long');
        } else {
          yield (kind, head);
          kind = null;
          need = 5;
        }
        all.add(rest);
      }
    }
    if (all.isNotEmpty || kind != null) {
      throw const FormatException('Cut short');
    }
  }
}

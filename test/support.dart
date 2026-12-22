import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/database.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/data/friend_repository.dart';
import 'package:memory/src/data/key_store.dart';
import 'package:memory/src/data/mail_repository.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/state/friends.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/state/mail.dart';
import 'package:sodium/sodium.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 저장이 느리거나 실패하는 휴대폰을 흉내 낸다.
class TestLibrary extends Library {
  TestLibrary(super.repository, super.files, this.friends, this.db);

  /// 이름을 정하고 시작한 사람. 서버에는 닿지 못한다.
  final Friends friends;
  final Database db;
  late final mail = Mail(this, friends, MailRepository(db));

  Duration delay = Duration.zero;
  bool full = false;

  @override
  Future<void> save(PhotoCard card) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (full) throw const FileSystemException('No space left on device');
    await super.save(card);
  }
}

/// 휴대폰 대신 메모리 DB와 임시 폴더를 쓴다.
Future<TestLibrary> testLibrary(Directory dir) async {
  final db = await testDatabase();
  final friends = await testFriends(db: db, client: offline);
  await friends.start(const Me(name: '하늘'));
  return TestLibrary(CardRepository(db), FileStore(dir), friends, db);
}

/// [path]를 주면 진짜 파일에 저장한다.
Future<Database> testDatabase([
  String path = inMemoryDatabasePath,
  Future<List<PhotoCard>> Function()? leftovers,
]) {
  sqfliteFfiInit();
  return openMemoryDatabase(
    leftovers: leftovers ?? () async => const [],
    factory: databaseFactoryFfiNoIsolate,
    path: path,
  );
}

Future<CardRepository> emptyRepository([
  String path = inMemoryDatabasePath,
  Future<List<PhotoCard>> Function()? leftovers,
]) async => CardRepository(await testDatabase(path, leftovers));

final offline = MockClient((_) async => throw http.ClientException('offline'));

/// 휴대폰의 보안 저장소를 흉내 낸다.
class MemoryKeyStore implements KeyStore {
  String? value;
  bool locked = false;

  @override
  Future<String?> read() async =>
      locked ? throw PlatformException(code: 'locked') : value;

  @override
  Future<void> write(String v) async =>
      locked ? throw PlatformException(code: 'locked') : value = v;

  @override
  Future<void> delete() async => value = null;
}

Future<Friends> testFriends({
  required Database db,
  required http.Client client,
  KeyStore? keys,
  Uri? server,
  DateTime Function()? clock,
}) async => Friends.open(
  await SodiumInit.init(),
  keys ?? MemoryKeyStore(),
  FriendRepository(db),
  connect: (me) => PostOffice(me, server: server, client: client, clock: clock),
);

Future<ui.Image> solidImage(int w, int h, ui.Color color) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
  return recorder.endRecording().toImage(w, h);
}

Future<Uint8List> solidPng(int w, int h, ui.Color color) async {
  final image = await solidImage(w, h, color);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

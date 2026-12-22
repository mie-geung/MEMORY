import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/state/library.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 저장이 느리거나 실패하는 휴대폰을 흉내 낸다.
class TestLibrary extends Library {
  TestLibrary(super.repository, super.files);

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
Future<TestLibrary> testLibrary(Directory dir) async =>
    TestLibrary(await emptyRepository(), FileStore(dir));

/// [path]를 주면 진짜 파일에 저장한다.
Future<CardRepository> emptyRepository([
  String path = inMemoryDatabasePath,
  Future<List<PhotoCard>> Function()? leftovers,
]) {
  sqfliteFfiInit();
  return CardRepository.open(
    leftovers: leftovers ?? () async => const [],
    factory: databaseFactoryFfiNoIsolate,
    path: path,
  );
}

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

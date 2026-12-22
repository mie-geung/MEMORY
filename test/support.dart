import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/state/library.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 휴대폰 대신 메모리 DB와 임시 폴더를 쓴다.
Future<Library> testLibrary(Directory dir) async {
  sqfliteFfiInit();
  return Library(
    await CardRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    ),
    FileStore(dir),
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

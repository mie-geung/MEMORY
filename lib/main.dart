import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app.dart';
import 'src/data/card_repository.dart';
import 'src/data/file_store.dart';
import 'src/state/library.dart';
import 'src/widgets/photo_source.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await _start();
  await discardLeftovers([Directory.systemTemp, await getTemporaryDirectory()]);
}

/// 저장된 카드를 읽지 못해도 빈 화면으로 멈추지 않고, 안내와 다시 하기를 보여 준다.
Future<void> _start() async {
  try {
    final files = await FileStore.open();
    final library = Library(
      await CardRepository.open(leftovers: files.leftoverCards),
      files,
    );
    await library.load();
    runApp(MemoryApp(library: library));
  } on Exception catch (e) {
    debugPrint('start failed: ${e.runtimeType}');
    runApp(StartFailedApp(onRetry: _start));
  }
}

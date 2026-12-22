import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/data/card_repository.dart';
import 'src/data/file_store.dart';
import 'src/state/library.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final library = Library(await CardRepository.open(), await FileStore.open());
  await library.load();
  runApp(MemoryApp(library: library));
}

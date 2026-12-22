import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sodium/sodium.dart';

import 'src/app.dart';
import 'src/data/card_repository.dart';
import 'src/data/database.dart';
import 'src/data/file_store.dart';
import 'src/data/friend_repository.dart';
import 'src/data/key_store.dart';
import 'src/data/mail_repository.dart';
import 'src/state/friends.dart';
import 'src/state/library.dart';
import 'src/state/mail.dart';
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
    final db = await openMemoryDatabase(leftovers: files.leftoverCards);
    final library = Library(CardRepository(db), files);
    await library.load();
    final friends = await Friends.open(
      await SodiumInit.init(),
      const SecureKeyStore(),
      FriendRepository(db),
    );
    runApp(
      MemoryApp(
        library: library,
        friends: friends,
        mail: Mail(library, friends, MailRepository(db)),
        links: AppLinks().uriLinkStream,
      ),
    );
  } on Exception catch (e) {
    debugPrint('start failed: ${e.runtimeType}');
    runApp(StartFailedApp(onRetry: _start));
  }
}

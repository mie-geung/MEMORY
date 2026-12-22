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
import 'src/data/vault.dart';
import 'src/state/friends.dart';
import 'src/state/keeper.dart';
import 'src/state/library.dart';
import 'src/state/mail.dart';
import 'src/widgets/photo_source.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await _start();
  await discardLeftovers([Directory.systemTemp, await getTemporaryDirectory()]);
}

/// 앱을 연 링크. 모두 지우거나 백업을 가져와 다시 시작해도 이어서 듣는다.
final _links = AppLinks().uriLinkStream.asBroadcastStream();

/// 저장된 카드를 읽지 못해도 빈 화면으로 멈추지 않고, 안내와 다시 하기를 보여 준다.
Future<void> _start() async {
  try {
    final sodium = await SodiumInit.init();
    const keys = SecureKeyStore();
    final vault = Vault(
      docs: await getApplicationDocumentsDirectory(),
      database: await memoryDatabasePath(),
      keys: keys,
      newKeys: const SecureKeyStore('restored-identity'),
      sodium: sodium,
    );
    await vault.settle();
    final files = await FileStore.open();
    final db = await openMemoryDatabase(leftovers: files.leftoverCards);
    final library = Library(CardRepository(db), files);
    await library.load();
    final friends = await Friends.open(sodium, keys, FriendRepository(db));
    final mail = Mail(library, friends, MailRepository(db));
    runApp(
      MemoryApp(
        // 다시 시작하면 앞의 화면을 모두 버린다.
        key: UniqueKey(),
        library: library,
        friends: friends,
        mail: mail,
        keeper: Keeper(
          vault: vault,
          db: db,
          friends: friends,
          mail: mail,
          temporary: getTemporaryDirectory,
          restart: _start,
        ),
        links: _links,
      ),
    );
  } on Exception catch (e) {
    debugPrint('start failed: ${e.runtimeType}');
    runApp(StartFailedApp(onRetry: _start));
  }
}

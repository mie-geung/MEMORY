import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/background_time.dart';
import 'l10n/app_localizations.dart';
import 'models/memory_link.dart';
import 'net/post_office.dart';
import 'screens/link_page.dart';
import 'screens/main_page.dart';
import 'screens/moved_page.dart';
import 'screens/start_page.dart';
import 'state/friends.dart';
import 'state/keeper.dart';
import 'state/library.dart';
import 'state/mail.dart';
import 'state/push.dart';
import 'theme/memory_colors.dart';
import 'widgets/common.dart';

class MemoryApp extends StatelessWidget {
  const MemoryApp({
    super.key,
    required this.library,
    required this.friends,
    required this.mail,
    this.keeper,
    this.links = const Stream.empty(),
  });

  final Library library;
  final Friends friends;
  final Mail mail;

  /// 백업하고 지우는 일. 화면만 시험할 때는 없어도 된다.
  final Keeper? keeper;

  /// 앱을 연 링크. 앱이 꺼져 있을 때 누른 것도 첫 값으로 온다.
  final Stream<Uri> links;

  @override
  Widget build(BuildContext context) => LibraryScope(
    library: library,
    child: FriendsScope(
      friends: friends,
      child: MailScope(
        mail: mail,
        child: switch (keeper) {
          final keeper? => KeeperScope(
            keeper: keeper,
            child: _Shell(home: _Root(links: links)),
          ),
          null => _Shell(home: _Root(links: links)),
        },
      ),
    ),
  );
}

/// 이름을 정했는지에 따라 첫 화면을 고르고, 받은 링크를 연다.
class _Root extends StatefulWidget {
  const _Root({required this.links});

  final Stream<Uri> links;

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver {
  late final _push = Push(_friends);
  late final Friends _friends = FriendsScope.read(context);
  late final Mail _mail = MailScope.read(context);
  StreamSubscription<Uri>? _links;

  /// 다른 휴대폰으로 옮긴 뒤 남은 사진을 보는 중이다.
  bool _looking = false;

  /// 이름을 정하기 전에 받은 링크.
  MemoryLink? _waiting;

  /// 지금 화면에 열려 있는 링크. 같은 링크를 두 번 눌러도 한 번만 연다.
  String? _open;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _links = widget.links.listen((uri) {
      final link = MemoryLink.find('$uri', _friends.server);
      if (link != null) {
        _onLink(link);
      } else if (mounted) {
        showMessage(context, AppLocalizations.of(context).linkUnknown);
      }
    });
    _push.listen(onArrived: _sync, onOpened: _onOpened);
    _wake();
  }

  @override
  void dispose() {
    _push.dispose();
    _links?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _wake();
    if (state == AppLifecycleState.hidden && _friends.ready) _flush();
  }

  /// 앱을 켜거나 돌아왔다.
  Future<void> _wake() async {
    unawaited(_sync());
    if (await _push.start()) await _onOpened();
  }

  /// 알림을 눌렀다. 새로 온 것이 있으면 바로 보여 준다.
  Future<void> _onOpened() async {
    _mail.showNow = true;
    await _sync();
    // 도착 화면은 다음 그림에서 열린다. 온 것이 없으면 없던 일로 한다.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    _mail.showNow = false;
  }

  /// 되돌리기를 기다리던 사진을 나가면서 바로 보낸다.
  Future<void> _flush() async {
    try {
      await finishInBackground(_mail.flush);
    } on Exception catch (e) {
      debugPrint('flush failed: ${e.runtimeType}');
    }
  }

  Future<void> _sync() async {
    if (!_friends.ready || _friends.moved) return;
    try {
      await _mail.sync();
    } on PostError catch (e) {
      debugPrint('sync failed: ${e.code}');
    } on Exception catch (e) {
      debugPrint('sync failed: ${e.runtimeType}');
    }
  }

  Future<void> _onLink(MemoryLink link) async {
    if (!_friends.ready) return setState(() => _waiting = link);
    if (_open == link.id) return;
    _open = link.id;
    await Navigator.push(context, fadeRoute<void>(pageOf(link)));
    if (_open == link.id) _open = null;
  }

  @override
  Widget build(BuildContext context) {
    final friends = FriendsScope.of(context);
    if (friends.keyLost) return const KeyLostPage();
    if (!friends.ready) {
      return StartPage(hasLink: _waiting != null, onLink: _onLink);
    }
    if (friends.moved && !_looking) {
      return MovedPage(onLook: () => setState(() => _looking = true));
    }
    if (_waiting case final link?) {
      _waiting = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onLink(link);
      });
    }
    return PushScope(push: _push, child: const MainPage());
  }
}

/// 저장된 카드를 읽지 못했을 때.
class StartFailedApp extends StatelessWidget {
  const StartFailedApp({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _Shell(
    home: Builder(
      builder: (context) {
        final l = AppLocalizations.of(context);
        return Scaffold(
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  const Icon(
                    Icons.image_outlined,
                    size: 56,
                    color: MemoryColors.secondary,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    l.startFailed,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l.startFailedBody,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.5,
                      color: MemoryColors.secondary,
                    ),
                  ),
                  const SizedBox(height: 32),
                  PillButton(label: l.retry, onTap: onRetry),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _Shell extends StatelessWidget {
  const _Shell({required this.home});

  final Widget home;

  /// 글꼴은 휴대폰 기본 글꼴 하나만 쓴다(방향 F 규칙판).
  static final _theme = ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: MemoryColors.background,
    colorScheme: const ColorScheme.light(
      primary: MemoryColors.ink,
      surface: MemoryColors.background,
      onSurface: MemoryColors.ink,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: MemoryColors.ink,
      actionTextColor: MemoryColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MEMORY',
    debugShowCheckedModeBanner: false,
    theme: _theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    // 화면이 따로 정하지 않으면 시계와 배터리를 어둡게 보여 준다.
    builder: (_, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: child!,
    ),
    home: home,
  );
}

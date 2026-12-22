import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../state/library.dart';
import '../state/friends.dart';
import '../state/mail.dart';
import '../state/push.dart';
import '../widgets/common.dart';
import '../widgets/nav_bar.dart';
import 'arrived_page.dart';
import 'friends_page.dart';
import 'home_page.dart';
import 'notify_page.dart';

/// 홈과 친구를 아래 메뉴로 오간다.
class MainPage extends StatefulWidget {
  const MainPage({super.key});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  int _tab = 0;

  /// 홈에서 내 사진을 보는지. 켤 때 받은 사진이 있으면 받은 사진부터 본다.
  /// 보는 중에 사진이 와도 저절로 바뀌지 않는다.
  late bool _mine = LibraryScope.read(context).received.isEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MailScope.of(context);
    FriendsScope.of(context);
    PushScope.of(context);
    // 다른 화면에서 돌아왔을 때도 다시 본다.
    ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _showArrived()) return;
      _askToNotify();
      if (_isCurrent && MailScope.read(context).takeNewer()) {
        showMessage(context, AppLocalizations.of(context).needsUpdate);
      }
    });
  }

  /// 꾸미거나 다른 사진을 보는 중이면 방해하지 않는다. 홈의 빨간 점이 대신 알린다.
  /// 알림을 눌러 들어왔으면 하던 일 위에 바로 보여 준다.
  bool _showArrived() {
    final mail = MailScope.read(context);
    final arrivals = mail.takeArrived();
    if (arrivals.isEmpty || !(_isCurrent || mail.showNow)) return false;
    mail.showNow = false;
    // 내 사진에 온 반응이면 내 사진을, 아니면 받은 사진을 보여 준다.
    setState(() => _mine = !arrivals.last.card.isReceived);
    Navigator.push(context, fadeRoute<void>(ArrivedPage(arrivals: arrivals)));
    return true;
  }

  bool get _isCurrent => ModalRoute.of(context)?.isCurrent == true;

  /// 첫 친구가 생기고 홈으로 돌아왔을 때 한 번 묻는다.
  void _askToNotify() {
    final push = PushScope.of(context);
    if (!push.canAsk || !_isCurrent) return;
    if (FriendsScope.read(context).friends.isEmpty) return;
    Navigator.push(context, fadeRoute<void>(NotifyPage(push: push)));
  }

  Future<void> _create() async {
    // 다 만들고 돌아오면 방금 만든 사진이 보이게 한다.
    if (await createCard(context) && mounted) {
      setState(() {
        _tab = 0;
        _mine = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: switch (_tab) {
        0 => HomePage(
          mine: _mine,
          onMine: (mine) => setState(() => _mine = mine),
          onCreate: _create,
        ),
        _ => const FriendsPage(),
      },
    ),
    floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    floatingActionButton: NavBar(
      tab: _tab,
      onTab: (tab) => setState(() => _tab = tab),
      onCreate: _create,
    ),
  );
}

/// 아래 메뉴와 그 위 틈까지의 자리.
double navSpace(BuildContext context) =>
    NavBar.height +
    kFloatingActionButtonMargin +
    MediaQuery.viewPaddingOf(context).bottom +
    12;

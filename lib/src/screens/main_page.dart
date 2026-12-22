import 'package:flutter/material.dart';

import '../state/library.dart';
import '../state/mail.dart';
import '../widgets/common.dart';
import '../widgets/nav_bar.dart';
import 'arrived_page.dart';
import 'friends_page.dart';
import 'home_page.dart';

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
    WidgetsBinding.instance.addPostFrameCallback((_) => _showArrived());
  }

  /// 꾸미거나 다른 사진을 보는 중이면 방해하지 않는다. 홈의 빨간 점이 대신 알린다.
  void _showArrived() {
    if (!mounted) return;
    final cards = MailScope.read(context).takeArrived();
    if (cards.isEmpty || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() => _mine = false);
    Navigator.push(context, fadeRoute<void>(ArrivedPage(cards: cards)));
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

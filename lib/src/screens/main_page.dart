import 'package:flutter/material.dart';

import '../widgets/nav_bar.dart';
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

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: switch (_tab) {
        0 => const HomePage(),
        _ => const FriendsPage(),
      },
    ),
    floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    floatingActionButton: NavBar(
      tab: _tab,
      onTab: (tab) => setState(() => _tab = tab),
      onCreate: () => createCard(context),
    ),
  );
}

/// 아래 메뉴와 그 위 틈까지의 자리.
double navSpace(BuildContext context) =>
    NavBar.height +
    kFloatingActionButtonMargin +
    MediaQuery.viewPaddingOf(context).bottom +
    12;

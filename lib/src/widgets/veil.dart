import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/memory_colors.dart';
import 'common.dart';

/// 열기 전에 사진을 가린다. 무엇인지 알아볼 수 없게 흐리고 어둡게 한다.
class Veil extends StatelessWidget {
  const Veil({
    super.key,
    required this.title,
    required this.body,
    required this.label,
    required this.onOpen,
  });

  final String title;
  final String body;
  final String label;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
      // 아래의 카드를 넘기거나 누를 수 없다. 위아래로 다른 사진은 볼 수 있다.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        onHorizontalDragStart: (_) {},
        child: ColoredBox(
          color: const Color(0xB3111111),
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 96, 32, 48),
              child: Column(
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: MemoryColors.card,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    body,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      color: Color(0xCCFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 28),
                  PillButton(light: true, label: label, onTap: onOpen),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 목록에서 가린 사진. 색만 어렴풋이 보인다.
class Blurred extends StatelessWidget {
  const Blurred({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => on
      ? ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: 24,
            sigmaY: 24,
            tileMode: TileMode.clamp,
          ),
          child: child,
        )
      : child;
}

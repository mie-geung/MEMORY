import 'package:flutter/material.dart';

import '../models/photo_card.dart';
import '../theme/memory_colors.dart';

/// 검정 알약 버튼 하나가 화면의 주 동작이다.
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.light = false,
  });

  final String label;
  final VoidCallback? onTap;

  /// 사진 위에 놓는 흰 버튼.
  final bool light;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedOpacity(
        opacity: onTap == null ? 0.3 : 1,
        duration: const Duration(milliseconds: 150),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.symmetric(horizontal: light ? 20 : 32),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: light ? MemoryColors.card : MemoryColors.ink,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: light ? MemoryColors.ink : MemoryColors.card,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 화면 위쪽의 '닫기', '완료' 같은 글씨 버튼. 누르는 자리는 44로 넉넉하다.
class BarButton extends StatelessWidget {
  const BarButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.color,
    this.strong = false,
  });

  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool strong;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              color: color,
              fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 카드를 화면에 맞춘다. 화면 비율이 카드와 거의 같으면 꽉 채우고,
/// 많이 다르면(작은 휴대폰, 태블릿) 잘리지 않게 안에 넣는다.
class CardFit extends StatelessWidget {
  const CardFit({super.key, required this.builder});

  final Widget Function(BuildContext context, double scale) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final sx = box.maxWidth / canvasSize.width;
      final sy = box.maxHeight / canvasSize.height;
      final small = sx < sy ? sx : sy, big = sx < sy ? sy : sx;
      final scale = big / small < 1.04 ? big : small;
      final size = canvasSize * scale;
      return ClipRect(
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: size.width,
          maxHeight: size.height,
          child: SizedBox.fromSize(size: size, child: builder(context, scale)),
        ),
      );
    },
  );
}

/// 화면이 겹치듯 조용히 바뀐다.
Route<T> fadeRoute<T>(Widget page) => PageRouteBuilder<T>(
  pageBuilder: (_, _, _) => page,
  transitionDuration: const Duration(milliseconds: 250),
  reverseTransitionDuration: const Duration(milliseconds: 200),
  transitionsBuilder: (_, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
    child: child,
  ),
);

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));

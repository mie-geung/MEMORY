import 'dart:math' as math;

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
    container: true,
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

/// 카드가 화면에서 차지하는 자리. 화면 비율이 카드와 거의 같으면 꽉 채우고,
/// 많이 다르면(작은 휴대폰, 태블릿) 잘리지 않게 시계 아래에 넣는다.
Rect cardRect(Size screen, EdgeInsets padding) {
  final sx = screen.width / canvasSize.width;
  final sy = screen.height / canvasSize.height;
  final fills = math.max(sx, sy) / math.min(sx, sy) < 1.04;
  final area = fills
      ? Offset.zero & screen
      : padding.deflateRect(Offset.zero & screen);
  final fit = fills
      ? math.max(sx, sy)
      : math.min(
          area.width / canvasSize.width,
          area.height / canvasSize.height,
        );
  return Rect.fromCenter(
    center: area.center,
    width: canvasSize.width * fit,
    height: canvasSize.height * fit,
  );
}

/// 카드가 화면을 꽉 채우는지. 아니면 시계가 카드 밖 밝은 여백에 놓인다.
bool cardFills(BuildContext context) =>
    cardRect(MediaQuery.sizeOf(context), MediaQuery.paddingOf(context)).top <=
    0;

/// 카드를 [cardRect]에 놓는다.
class CardFit extends StatelessWidget {
  const CardFit({super.key, required this.builder});

  final Widget Function(BuildContext context, double scale) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final rect = cardRect(box.biggest, MediaQuery.paddingOf(context));
      return Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: builder(context, rect.width / canvasSize.width),
          ),
        ],
      );
    },
  );
}

/// 카드 위에 놓는 버튼들. 카드 밖 여백으로 나가지 않는다.
class CardOverlay extends StatelessWidget {
  const CardOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final screen = Offset.zero & box.biggest;
      final padding = MediaQuery.paddingOf(context);
      final rect = cardRect(box.biggest, padding).intersect(screen);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: EdgeInsets.fromLTRB(
                  math.max(0, padding.left - rect.left),
                  math.max(0, padding.top - rect.top),
                  math.max(0, padding.right - (screen.right - rect.right)),
                  math.max(0, padding.bottom - (screen.bottom - rect.bottom)),
                ),
              ),
              child: child,
            ),
          ),
        ],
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

/// 기다리던 일이 끝나서 스스로 닫는 화면이 쓴다. 그사이 도착 화면이 위에 열렸으면
/// 그것은 그대로 두고, 이미 닫힌 화면이면 아무것도 하지 않는다.
///
/// 화면을 연 쪽이 답을 받지 않을 수도 있어서, 답의 종류를 여기서 따지지 않는다.
void closePage(BuildContext context, [Object? result]) {
  final ModalRoute<dynamic> route = ModalRoute.of(context)!;
  if (route.isCurrent) {
    Navigator.pop(context, result);
  } else if (route.isActive) {
    Navigator.removeRoute(context, route, result);
  }
}

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));

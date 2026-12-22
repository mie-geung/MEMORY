import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/memory_colors.dart';

/// 홈과 친구 화면 아래의 흰 알약. 가운데 +는 새 사진이다.
class NavBar extends StatelessWidget {
  const NavBar({
    super.key,
    required this.tab,
    required this.onTab,
    required this.onCreate,
  });

  static const height = 56.0;

  final int tab;
  final ValueChanged<int> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget label(int index, String text) => Semantics(
      button: true,
      selected: tab == index,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTab(index),
        child: SizedBox(
          width: 88,
          height: height,
          child: Center(
            child: Text(
              text,
              maxLines: 1,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.4),
              style: TextStyle(
                fontSize: 13,
                fontWeight: tab == index ? FontWeight.w700 : FontWeight.w500,
                color: tab == index ? MemoryColors.ink : MemoryColors.secondary,
              ),
            ),
          ),
        ),
      ),
    );
    return Container(
      height: height,
      decoration: const ShapeDecoration(
        shape: StadiumBorder(),
        color: MemoryColors.card,
        shadows: [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label(0, l.home),
          Semantics(
            button: true,
            label: l.pickPhoto,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onCreate,
              child: Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: MemoryColors.ink,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.add, color: MemoryColors.card),
              ),
            ),
          ),
          label(1, l.friends),
        ],
      ),
    );
  }
}

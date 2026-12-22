import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import 'settings_page.dart';

/// 백업으로 새 휴대폰에 옮긴 뒤의 옛 휴대폰. 사진은 계속 볼 수 있다.
class MovedPage extends StatelessWidget {
  const MovedPage({super.key, required this.onLook});

  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: Notice(
          title: l.movedTitle,
          body: l.movedPageBody,
          children: [
            PillButton(label: l.seePhotos, onTap: onLook),
            const SizedBox(height: 8),
            BarButton(
              label: l.eraseHere,
              color: MemoryColors.alertText,
              onTap: () => eraseAll(context),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../net/post_office.dart';
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';

/// 화면 가운데에 제목과 설명, 할 일 하나를 둔다. 글씨가 커지면 넘겨 볼 수 있다.
class Notice extends StatelessWidget {
  const Notice({
    super.key,
    required this.title,
    this.body,
    this.top,
    this.children = const [],
  });

  final String title;
  final String? body;
  final Widget? top;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (top case final top?) ...[top, const SizedBox(height: 28)],
          Text(title, textAlign: TextAlign.center, style: MemoryText.title),
          if (body case final body?) ...[
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                height: 1.5,
                color: MemoryColors.secondary,
              ),
            ),
          ],
          const SizedBox(height: 32),
          ...children,
        ],
      ),
    ),
  );
}

/// 서버의 거절을 짧은 말로 바꾼다.
String errorText(AppLocalizations l, PostError e) => switch (e.code) {
  PostError.offline => l.offline,
  'moved' => l.movedBody,
  'server_full' => l.serverFull,
  'too_many_people' => l.tooManyPeople,
  _ => l.tryLater,
};

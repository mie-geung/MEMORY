import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';
import 'theme/memory_colors.dart';
import 'theme/memory_text.dart';

class MemoryApp extends StatelessWidget {
  const MemoryApp({super.key});

  /// 글꼴은 휴대폰 기본 글꼴 하나만 쓴다(방향 F 규칙판).
  static final _theme = ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: MemoryColors.background,
    colorScheme: const ColorScheme.light(
      primary: MemoryColors.ink,
      surface: MemoryColors.background,
      onSurface: MemoryColors.ink,
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MEMORY',
    debugShowCheckedModeBanner: false,
    theme: _theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const _StartPage(),
  );
}

/// S1에서 사진 모음 화면으로 바뀐다.
class _StartPage extends StatelessWidget {
  const _StartPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          AppLocalizations.of(context).emptyTitle,
          textAlign: TextAlign.center,
          style: MemoryText.title,
        ),
      ),
    ),
  );
}

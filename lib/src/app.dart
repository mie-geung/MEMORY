import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n/app_localizations.dart';
import 'screens/home_page.dart';
import 'state/library.dart';
import 'theme/memory_colors.dart';

class MemoryApp extends StatelessWidget {
  const MemoryApp({super.key, required this.library});

  final Library library;

  /// 글꼴은 휴대폰 기본 글꼴 하나만 쓴다(방향 F 규칙판).
  static final _theme = ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: MemoryColors.background,
    colorScheme: const ColorScheme.light(
      primary: MemoryColors.ink,
      surface: MemoryColors.background,
      onSurface: MemoryColors.ink,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: MemoryColors.ink,
      actionTextColor: MemoryColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );

  @override
  Widget build(BuildContext context) => LibraryScope(
    library: library,
    child: MaterialApp(
      title: 'MEMORY',
      debugShowCheckedModeBanner: false,
      theme: _theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // 화면이 따로 정하지 않으면 시계와 배터리를 어둡게 보여 준다.
      builder: (_, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: child!,
      ),
      home: const HomePage(),
    ),
  );
}

import 'package:flutter/painting.dart';

import 'memory_colors.dart';

/// 글씨 크기는 세 단계뿐이다(방향 F 규칙판). 강조는 굵기와 회색으로만 한다.
abstract final class MemoryText {
  static const title = TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    color: MemoryColors.ink,
  );
  static const body = TextStyle(fontSize: 16, color: MemoryColors.ink);
  static const caption = TextStyle(fontSize: 13, color: MemoryColors.secondary);
}

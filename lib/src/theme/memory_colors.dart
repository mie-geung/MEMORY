import 'package:flutter/painting.dart';

/// 앱의 색(Figma 방향 F 규칙판). 화면 파일은 여기 이름만 쓴다.
abstract final class MemoryColors {
  static const background = Color(0xFFF2F1EE);
  static const card = Color(0xFFFFFFFF);

  /// 사진 뒷면 종이.
  static const paper = Color(0xFFF7F5F0);
  static const ink = Color(0xFF111111);
  static const secondary = Color(0xFF8A8A8E);
  static const line = Color(0xFFE2E0DB);

  /// 사진 위에 얹는 반투명 도구 알약.
  static const glass = Color(0x8C2A2A2A);

  /// 펜과 글자의 기본 색 8가지. 손가락 옆 고리에 이 순서로 놓인다.
  static const pens = [
    ink,
    card,
    secondary,
    Color(0xFFFF383C),
    Color(0xFFF2994A),
    Color(0xFF2BA84A),
    Color(0xFF2F6FE4),
    Color(0xFF9B6CF0),
  ];

  /// 사진이 없는 친구의 얼굴 바탕.
  static const faces = [
    Color(0xFFD98E73),
    Color(0xFF6F8FAF),
    Color(0xFF7FA37A),
    Color(0xFFA08BB5),
  ];
}

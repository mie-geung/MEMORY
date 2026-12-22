import 'package:flutter/painting.dart';

/// 앱의 색(Figma 방향 F 규칙판). 화면 파일은 여기 이름만 쓴다.
abstract final class MemoryColors {
  static const background = Color(0xFFF2F1EE);
  static const card = Color(0xFFFFFFFF);

  /// 사진 뒷면 종이.
  static const paper = Color(0xFFF7F5F0);
  static const ink = Color(0xFF111111);

  /// 설명 글씨. 회색 바탕에서도 대비가 4.5를 넘는다.
  static const secondary = Color(0xFF6B6B70);

  /// 새 사진 점과 보내지 못한 것.
  static const alert = Color(0xFFFF383C);

  /// 작은 글씨에 쓰는 빨강. 흰 바탕에서도 읽힌다.
  static const alertText = Color(0xFFD70015);

  /// 고르지 않은 제목. 큰 글씨라 대비가 3을 넘으면 된다.
  static const faint = Color(0xFF8A8A8E);
  static const line = Color(0xFFE2E0DB);

  /// 사진 위에 얹는 반투명 도구 알약.
  static const glass = Color(0x8C2A2A2A);

  /// 펜과 글자의 기본 색 8가지. 손가락 옆 고리에 이 순서로 놓인다.
  static const pens = [
    ink,
    card,
    Color(0xFF8A8A8E),
    alert,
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

import 'package:flutter/widgets.dart';

/// 휴대폰에서 '동작 줄이기'를 켰는지. 켰으면 날아다니지 않고 천천히 나타난다.
bool reduceMotion(BuildContext context) {
  final f = View.of(context).platformDispatcher.accessibilityFeatures;
  return f.reduceMotion || f.disableAnimations;
}

/// 정해 둔 장면(때, 값) 사이를 끊기지 않게 잇는다. 처음과 끝에서는 멈춰 있다.
double glide(List<(double, double)> scenes, double at) {
  if (at <= scenes.first.$1) return scenes.first.$2;
  if (at >= scenes.last.$1) return scenes.last.$2;
  final i = scenes.lastIndexWhere((s) => s.$1 <= at);
  // 양옆 장면을 보고 지나가는 빠르기를 정한다. 방향이 바뀌는 곳에서는 멈춘다.
  double speed(int i) {
    if (i == 0 || i == scenes.length - 1) return 0;
    final (a, b, c) = (scenes[i - 1], scenes[i], scenes[i + 1]);
    final before = (b.$2 - a.$2) / (b.$1 - a.$1);
    final after = (c.$2 - b.$2) / (c.$1 - b.$1);
    if (before * after <= 0) return 0;
    return 2 * before * after / (before + after);
  }

  final (from, to) = (scenes[i], scenes[i + 1]);
  final span = to.$1 - from.$1;
  final t = (at - from.$1) / span;
  final t2 = t * t, t3 = t2 * t;
  return from.$2 * (2 * t3 - 3 * t2 + 1) +
      to.$2 * (3 * t2 - 2 * t3) +
      speed(i) * span * (t3 - 2 * t2 + t) +
      speed(i + 1) * span * (t3 - t2);
}

/// 종이 한 장의 그림자. [strength]가 0이면 없다.
List<BoxShadow> paperShadow([double strength = 1, double scale = 1]) => [
  BoxShadow(
    color: const Color(0xFF000000).withValues(alpha: .12 * strength),
    blurRadius: 32 * scale,
    offset: Offset(0, 14 * scale),
  ),
];

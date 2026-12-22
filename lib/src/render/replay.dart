import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../models/photo_card.dart';
import 'card_assets.dart';
import 'side_painter.dart';

/// 카드 한 면을 그린 순서대로 다시 보여 주는 시간표.
/// 획은 그린 속도대로, 글자는 한 자씩, 붙인 사진은 살짝 내려앉으며 나온다.
class ReplayPlan {
  ReplayPlan._(this._steps, this.duration);

  factory ReplayPlan(List<CardItem> items) {
    final steps = <_Step>[];
    var now = 0.0;
    for (final item in items) {
      final times = item is StrokeItem ? _strokeTimes(item) : null;
      final length = switch (item) {
        StrokeItem() => math.max(times!.last, _minStroke),
        TextItem() => math.max(
          item.text.characters.length * _perLetter,
          _minText,
        ),
        StickerItem() => _sticker,
        UnknownItem() => 0.0,
      };
      steps.add(_Step(now, length, times));
      if (length > 0) now += length + _between;
    }
    if (now == 0) return ReplayPlan._(steps, Duration.zero);
    final natural = now - _between;
    final total = natural.clamp(_shortest, _longest);
    final speed = total / natural;
    return ReplayPlan._([
      for (final s in steps) _Step(s.start * speed, s.length * speed, s.times),
    ], Duration(milliseconds: total.round()));
  }

  /// '동작 줄이기'에서 쓰는 시간표. 움직이지 않고 하나씩 그 자리에 나타난다.
  factory ReplayPlan.still(List<CardItem> items) {
    final count = items.where((i) => i is! UnknownItem).length;
    if (count == 0) {
      return ReplayPlan._([
        for (final _ in items) const _Step(0, 0, null),
      ], Duration.zero);
    }
    final gap = math.min(_appear, _longest / (count + 1));
    var shown = 0;
    return ReplayPlan._([
      for (final item in items)
        _Step(gap * (item is UnknownItem ? shown : ++shown), 0, null),
    ], Duration(milliseconds: (gap * (count + 1)).ceil()));
  }

  static const _appear = 400.0;
  static const _longest = 5000.0;
  static const _shortest = 1200.0;

  /// 손을 멈춘 시간은 이만큼만 보여 준다.
  static const _pause = 120.0;
  static const _between = 120.0;
  static const _minStroke = 60.0;
  static const _perLetter = 70.0;
  static const _minText = 200.0;
  static const _sticker = 380.0;

  final List<_Step> _steps;

  /// 보여 줄 것이 없으면 0.
  final Duration duration;

  /// 점마다의 시각. 멈춘 시간은 줄이고, 거꾸로 가는 시각은 0으로 본다.
  static List<double> _strokeTimes(StrokeItem s) {
    var now = 0.0;
    return [
      if (s.points.isEmpty) 0,
      for (var i = 0; i < s.points.length; i++)
        now += i == 0
            ? 0
            : (s.points[i].ms - s.points[i - 1].ms).clamp(0, _pause).toDouble(),
    ];
  }

  /// [index]번째 것이 [ms]에 얼마나 나왔는지. 0이면 아직, 1이면 다 나온 것이다.
  double progress(int index, double ms) {
    final step = _steps[index];
    if (ms >= duration.inMilliseconds || ms >= step.start + step.length) {
      return 1;
    }
    if (ms <= step.start) return 0;
    final part = (ms - step.start) / step.length;
    final times = step.times;
    if (times == null || times.length < 2 || times.last == 0) return part;
    // 획은 그 시각까지 그린 점의 비율로 바꾼다.
    final at = part * times.last;
    var low = 0, high = times.length - 1;
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      times[mid] <= at ? low = mid : high = mid;
    }
    final gap = times[high] - times[low];
    final inside = gap == 0 ? 0 : ((at - times[low]) / gap).clamp(0, 1);
    return (low + inside) / (times.length - 1);
  }
}

class _Step {
  const _Step(this.start, this.length, this.times);

  final double start;
  final double length;
  final List<double>? times;
}

class ReplayPainter extends CustomPainter {
  ReplayPainter(this.card, this.side, this.assets, this.plan, this.time)
    : super(repaint: time);

  final PhotoCard card;
  final CardSide side;
  final CardAssets assets;
  final ReplayPlan plan;

  /// 0에서 1까지.
  final Animation<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(
      size.width / canvasSize.width,
      size.height / canvasSize.height,
    );
    final ms = time.value * plan.duration.inMilliseconds;
    paintSide(
      canvas,
      card,
      side,
      assets,
      progressOf: (i) => plan.progress(i, ms),
    );
  }

  @override
  bool shouldRepaint(ReplayPainter old) =>
      !identical(old.card, card) || old.side != side || old.plan != plan;
}

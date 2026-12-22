import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/photo_card.dart';
import '../theme/memory_colors.dart';
import 'card_assets.dart';

/// 글자의 기본 크기. 실제 크기는 여기에 scale을 곱한다.
const _textStyle = TextStyle(
  fontSize: 32,
  height: 1.3,
  fontWeight: FontWeight.w700,
  letterSpacing: -0.6,
);

final _textCache = Expando<TextPainter>();

TextPainter textPainterFor(TextItem item) => _textCache[item] ??= TextPainter(
  text: TextSpan(
    text: item.text,
    style: _textStyle.copyWith(
      color: item.color,
      fontFamily: defaultTargetPlatform == TargetPlatform.iOS
          ? 'CupertinoSystemDisplay'
          : null,
    ),
  ),
  textDirection: TextDirection.ltr,
)..layout(maxWidth: 340);

Size sizeOf(PlacedItem item) => switch (item) {
  TextItem() => textPainterFor(item).size,
  StickerItem() => item.size,
};

/// 고른 것 둘레의 점선 상자. 글자에 너무 붙지 않게 조금 띄운다.
Rect frameOf(PlacedItem item) {
  final pad = 12 / item.scale;
  final size = sizeOf(item);
  return Rect.fromCenter(
    center: Offset.zero,
    width: size.width + pad * 2,
    height: size.height + pad * 2,
  );
}

/// 카드 좌표를 [item] 안쪽 좌표(가운데가 0,0)로 바꾼다.
Offset toLocal(PlacedItem item, Offset point) {
  final d = point - item.center;
  final c = math.cos(-item.rotation), s = math.sin(-item.rotation);
  return Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c) / item.scale;
}

/// [item] 안쪽 좌표를 카드 좌표로 바꾼다.
Offset toCanvas(PlacedItem item, Offset local) {
  final p = local * item.scale;
  final c = math.cos(item.rotation), s = math.sin(item.rotation);
  return item.center + Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
}

PlacedItem? hitTest(List<CardItem> items, Offset point) {
  for (final item in items.reversed) {
    if (item is PlacedItem && frameOf(item).contains(toLocal(item, point))) {
      return item;
    }
  }
  return null;
}

/// 획의 점들을 부드러운 선으로 잇는다.
Path strokePath(List<StrokePoint> points) {
  final path = Path();
  if (points.isEmpty) return path;
  final first = points.first.offset;
  path.moveTo(first.dx, first.dy);
  if (points.length == 1) {
    path.lineTo(first.dx + 0.1, first.dy);
    return path;
  }
  for (var i = 1; i < points.length - 1; i++) {
    final p = points[i].offset;
    final mid = (p + points[i + 1].offset) / 2;
    path.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
  }
  final last = points.last.offset;
  path.lineTo(last.dx, last.dy);
  return path;
}

final _pathCache = Expando<Path>();

/// [progress]가 1보다 작으면 그만큼의 점까지만 그린다.
void paintStroke(Canvas canvas, StrokeItem s, [double progress = 1]) =>
    canvas.drawPath(
      progress < 1
          ? strokePath(_firstPoints(s.points, progress))
          : _pathCache[s] ??= strokePath(s.points),
      Paint()
        ..color = s.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

/// 앞쪽 점들. 마지막 점은 다음 점 쪽으로 조금씩 옮겨 끊기지 않게 한다.
List<StrokePoint> _firstPoints(List<StrokePoint> points, double progress) {
  if (points.length < 2) return points;
  final at = progress * (points.length - 1);
  final n = at.floor();
  if (n >= points.length - 1) return points;
  return [
    ...points.take(n + 1),
    StrokePoint(
      Offset.lerp(points[n].offset, points[n + 1].offset, at - n)!,
      points[n].ms,
    ),
  ];
}

/// 글자의 앞쪽만 보이게 자른다. 줄바꿈과 자리는 다 쓴 모습 그대로다.
void _clipText(Canvas canvas, TextItem item, Offset origin, double progress) {
  final letters = item.text.characters;
  final shown = letters.take((letters.length * progress).ceil()).string.length;
  final path = Path();
  final boxes = textPainterFor(item).getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: shown),
    boxHeightStyle: ui.BoxHeightStyle.max,
  );
  for (final box in boxes) {
    path.addRect(box.toRect().shift(origin));
  }
  canvas.clipPath(path);
}

/// [progress]는 다시 그려지는 동안 나온 정도(0~1).
void _paintItem(
  Canvas canvas,
  CardItem item,
  CardAssets assets, [
  double progress = 1,
]) {
  if (progress <= 0) return;
  if (item is StrokeItem) return paintStroke(canvas, item, progress);
  if (item is! PlacedItem) return;
  canvas
    ..save()
    ..translate(item.center.dx, item.center.dy)
    ..rotate(item.rotation)
    ..scale(item.scale);
  final size = sizeOf(item);
  final origin = Offset(-size.width / 2, -size.height / 2);
  switch (item) {
    case TextItem():
      if (progress < 1) _clipText(canvas, item, origin, progress);
      textPainterFor(item).paint(canvas, origin);
    case StickerItem():
      final image = assets[item.file];
      if (image != null) {
        // 살짝 큰 모습에서 제 크기로 내려앉는다.
        final settled = Curves.easeOutCubic.transform(progress);
        if (progress < 1) canvas.scale(1.14 - 0.14 * settled);
        canvas.drawImageRect(
          image,
          Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
          origin & size,
          Paint()
            ..color = Color.fromRGBO(0, 0, 0, settled)
            ..filterQuality = FilterQuality.medium,
        );
      }
  }
  canvas.restore();
}

/// 카드 한 면을 [canvasSize] 좌표로 그린다.
/// [focusId]를 주면 그것만 또렷하게 두고 나머지는 흐리게 한다.
/// [progressOf]는 다시 그려지는 동안 몇 번째 것이 얼마나 나왔는지 알려 준다.
void paintSide(
  Canvas canvas,
  PhotoCard card,
  CardSide side,
  CardAssets assets, {
  int? focusId,
  double Function(int index)? progressOf,
}) {
  final bounds = Offset.zero & canvasSize;
  canvas
    ..save()
    ..clipRect(bounds);
  if (side == CardSide.back) {
    canvas.drawColor(MemoryColors.paper, BlendMode.src);
    _paintDate(canvas, card.createdAt);
  } else {
    canvas.drawColor(MemoryColors.line, BlendMode.src);
    final photo = assets[card.photo];
    if (photo != null) {
      paintImage(
        canvas: canvas,
        rect: bounds,
        image: photo,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      );
    }
  }
  final items = card.items(side);
  final under = card.under[side] ?? const [];
  if (focusId == null) {
    for (final item in under) {
      _paintItem(canvas, item, assets);
    }
    for (var i = 0; i < items.length; i++) {
      _paintItem(canvas, items[i], assets, progressOf?.call(i) ?? 1);
    }
  } else {
    canvas.saveLayer(bounds, Paint()..color = const Color(0x59000000));
    for (final item in under) {
      _paintItem(canvas, item, assets);
    }
    for (final item in items) {
      if (item.id != focusId) _paintItem(canvas, item, assets);
    }
    canvas.restore();
    for (final item in items) {
      if (item.id == focusId) _paintItem(canvas, item, assets);
    }
  }
  canvas.restore();
}

/// 뒷면 오른쪽에 세로로 적히는 날짜. 사용자가 적지 않아도 된다.
void _paintDate(Canvas canvas, DateTime date) {
  final text = TextPainter(
    text: TextSpan(
      text: '${date.month}.${date.day.toString().padLeft(2, '0')}',
      style: const TextStyle(fontSize: 12, color: MemoryColors.secondary),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  canvas
    ..save()
    ..translate(376 + text.height / 2, 250)
    ..rotate(math.pi / 2);
  text.paint(canvas, Offset.zero);
  canvas.restore();
}

/// 넘기는 움직임에 쓸, 카드 한 면을 굳힌 그림.
ui.Image snapshotSide(
  PhotoCard card,
  CardSide side,
  CardAssets assets,
  double pixelRatio,
) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(pixelRatio);
  paintSide(canvas, card, side, assets);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(
    (canvasSize.width * pixelRatio).round(),
    (canvasSize.height * pixelRatio).round(),
  );
  picture.dispose();
  return image;
}

class SidePainter extends CustomPainter {
  /// [assetsVersion]은 사진을 새로 읽었을 때 바꿔 다시 그리게 한다.
  const SidePainter(
    this.card,
    this.side,
    this.assets, {
    this.focusId,
    this.assetsVersion = 0,
  });

  final PhotoCard card;
  final CardSide side;
  final CardAssets assets;
  final int? focusId;
  final int assetsVersion;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(
      size.width / canvasSize.width,
      size.height / canvasSize.height,
    );
    paintSide(canvas, card, side, assets, focusId: focusId);
  }

  @override
  bool shouldRepaint(SidePainter old) =>
      !identical(old.card, card) ||
      old.side != side ||
      old.focusId != focusId ||
      old.assetsVersion != assetsVersion;
}

/// 점선. 길이에 상관없이 같은 간격으로 끊는다.
void drawDashed(
  Canvas canvas,
  Path path,
  Paint paint, {
  double dash = 8,
  double gap = 6,
}) {
  for (final metric in path.computeMetrics()) {
    for (var d = 0.0; d < metric.length; d += dash + gap) {
      canvas.drawPath(metric.extractPath(d, d + dash), paint);
    }
  }
}

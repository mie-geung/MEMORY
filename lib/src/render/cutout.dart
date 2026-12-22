import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// 붙였을 때의 긴 변 크기(카드 좌표).
const _stickerSide = 170.0;
const _border = 4.0;
const _margin = 16.0;
const _shadow = Color(0x2E000000);
const _white = Color(0xFFFFFFFF);

typedef CutoutPng = ({Uint8List png, Size size});

/// [view] 크기로 꽉 차게 보이는 [photo]에서 [shape] 모양만 오려
/// 흰 테두리와 옅은 그림자를 두른 PNG로 만든다.
Future<CutoutPng> renderCutout(ui.Image photo, Size view, Path shape) =>
    _render(shape.getBounds().intersect(Offset.zero & view), (canvas, display) {
      final outline = Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = _border * 2 / display;
      canvas
        ..save()
        ..translate(0, 3 / display);
      final shadow = MaskFilter.blur(BlurStyle.normal, 4 / display);
      canvas
        ..drawPath(
          shape,
          Paint()
            ..color = _shadow
            ..maskFilter = shadow,
        )
        ..restore()
        ..drawPath(shape, outline..color = _white)
        ..drawPath(shape, Paint()..color = _white)
        ..clipPath(shape);
      _paintPhoto(canvas, photo, view);
    });

/// 화면에 보이는 만큼의 [photo]. '물건만'은 보이는 곳에서만 찾는다.
Future<ui.Image> visiblePart(ui.Image photo, Size view) async {
  const longSide = 1280;
  final ratio = longSide / view.longestSide;
  final recorder = ui.PictureRecorder();
  _paintPhoto(Canvas(recorder)..scale(ratio), photo, view);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (view.width * ratio).round(),
    (view.height * ratio).round(),
  );
  picture.dispose();
  return image;
}

/// 투명하지 않은 곳을 [view] 좌표로 잰다. 거의 비어 있으면 null.
Future<Rect?> opaqueArea(ui.Image object, Size view) async {
  final data = await object.toByteData();
  if (data == null) return null;
  final pixels = data.buffer.asUint8List();
  final w = object.width, h = object.height;
  var left = w, top = h, right = -1, bottom = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (pixels[(y * w + x) * 4 + 3] < 128) continue;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      bottom = y;
    }
  }
  if (right - left < 24 || bottom - top < 24) return null;
  final sx = view.width / w, sy = view.height / h;
  return Rect.fromLTRB(
    left * sx,
    top * sy,
    (right + 1) * sx,
    (bottom + 1) * sy,
  );
}

/// 배경이 투명한 [object]에 물건 모양을 따라 흰 테두리와 그림자를 두른다.
Future<CutoutPng> renderObject(ui.Image object, Size view, Rect area) =>
    _render(area, (canvas, display) {
      void draw(Offset shift, [Paint? paint]) => canvas.drawImageRect(
        object,
        Offset.zero & Size(object.width.toDouble(), object.height.toDouble()),
        shift & view,
        (paint ?? Paint())..filterQuality = FilterQuality.high,
      );
      final sigma = 4 / display;
      draw(
        Offset(0, 3 / display),
        Paint()
          ..colorFilter = const ColorFilter.mode(_shadow, BlendMode.srcIn)
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.decal,
          ),
      );
      const steps = 32;
      for (var i = 0; i < steps; i++) {
        draw(
          Offset.fromDirection(2 * math.pi * i / steps, _border / display),
          Paint()
            ..colorFilter = const ColorFilter.mode(_white, BlendMode.srcIn),
        );
      }
      draw(Offset.zero);
    });

void _paintPhoto(Canvas canvas, ui.Image photo, Size view) => paintImage(
  canvas: canvas,
  rect: Offset.zero & view,
  image: photo,
  fit: BoxFit.cover,
  filterQuality: FilterQuality.high,
);

/// [area]가 붙였을 때의 크기가 되게 그린다. [paint]는 화면 좌표로 그리고,
/// 1이 카드에서 얼마인지(display)를 받는다.
Future<CutoutPng> _render(
  Rect area,
  void Function(Canvas canvas, double display) paint,
) async {
  final display = _stickerSide / area.longestSide;
  final bounds = area.inflate(_margin / display);
  final size = bounds.size * display;
  const pixelRatio = 3.0;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(pixelRatio * display)
    ..translate(-bounds.left, -bounds.top);
  paint(canvas, display);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (size.width * pixelRatio).ceil(),
    (size.height * pixelRatio).ceil(),
  );
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return (png: data!.buffer.asUint8List(), size: size);
}

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// 붙였을 때의 긴 변 크기(카드 좌표).
const _stickerSide = 170.0;
const _border = 4.0;
const _margin = 16.0;

/// [view] 크기로 꽉 차게 보이는 [photo]에서 [shape] 모양만 오려
/// 흰 테두리와 옅은 그림자를 두른 PNG로 만든다.
Future<({Uint8List png, Size size})> renderCutout(
  ui.Image photo,
  Size view,
  Path shape,
) async {
  final area = shape.getBounds().intersect(Offset.zero & view);
  final display = _stickerSide / math.max(area.width, area.height);
  final bounds = area.inflate(_margin / display);
  final size = bounds.size * display;
  const pixelRatio = 3.0;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(pixelRatio * display)
    ..translate(-bounds.left, -bounds.top);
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
        ..color = const Color(0x2E000000)
        ..maskFilter = shadow,
    )
    ..restore()
    ..drawPath(shape, outline..color = const Color(0xFFFFFFFF))
    ..drawPath(shape, Paint()..color = const Color(0xFFFFFFFF))
    ..clipPath(shape);
  paintImage(
    canvas: canvas,
    rect: Offset.zero & view,
    image: photo,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.high,
  );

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

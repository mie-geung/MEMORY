import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// 종이 한 장이 살짝 휘며 넘어가는 모습.
///
/// [turn]은 넘어간 정도. 0은 앞면, 1은 뒷면, 2는 다시 앞면이다.
/// 종이를 세로 띠로 잘게 나누고, 띠마다 각도를 조금씩 다르게 주어 휘어 보이게 한다.
class PaperFlipPainter extends CustomPainter {
  const PaperFlipPainter({
    required this.front,
    required this.back,
    required this.turn,
  });

  final ui.Image front;
  final ui.Image back;
  final double turn;

  static const _strips = 36;
  static const _bend = 0.55;

  @override
  void paint(Canvas canvas, Size size) {
    final theta = turn * math.pi;
    final bend = _bend * math.sin(theta);
    final w = size.width, h = size.height;
    final distance = w * 2.8;

    // 가운데에서 양쪽으로 띠를 이어 붙여 각 경계의 위치를 구한다.
    final xs = List.filled(_strips + 1, 0.0);
    final zs = List.filled(_strips + 1, 0.0);
    double angleAt(double u) => theta + bend * u * 2;
    const half = _strips ~/ 2;
    final step = w / _strips;
    for (var i = half; i < _strips; i++) {
      final a = angleAt((i + 0.5) / _strips - 0.5);
      xs[i + 1] = xs[i] + math.cos(a) * step;
      zs[i + 1] = zs[i] - math.sin(a) * step;
    }
    for (var i = half; i > 0; i--) {
      final a = angleAt((i - 0.5) / _strips - 0.5);
      xs[i - 1] = xs[i] - math.cos(a) * step;
      zs[i - 1] = zs[i] + math.sin(a) * step;
    }

    final order = List.generate(_strips, (i) => i)
      ..sort((a, b) => (zs[b] + zs[b + 1]).compareTo(zs[a] + zs[a + 1]));

    for (final isFront in [true, false]) {
      final image = isFront ? front : back;
      final positions = <double>[];
      final texture = <double>[];
      final colors = <int>[];
      for (final i in order) {
        final facing = math.cos(angleAt((i + 0.5) / _strips - 0.5));
        if ((facing >= 0) != isFront) continue;
        final light = (255 * (0.74 + 0.26 * facing.abs())).round();
        final color = 0xFF000000 | light << 16 | light << 8 | light;
        // 경계 두 개의 위·아래 점으로 삼각형 두 개를 만든다.
        for (final (edge, bottom) in const [
          (0, 0),
          (1, 0),
          (0, 1),
          (1, 0),
          (1, 1),
          (0, 1),
        ]) {
          final e = i + edge;
          final s = distance / (distance + zs[e]);
          positions
            ..add(w / 2 + xs[e] * s)
            ..add(h / 2 + (bottom - 0.5) * h * s);
          final u = e / _strips;
          texture
            ..add((isFront ? u : 1 - u) * image.width)
            ..add(bottom * image.height.toDouble());
          colors.add(color);
        }
      }
      if (positions.isEmpty) continue;
      final vertices = ui.Vertices.raw(
        ui.VertexMode.triangles,
        Float32List.fromList(positions),
        textureCoordinates: Float32List.fromList(texture),
        colors: Int32List.fromList(colors),
      );
      canvas.drawVertices(
        vertices,
        BlendMode.modulate,
        Paint()
          ..shader = ui.ImageShader(
            image,
            TileMode.clamp,
            TileMode.clamp,
            Matrix4.identity().storage,
            filterQuality: FilterQuality.medium,
          ),
      );
      vertices.dispose();
    }
  }

  @override
  bool shouldRepaint(PaperFlipPainter old) =>
      old.turn != turn || old.front != front || old.back != back;
}

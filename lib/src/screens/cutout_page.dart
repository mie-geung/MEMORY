import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../data/file_store.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/cutout.dart';
import '../render/side_painter.dart' show drawDashed;
import '../state/library.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/photo_source.dart';

enum _Shape { free, circle, square }

/// 내 사진에서 오려 붙이기. 손가락으로 따라 그린 모양대로 오린다.
/// 오린 사진은 스티커 칸에 저장하고 돌려준다.
class CutoutPage extends StatefulWidget {
  const CutoutPage({super.key, required this.photoPath});

  final String photoPath;

  @override
  State<CutoutPage> createState() => _CutoutPageState();
}

class _CutoutPageState extends State<CutoutPage> {
  ui.Image? _photo;
  Size _view = Size.zero;
  _Shape _shape = _Shape.free;
  List<Offset> _trace = [];
  Offset _center = Offset.zero;
  double _radius = 0;
  double _startRadius = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final Uint8List bytes;
      try {
        bytes = await File(widget.photoPath).readAsBytes();
      } finally {
        await discardPicked(widget.photoPath);
      }
      final image = await decodeImage(bytes, longSide: FileStore.photoLongSide);
      if (!mounted) return image.dispose();
      setState(() => _photo = image);
    } on Exception {
      if (!mounted) return;
      showMessage(context, AppLocalizations.of(context).photoFailed);
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _photo?.dispose();
    super.dispose();
  }

  Path? get _path {
    switch (_shape) {
      case _Shape.free:
        final bounds = Path()..addPolygon(_trace, true);
        final size = bounds.getBounds().size;
        // 너무 작게 그린 것은 잘못 누른 것으로 본다.
        return _trace.length < 3 || math.min(size.width, size.height) < 24
            ? null
            : bounds;
      case _Shape.circle:
        return Path()
          ..addOval(Rect.fromCircle(center: _center, radius: _radius));
      case _Shape.square:
        return Path()..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCircle(center: _center, radius: _radius),
            const Radius.circular(12),
          ),
        );
    }
  }

  void _choose(_Shape shape) => setState(() {
    _shape = shape;
    _trace = [];
    _center = _view.center(Offset.zero);
    _radius = _view.shortestSide * 0.32;
  });

  Offset _inside(Offset p) =>
      Offset(p.dx.clamp(0, _view.width), p.dy.clamp(0, _view.height));

  void _start(ScaleStartDetails d) => setState(() {
    _startRadius = _radius;
    if (_shape == _Shape.free) _trace = [_inside(d.localFocalPoint)];
  });

  void _update(ScaleUpdateDetails d) => setState(() {
    if (_shape == _Shape.free) {
      _trace = [..._trace, _inside(d.localFocalPoint)];
      return;
    }
    _radius = (_startRadius * d.scale).clamp(32, _view.shortestSide / 2);
    final c = _center + d.focalPointDelta;
    _center = Offset(
      c.dx.clamp(_radius, _view.width - _radius),
      c.dy.clamp(_radius, _view.height - _radius),
    );
  });

  Future<void> _paste() async {
    final path = _path, photo = _photo;
    if (path == null || photo == null || _saving) return;
    setState(() => _saving = true);
    final library = LibraryScope.read(context);
    try {
      final result = await renderCutout(photo, _view, path);
      final cutout = await library.addCutout(result.png, result.size);
      if (mounted) Navigator.pop<Cutout>(context, cutout);
    } on Exception {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, AppLocalizations.of(context).saveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: BarButton(
                    label: l.cancel,
                    color: MemoryColors.secondary,
                    onTap: () => Navigator.pop(context),
                  ),
                ),
                Text(
                  l.cutTitle,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  child: AspectRatio(
                    aspectRatio: 353 / 470,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(26),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          _view = box.biggest;
                          return GestureDetector(
                            onScaleStart: _start,
                            onScaleUpdate: _update,
                            child: CustomPaint(
                              size: _view,
                              painter: _CutPainter(
                                photo: _photo,
                                path: _shape == _Shape.free ? null : _path,
                                trace: _trace,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (shape, label) in [
                  (_Shape.free, l.cutFree),
                  (_Shape.circle, l.cutCircle),
                  (_Shape.square, l.cutSquare),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: PillButton(
                      light: shape != _shape,
                      label: label,
                      onTap: () => _choose(shape),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              l.cutHint,
              style: const TextStyle(
                fontSize: 13,
                color: MemoryColors.secondary,
              ),
            ),
            const SizedBox(height: 28),
            PillButton(
              label: l.cutPaste,
              onTap: _path == null || _photo == null || _saving ? null : _paste,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _CutPainter extends CustomPainter {
  const _CutPainter({
    required this.photo,
    required this.path,
    required this.trace,
  });

  final ui.Image? photo;
  final Path? path;
  final List<Offset> trace;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = MemoryColors.line);
    final image = photo;
    if (image == null) return;
    paintImage(canvas: canvas, rect: rect, image: image, fit: BoxFit.cover);
    final line = path ?? (Path()..addPolygon(trace, false));
    final paint = Paint()
      ..color = MemoryColors.card
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    drawDashed(canvas, line, paint);
  }

  @override
  bool shouldRepaint(_CutPainter old) => true;
}

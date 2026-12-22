import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../data/file_store.dart';
import '../data/object_cutter.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/cutout.dart';
import '../render/side_painter.dart' show drawDashed;
import '../state/library.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/photo_source.dart';

enum _Shape { free, circle, square, object }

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

  /// '물건만'을 쓸 수 있는 휴대폰인지.
  bool _canCutObject = false;
  bool _finding = false;

  /// 찾은 물건. 배경은 투명하고 크기는 화면에 보이는 사진과 같다.
  ({ui.Image image, Rect area})? _object;

  @override
  void initState() {
    super.initState();
    _load();
    canCutObject().then((can) {
      if (mounted && can) setState(() => _canCutObject = true);
    });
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
    _object?.image.dispose();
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
      case _Shape.object:
        return null;
    }
  }

  bool get _ready =>
      _photo != null &&
      (_shape == _Shape.object ? _object != null : _path != null);

  void _choose(_Shape shape) => setState(() {
    _shape = shape;
    _trace = [];
    _center = _view.center(Offset.zero);
    _radius = _view.shortestSide * 0.32;
  });

  Future<void> _findObject() async {
    final photo = _photo;
    if (photo == null || _finding) return;
    if (_object != null) return _choose(_Shape.object);
    setState(() => _finding = true);
    final view = _view;
    final l = AppLocalizations.of(context);
    ({ui.Image image, Rect area})? found;
    try {
      final visible = await visiblePart(photo, view);
      final image = await cutObject(visible);
      visible.dispose();
      final area = image == null ? null : await opaqueArea(image, view);
      if (area == null) {
        image?.dispose();
      } else {
        found = (image: image!, area: area);
      }
    } on PlatformException {
      // 이 휴대폰에서 처리하지 못했다. 못 찾은 것과 같이 안내한다.
    }
    if (!mounted) return found?.image.dispose();
    setState(() {
      _finding = false;
      _object = found;
    });
    found == null
        ? showMessage(context, l.cutObjectNone)
        : _choose(_Shape.object);
  }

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
    final path = _path, photo = _photo, object = _object;
    final byObject = _shape == _Shape.object && object != null;
    if (photo == null || (path == null && !byObject) || _saving) return;
    setState(() => _saving = true);
    final library = LibraryScope.read(context);
    try {
      final result = byObject
          ? await renderObject(object.image, _view, object.area)
          : await renderCutout(photo, _view, path!);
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
                            onScaleStart: _shape == _Shape.object
                                ? null
                                : _start,
                            onScaleUpdate: _shape == _Shape.object
                                ? null
                                : _update,
                            child: CustomPaint(
                              size: _view,
                              painter: _CutPainter(
                                photo: _photo,
                                path: _shape == _Shape.free ? null : _path,
                                trace: _trace,
                                object: _shape == _Shape.object
                                    ? _object?.image
                                    : null,
                              ),
                              child: _finding
                                  ? const Center(
                                      child: CupertinoActivityIndicator(
                                        color: MemoryColors.card,
                                        radius: 14,
                                      ),
                                    )
                                  : null,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              runSpacing: 8,
              children: [
                for (final (shape, label) in [
                  (_Shape.free, l.cutFree),
                  (_Shape.circle, l.cutCircle),
                  (_Shape.square, l.cutSquare),
                  if (_canCutObject) (_Shape.object, l.cutObject),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: PillButton(
                      light: shape != _shape,
                      label: label,
                      onTap: _finding
                          ? null
                          : shape == _Shape.object
                          ? _findObject
                          : () => _choose(shape),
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
              onTap: !_ready || _saving || _finding ? null : _paste,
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
    this.object,
  });

  final ui.Image? photo;
  final Path? path;
  final List<Offset> trace;

  /// 찾은 물건. 나머지는 흐리게 덮는다.
  final ui.Image? object;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = MemoryColors.line);
    final image = photo;
    if (image == null) return;
    paintImage(canvas: canvas, rect: rect, image: image, fit: BoxFit.cover);
    final cut = object;
    if (cut != null) {
      canvas.drawRect(rect, Paint()..color = const Color(0xBFF2F1EE));
      paintImage(canvas: canvas, rect: rect, image: cut, fit: BoxFit.fill);
      return;
    }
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

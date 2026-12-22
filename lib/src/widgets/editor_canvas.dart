import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';
import '../state/editor_controller.dart';
import '../theme/memory_colors.dart';

/// 끌던 것을 놓으면 지워지는 자리(카드 좌표). 도구 알약이 있던 곳이다.
final trashZone = Rect.fromCenter(
  center: const Offset(196.5, 774),
  width: 130,
  height: 84,
);

/// 손가락 옆에 둥글게 펼쳐지는 색.
class _Ring {
  _Ring(this.origin, this.width)
    : finger = origin,
      center = Offset(
        origin.dx.clamp(90, canvasSize.width - 90),
        origin.dy.clamp(150, canvasSize.height - 100),
      );

  static const radius = 68.0;

  /// 가운데에서 이만큼 안쪽이면 아무 색도 고르지 않는다.
  static const inner = 34.0;

  /// 고리 밖으로 이만큼 나가면 색은 그대로 두고 굵기를 바꾼다.
  static const widthAt = 104.0;

  final Offset origin;

  /// 화면 끝에서는 고리가 잘리지 않게 안쪽으로 옮겨 그린다.
  final Offset center;
  Offset finger;
  int? hovered;
  double width;

  /// 고리가 안쪽으로 옮겨지면 손가락이 고리 밖이나 색 위에서 시작할 수 있다.
  /// 조금 움직인 뒤에, 고리 안에 한 번 들어온 뒤에 고르기 시작한다.
  bool _started = false;
  bool _entered = false;

  /// 정해진 색 8개 다음의 마지막 칸. 아무 색이나 고르는 판을 연다.
  static final anyColor = MemoryColors.pens.length;

  Offset spot(int i) {
    final angle = (-113 + 360 / (anyColor + 1) * i) * math.pi / 180;
    return Offset(math.cos(angle), math.sin(angle)) * radius;
  }

  void move(Offset to) {
    final before = finger;
    finger = to;
    if (!_started && (to - origin).distance < 12) return;
    _started = true;
    // 보이는 자리에서 고르도록 그려진 고리의 가운데를 기준으로 잰다.
    final d = to - center;
    if (d.distance >= widthAt) {
      hovered = null;
      if (_entered) {
        width = (width + (before.dy - to.dy) * 0.15).clamp(1.5, 28.0);
      }
      return;
    }
    _entered = true;
    if (d.distance < inner) {
      hovered = null;
      return;
    }
    final unit = d / d.distance * radius;
    var best = 0;
    for (var i = 1; i <= anyColor; i++) {
      if ((spot(i) - unit).distance < (spot(best) - unit).distance) best = i;
    }
    hovered = best;
  }
}

/// 카드 위에 직접 쓰고, 옮기고, 돌리는 곳.
///
/// 펜: 한 손가락으로 그리고, 멈춘 채 길게 누르면 색 고리가 나온다.
/// 글자·붙인 사진: 한 손가락으로 옮기고, 두 손가락(또는 모서리 점)으로 돌리고 키운다.
class EditorCanvas extends StatefulWidget {
  const EditorCanvas({
    super.key,
    required this.controller,
    required this.assets,
    required this.assetsVersion,
    required this.scale,
    required this.busy,
    required this.onWriteAt,
    required this.onEditText,
    required this.onAnyColor,
  });

  final EditorController controller;
  final CardAssets assets;
  final int assetsVersion;

  /// 카드 좌표 1이 화면에서 몇인지.
  final double scale;

  /// 그리거나 옮기는 중이면 true. 화면의 버튼을 잠깐 치운다.
  final ValueNotifier<bool> busy;
  final ValueChanged<Offset> onWriteAt;
  final ValueChanged<TextItem> onEditText;
  final VoidCallback onAnyColor;

  @override
  State<EditorCanvas> createState() => _EditorCanvasState();
}

class _EditorCanvasState extends State<EditorCanvas> {
  static const _slop = 4.0;

  final _pointers = <int, Offset>{};
  final _live = ValueNotifier<StrokeItem?>(null);
  final _ring = ValueNotifier<_Ring?>(null);
  final _ringTick = ValueNotifier(0);
  final _clock = Stopwatch();
  Timer? _hold;
  Offset _holdAt = Offset.zero;

  /// 옮기기 시작할 때의 모습과 손가락 자리.
  PlacedItem? _target;
  Offset _from = Offset.zero;
  Offset? _handleFrom;
  double _pinchDistance = 1;
  double _pinchAngle = 0;

  bool _moved = false;
  bool _wasSelected = false;

  /// 두 손가락을 쓴 뒤에는 모두 뗄 때까지 한 손가락 동작을 하지 않는다.
  bool _pinched = false;

  EditorController get _c => widget.controller;

  @override
  void dispose() {
    _hold?.cancel();
    _live.dispose();
    _ring.dispose();
    _ringTick.dispose();
    super.dispose();
  }

  Offset _at(PointerEvent e) => e.localPosition / widget.scale;

  void _down(PointerDownEvent e) {
    if (_pointers.length >= 2) return;
    final p = _at(e);
    _pointers[e.pointer] = p;
    if (_pointers.length == 2) return _startPinch();
    if (_pinched) return;
    _moved = false;
    if (_c.tool == Tool.pen) return _startStroke(p);

    final selected = _c.selected;
    _handleFrom = selected != null && _onHandle(selected, p) ? p : null;
    final hit = _handleFrom != null ? selected : hitTest(_c.items, p);
    _wasSelected = hit != null && hit.id == selected?.id;
    _target = hit;
    _from = p;
    if (hit != null) _c.select(hit.id);
  }

  bool _onHandle(PlacedItem item, Offset p) {
    final f = frameOf(item);
    return [
      f.topLeft,
      f.topRight,
      f.bottomLeft,
      f.bottomRight,
    ].any((corner) => (toCanvas(item, corner) - p).distance < 22);
  }

  void _startStroke(Offset p) {
    widget.busy.value = true;
    _clock
      ..reset()
      ..start();
    _live.value = StrokeItem(
      _c.newId(),
      points: [StrokePoint(p, 0)],
      color: _c.color,
      width: _c.penWidth,
    );
    _startHold(p);
  }

  /// 처음 누른 자리에 가만히 있으면 색 고리를 띄운다.
  void _startHold(Offset p) {
    _hold?.cancel();
    _holdAt = p;
    _hold = Timer(const Duration(milliseconds: 480), () {
      _finishStroke(keepDot: false);
      HapticFeedback.mediumImpact();
      widget.busy.value = true;
      _ring.value = _Ring(_holdAt, _c.penWidth);
    });
  }

  void _finishStroke({bool keepDot = true}) {
    _hold?.cancel();
    final stroke = _live.value;
    _live.value = null;
    if (stroke == null) return;
    final still = stroke.points.every(
      (p) => (p.offset - stroke.points.first.offset).distance < _slop,
    );
    if (!still || keepDot) _c.add(stroke);
  }

  void _startPinch() {
    _pinched = true;
    _hold?.cancel();
    if (_ring.value != null) return;
    // 두 번째 손가락이 늦게 닿기 전에 그어진 짧은 선은 버린다.
    final stroke = _live.value;
    if (stroke != null) {
      if (_clock.elapsedMilliseconds < 250) {
        _live.value = null;
      } else {
        _finishStroke();
      }
    }
    final [a, b] = _pointers.values.toList();
    if (_c.isTransforming) _c.endTransform();
    final target =
        hitTest(_c.items, (a + b) / 2) ??
        hitTest(_c.items, a) ??
        hitTest(_c.items, b) ??
        _c.selected;
    _target = target;
    if (target == null) {
      widget.busy.value = false;
      return;
    }
    _from = (a + b) / 2;
    _pinchDistance = math.max((b - a).distance, 1);
    _pinchAngle = (b - a).direction;
    _c.beginTransform(target.id);
    widget.busy.value = true;
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    final p = _at(e);
    _pointers[e.pointer] = p;

    final ring = _ring.value;
    if (ring != null) {
      final before = ring.hovered;
      ring.move(p);
      if (ring.hovered != before && ring.hovered != null) {
        HapticFeedback.selectionClick();
      }
      _ringTick.value++;
      return;
    }

    if (_pinched) {
      final target = _target;
      if (_pointers.length < 2 || target == null) return;
      final [a, b] = _pointers.values.toList();
      _place(
        target,
        center: target.center + (a + b) / 2 - _from,
        zoom: (b - a).distance / _pinchDistance,
        turn: (b - a).direction - _pinchAngle,
      );
      return;
    }

    final stroke = _live.value;
    if (stroke != null) {
      if ((p - stroke.points.last.offset).distance < 1) return;
      // 점 목록은 이어 쓰고 겉만 새로 만들어 다시 그리게 한다.
      _live.value = StrokeItem(
        stroke.id,
        points: stroke.points..add(StrokePoint(p, _clock.elapsedMilliseconds)),
        color: stroke.color,
        width: stroke.width,
      );
      // 선이 시작됐으면 도중에 멈칫해도 고리를 띄우지 않는다.
      if ((p - _holdAt).distance > _slop) _hold?.cancel();
      return;
    }

    if (!_moved && (p - _from).distance < _slop) return;
    final target = _target;
    if (!_moved) {
      _moved = true;
      if (target != null) {
        _c.beginTransform(target.id, moving: _handleFrom == null);
        widget.busy.value = true;
      }
    }
    if (target == null) return;
    final handle = _handleFrom;
    if (handle == null) {
      _place(target, center: target.center + p - _from);
    } else {
      final before = handle - target.center, now = p - target.center;
      _place(
        target,
        zoom: now.distance / math.max(before.distance, 1),
        turn: now.direction - before.direction,
      );
    }
  }

  void _place(
    PlacedItem from, {
    Offset? center,
    double zoom = 1,
    double turn = 0,
  }) {
    final c = center ?? from.center;
    _c.transform(
      from.place(
        // 화면 밖으로 완전히 사라지지 않게 가운데는 카드 안에 둔다.
        center: Offset(
          c.dx.clamp(0, canvasSize.width),
          c.dy.clamp(0, canvasSize.height),
        ),
        scale: (from.scale * zoom).clamp(0.3, 6.0),
        rotation: from.rotation + turn,
      ),
    );
  }

  void _up(PointerEvent e) {
    final p = _pointers.remove(e.pointer);
    if (p == null) return;
    final cancelled = e is PointerCancelEvent;

    final ring = _ring.value;
    if (ring != null) {
      _ring.value = null;
      if (!cancelled) {
        final picked = ring.hovered;
        if (ring.width != _c.penWidth) _c.setPenWidth(ring.width);
        if (picked == _Ring.anyColor) {
          widget.onAnyColor();
        } else if (picked != null) {
          _c.setColor(MemoryColors.pens[picked]);
        }
      }
    } else if (_live.value != null) {
      _finishStroke();
    } else if (_c.isTransforming) {
      final target = _target;
      if (!cancelled &&
          target != null &&
          _c.isMoving &&
          trashZone.contains(p)) {
        HapticFeedback.mediumImpact();
        _c.removeTransformed(target.id);
      } else {
        _c.endTransform();
      }
    } else if (!_moved && !_pinched && !cancelled && _c.tool != Tool.pen) {
      _tap(p);
    }
    // 펜으로 그리는 중에는 집었던 글자를 놓는다. 다음에 고르는 색은 펜의 색이다.
    if (_c.tool == Tool.pen && !_c.isTransforming) _c.select(null);
    widget.busy.value = false;
    if (_pointers.isEmpty) {
      _pinched = false;
      _target = null;
    }
  }

  void _tap(Offset p) {
    final target = _target;
    if (target != null) {
      if (_wasSelected && target is TextItem) widget.onEditText(target);
    } else if (_c.selected != null) {
      _c.select(null);
    } else if (_c.tool == Tool.text) {
      widget.onWriteAt(p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onPhoto = _c.side == CardSide.front;
    final selected = _c.selected;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: SidePainter(
                _c.card,
                _c.side,
                widget.assets,
                focusId: _c.isTransforming ? selected?.id : null,
                assetsVersion: widget.assetsVersion,
              ),
            ),
          ),
          CustomPaint(
            painter: _LivePainter(
              live: _live,
              ring: _ring,
              tick: _ringTick,
              selected: selected,
              lineColor: onPhoto ? MemoryColors.card : MemoryColors.ink,
              penColor: _c.color,
              widthHint: AppLocalizations.of(context).hintWidth,
            ),
          ),
        ],
      ),
    );
  }
}

/// 지금 그리는 선, 고른 것의 점선 상자, 색 고리. 자주 바뀌는 것만 따로 그린다.
class _LivePainter extends CustomPainter {
  _LivePainter({
    required this.live,
    required this.ring,
    required ValueNotifier<int> tick,
    required this.selected,
    required this.lineColor,
    required this.penColor,
    required this.widthHint,
  }) : super(repaint: Listenable.merge([live, ring, tick]));

  final ValueNotifier<StrokeItem?> live;
  final ValueNotifier<_Ring?> ring;
  final PlacedItem? selected;
  final Color lineColor;
  final Color penColor;
  final String widthHint;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(size.width / canvasSize.width);
    final stroke = live.value;
    if (stroke != null) paintStroke(canvas, stroke);
    final item = selected;
    if (item != null) _paintFrame(canvas, item);
    final r = ring.value;
    if (r != null) _paintRing(canvas, r);
  }

  void _paintFrame(Canvas canvas, PlacedItem item) {
    final f = frameOf(item);
    final corners = [
      for (final c in [f.topLeft, f.topRight, f.bottomRight, f.bottomLeft])
        toCanvas(item, c),
    ];
    final line = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    drawDashed(
      canvas,
      Path()..addPolygon(corners, true),
      line,
      dash: 5,
      gap: 4,
    );
    final fill = Paint()
      ..color = lineColor == MemoryColors.card
          ? MemoryColors.ink
          : MemoryColors.paper;
    for (final c in corners) {
      canvas
        ..drawCircle(c, 4.5, fill)
        ..drawCircle(c, 4.5, line);
    }
  }

  void _paintRing(Canvas canvas, _Ring r) {
    _paintWidthHint(canvas, r);
    final picked = r.hovered;
    final color = picked == null || picked == _Ring.anyColor
        ? penColor
        : MemoryColors.pens[picked];
    // 가운데에 지금 색과 굵기를 보여 준다.
    canvas
      ..drawCircle(r.center, 22, Paint()..color = const Color(0xF2FFFFFF))
      ..drawCircle(
        r.center,
        22,
        Paint()
          ..color = MemoryColors.line
          ..style = PaintingStyle.stroke,
      )
      ..drawCircle(r.center, r.width / 2 + 1, Paint()..color = color);
    for (var i = 0; i <= _Ring.anyColor; i++) {
      final c = r.center + r.spot(i);
      final size = i == picked ? 18.0 : 14.0;
      canvas
        ..drawCircle(
          c + const Offset(0, 2),
          size + 1,
          Paint()
            ..color = const Color(0x26000000)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        )
        ..drawCircle(c, size, Paint()..color = MemoryColors.card);
      if (i == _Ring.anyColor) {
        canvas.drawCircle(
          c,
          size - 2,
          Paint()
            ..shader = SweepGradient(
              colors: [
                for (var h = 0; h <= 360; h += 60)
                  HSVColor.fromAHSV(1, h % 360.0, 0.85, 1).toColor(),
              ],
            ).createShader(Rect.fromCircle(center: c, radius: size)),
        );
        continue;
      }
      canvas.drawCircle(c, size - 2, Paint()..color = MemoryColors.pens[i]);
      if (MemoryColors.pens[i] == MemoryColors.card) {
        canvas.drawCircle(
          c,
          size - 2,
          Paint()
            ..color = MemoryColors.line
            ..style = PaintingStyle.stroke,
        );
      }
    }
  }

  /// 고리 아래(자리가 없으면 위)에 굵기 바꾸는 법을 적는다.
  void _paintWidthHint(Canvas canvas, _Ring r) {
    final onPhoto = lineColor == MemoryColors.card;
    final text = TextPainter(
      text: TextSpan(
        text: widthHint,
        style: TextStyle(
          fontSize: 13,
          color: onPhoto ? MemoryColors.card : MemoryColors.secondary,
          shadows: onPhoto
              ? const [Shadow(color: Color(0x99000000), blurRadius: 6)]
              : null,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: canvasSize.width - 48);
    final below = r.center.dy + 100;
    text.paint(
      canvas,
      Offset(
        (r.center.dx - text.width / 2).clamp(
          24,
          canvasSize.width - 24 - text.width,
        ),
        below + text.height < canvasSize.height - 40
            ? below
            : r.center.dy - 100 - text.height,
      ),
    );
    text.dispose();
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.selected != selected ||
      old.lineColor != lineColor ||
      old.penColor != penColor;
}

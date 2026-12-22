import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/memory_colors.dart';

/// 앱을 켠 동안 직접 만든 색. 최근 것이 앞.
final _recent = <Color>[];

/// 화면 읽기가 읽는 색 이름.
String colorName(AppLocalizations l, Color color) =>
    switch (MemoryColors.pens.indexOf(color)) {
      0 => l.colorBlack,
      1 => l.colorWhite,
      2 => l.colorGray,
      3 => l.colorRed,
      4 => l.colorOrange,
      5 => l.colorGreen,
      6 => l.colorBlue,
      7 => l.colorPurple,
      _ => l.colorCustom,
    };

/// 자주 쓰는 8색, 채도·밝기 판, 색상 띠, 최근 쓴 색.
Future<void> showColorPanel(
  BuildContext context, {
  required Color color,
  required ValueChanged<Color> onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: MemoryColors.card,
  barrierColor: Colors.transparent,
  elevation: 12,
  builder: (_) => _ColorPanel(initial: color, onChanged: onChanged),
);

class _ColorPanel extends StatefulWidget {
  const _ColorPanel({required this.initial, required this.onChanged});

  final Color initial;
  final ValueChanged<Color> onChanged;

  @override
  State<_ColorPanel> createState() => _ColorPanelState();
}

class _ColorPanelState extends State<_ColorPanel> {
  late var _hsv = HSVColor.fromColor(widget.initial);

  void _pick(Color color) {
    final next = HSVColor.fromColor(color);
    // 무채색은 색상 값이 없으므로 띠의 자리를 그대로 둔다.
    setState(() => _hsv = next.saturation == 0 ? next.withHue(_hsv.hue) : next);
    widget.onChanged(color);
  }

  void _finishCustom() {
    final color = _hsv.toColor();
    if (!MemoryColors.pens.contains(color)) {
      _recent
        ..remove(color)
        ..insert(0, color);
      if (_recent.length > 8) _recent.removeLast();
    }
    setState(() {});
    widget.onChanged(color);
  }

  Widget _swatches(List<Color> colors) => Row(
    children: [
      for (var i = 0; i < 8; i++)
        Expanded(
          child: i >= colors.length
              ? const SizedBox()
              : Semantics(
                  button: true,
                  label: colorName(AppLocalizations.of(context), colors[i]),
                  selected: _hsv.toColor() == colors[i],
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _pick(colors[i]),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: _Dot(
                          colors[i],
                          selected: _hsv.toColor() == colors[i],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _swatches(MemoryColors.pens),
          if (_recent.isNotEmpty) _swatches(_recent),
          const SizedBox(height: 12),
          _DragArea(
            height: 150,
            onDrag: (p) => setState(
              () => _hsv = _hsv.withSaturation(p.dx).withValue(1 - p.dy),
            ),
            onEnd: _finishCustom,
            painter: _BoardPainter(_hsv),
          ),
          const SizedBox(height: 14),
          _DragArea(
            height: 28,
            onDrag: (p) =>
                setState(() => _hsv = _hsv.withHue((p.dx * 360).clamp(0, 359))),
            onEnd: _finishCustom,
            painter: _HuePainter(_hsv.hue),
          ),
        ],
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, {required this.selected});

  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(
        color: selected ? MemoryColors.ink : MemoryColors.line,
        width: selected ? 2 : 1,
      ),
    ),
  );
}

/// 손가락 자리를 0~1 비율로 알려 준다.
class _DragArea extends StatelessWidget {
  const _DragArea({
    required this.height,
    required this.onDrag,
    required this.onEnd,
    required this.painter,
  });

  final double height;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onEnd;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      void move(Offset p) => onDrag(
        Offset(
          (p.dx / box.maxWidth).clamp(0.0, 1.0),
          (p.dy / height).clamp(0.0, 1.0),
        ),
      );
      return GestureDetector(
        onPanDown: (d) => move(d.localPosition),
        onPanUpdate: (d) => move(d.localPosition),
        onPanEnd: (_) => onEnd(),
        onTapUp: (_) => onEnd(),
        child: CustomPaint(size: Size(box.maxWidth, height), painter: painter),
      );
    },
  );
}

void _paintKnob(Canvas canvas, Offset center, Color color) => canvas
  ..drawCircle(center, 12, Paint()..color = MemoryColors.card)
  ..drawCircle(center, 9, Paint()..color = color);

class _BoardPainter extends CustomPainter {
  const _BoardPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(16));
    final hue = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas
      ..drawRRect(
        shape,
        Paint()
          ..shader = LinearGradient(colors: [const Color(0xFFFFFFFF), hue])
              .createShader(rect),
      )
      ..drawRRect(
        shape,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), Color(0xFF000000)],
          ).createShader(rect),
      );
    _paintKnob(
      canvas,
      Offset(hsv.saturation * size.width, (1 - hsv.value) * size.height),
      hsv.toColor(),
    );
  }

  @override
  bool shouldRepaint(_BoardPainter old) => old.hsv != hsv;
}

class _HuePainter extends CustomPainter {
  const _HuePainter(this.hue);

  final double hue;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(size.height / 2)),
      Paint()
        ..shader = LinearGradient(
          colors: [
            for (var h = 0; h <= 360; h += 60)
              HSVColor.fromAHSV(1, h % 360.0, 1, 1).toColor(),
          ],
        ).createShader(rect),
    );
    _paintKnob(
      canvas,
      Offset(hue / 360 * size.width, size.height / 2),
      HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
    );
  }

  @override
  bool shouldRepaint(_HuePainter old) => old.hue != hue;
}

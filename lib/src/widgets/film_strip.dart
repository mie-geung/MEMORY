import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 옆으로 넘기는 사진 줄. 가운데는 크고 반듯하고, 양옆은 작아지며 살짝 돌아간다.
/// 손을 떼면 가장 가까운 사진에 멈춘다.
class FilmStrip extends StatefulWidget {
  const FilmStrip({
    super.key,
    required this.count,
    required this.itemBuilder,
    required this.labelOf,
  });

  final int count;
  final IndexedWidgetBuilder itemBuilder;

  /// 가운데 사진 아래에 적는 글(날짜).
  final String Function(int index) labelOf;

  static const itemSize = Size(112, 112);

  @override
  State<FilmStrip> createState() => _FilmStripState();
}

class _FilmStripState extends State<FilmStrip> {
  PageController? _pages;
  double _fraction = 0;

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  /// 화면 너비가 달라져도 사진 크기가 같게 한다.
  PageController _controllerFor(double width) {
    final fraction = math.min(1.0, (FilmStrip.itemSize.width - 6) / width);
    final old = _pages;
    if (old != null && fraction == _fraction) return old;
    final page = old != null && old.hasClients ? old.page!.round() : 0;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _fraction = fraction;
    return _pages = PageController(
      initialPage: page,
      viewportFraction: fraction,
    );
  }

  double _page(PageController pages) =>
      pages.hasClients && pages.position.haveDimensions
      ? pages.page!
      : pages.initialPage.toDouble();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final pages = _controllerFor(box.maxWidth);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: FilmStrip.itemSize.height,
            child: PageView.builder(
              controller: pages,
              clipBehavior: Clip.none,
              pageSnapping: false,
              physics: const _FilmPhysics(),
              itemCount: widget.count,
              itemBuilder: (context, i) => AnimatedBuilder(
                animation: pages,
                builder: (context, child) =>
                    _bend((i - _page(pages)).clamp(-1.5, 1.5), child!),
                child: Center(
                  child: OverflowBox(
                    maxWidth: FilmStrip.itemSize.width,
                    child: SizedBox.fromSize(
                      size: FilmStrip.itemSize,
                      child: widget.itemBuilder(context, i),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          AnimatedBuilder(
            animation: pages,
            builder: (context, _) => Text(
              widget.labelOf(_page(pages).round().clamp(0, widget.count - 1)),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    },
  );

  /// [offset]은 가운데에서 몇 장 떨어졌는지.
  Widget _bend(double offset, Widget child) {
    final scale = 1 - 0.18 * math.min(1, offset.abs());
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0014)
        ..rotateY(-0.42 * offset)
        ..scaleByDouble(scale, scale, 1, 1),
      child: child,
    );
  }
}

/// 세게 넘기면 여러 장을 지나가고, 어디서든 사진 한 장이 가운데 오게 멈춘다.
class _FilmPhysics extends ScrollPhysics {
  const _FilmPhysics({super.parent});

  @override
  _FilmPhysics applyTo(ScrollPhysics? ancestor) =>
      _FilmPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange || position is! PageMetrics) {
      return super.createBallisticSimulation(position, velocity);
    }
    final width = position.viewportDimension * position.viewportFraction;
    final natural = super.createBallisticSimulation(position, velocity);
    var end = natural?.x(double.infinity) ?? position.pixels;
    if (!end.isFinite) end = position.pixels;
    final target = ((end / width).round() * width).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final tolerance = toleranceFor(position);
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

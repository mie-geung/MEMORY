import 'dart:io';

import 'package:flutter/material.dart';

import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';
import '../state/library.dart';
import '../theme/memory_colors.dart';
import 'veil.dart';

/// 목록에 놓이는 카드 앞면. 가운데를 기준으로 꽉 채워 자른다.
///
/// 만들어 둔 미리보기가 있으면 그 그림을, 없으면(꾸미다 꺼진 경우) 직접 그려 보여 준다.
class CardThumb extends StatefulWidget {
  const CardThumb({
    super.key,
    required this.card,
    required this.radius,
    this.drawing,
    this.blurred = false,
  });

  /// 아직 열지 않은, 가려야 할 사진.
  final bool blurred;

  final CardInfo card;
  final double radius;

  /// 미리보기 대신 그릴 것. 반응을 겹친 카드다.
  final PhotoCard? drawing;

  @override
  State<CardThumb> createState() => _CardThumbState();
}

class _CardThumbState extends State<CardThumb> {
  File? _preview;
  PhotoCard? _card;
  CardAssets? _assets;
  int _run = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 미리보기가 새로 만들어지면 사진 모음이 알려 준다.
    LibraryScope.of(context);
    _load();
  }

  @override
  void didUpdateWidget(CardThumb old) {
    super.didUpdateWidget(old);
    if (old.card.updatedAt != widget.card.updatedAt ||
        !identical(old.drawing, widget.drawing)) {
      _load();
    }
  }

  Future<void> _load() async {
    final run = ++_run;
    final library = LibraryScope.read(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final drawing = widget.drawing;
    if (drawing == null) {
      final file = library.files.file(widget.card.previewFile);
      if (file.path == _preview?.path) return;
      if (await file.exists()) {
        if (!mounted || run != _run) return;
        return setState(() {
          _preview = file;
          _dropDrawing();
        });
      }
      if (_card?.updatedAt == widget.card.updatedAt) return;
    } else if (identical(_card, drawing)) {
      return;
    }
    final card = drawing ?? await library.open(widget.card.id);
    if (card == null) return;
    final assets = CardAssets(pixelRatio: ratio);
    await assets.load(card, library.files);
    if (!mounted || run != _run) return assets.dispose();
    setState(() {
      _dropDrawing();
      _preview = null;
      _card = card;
      _assets = assets;
    });
  }

  void _dropDrawing() {
    _assets?.dispose();
    _assets = null;
    _card = null;
  }

  @override
  void dispose() {
    _dropDrawing();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview, card = _card, assets = _assets;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: ColoredBox(
        color: MemoryColors.line,
        child: SizedBox.expand(
          child: Blurred(
            on: widget.blurred,
            child: preview != null
                ? LayoutBuilder(
                    builder: (context, box) => Image.file(
                      preview,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      cacheWidth:
                          (box.maxWidth *
                                  MediaQuery.devicePixelRatioOf(context))
                              .round(),
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  )
                : card != null && assets != null
                ? FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: canvasSize,
                        painter: SidePainter(card, CardSide.front, assets),
                      ),
                    ),
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
  }
}

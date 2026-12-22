import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/paper_flip.dart';
import '../render/side_painter.dart';
import '../state/library.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import 'editor_page.dart';

/// 크게 보기. 옆으로 끌면 종이처럼 넘어가 뒷면이 보이고,
/// 위로 밀면 다음 사진, 아래로 밀면 이전 사진이다.
class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.cardId});

  final String cardId;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  PageController? _pages;

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final c in LibraryScope.of(context).cards)
        if (!c.isDraft) c,
    ];
    final start = cards.indexWhere((c) => c.id == widget.cardId);
    final pages = _pages ??= PageController(initialPage: start < 0 ? 0 : start);
    return Scaffold(
      body: PageView.builder(
        controller: pages,
        scrollDirection: Axis.vertical,
        itemCount: cards.length,
        itemBuilder: (context, i) => _CardPage(
          key: ValueKey(cards[i].id),
          info: cards[i],
          position: '${i + 1} / ${cards.length}',
        ),
      ),
    );
  }
}

/// 카드의 그림 기록을 읽어 [_CardView]에 준다. 고치고 돌아오면 다시 읽는다.
class _CardPage extends StatefulWidget {
  const _CardPage({super.key, required this.info, required this.position});

  final CardInfo info;
  final String position;

  @override
  State<_CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<_CardPage> {
  PhotoCard? _card;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_CardPage old) {
    super.didUpdateWidget(old);
    if (old.info.updatedAt != widget.info.updatedAt) _read();
  }

  Future<void> _read() async {
    final card = await LibraryScope.read(context).open(widget.info.id);
    if (!mounted) return;
    setState(() {
      _card = card;
      _failed = card == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    if (card != null) return _CardView(card: card, position: widget.position);
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: Stack(
        children: [
          BarButton(
            label: l.close,
            color: MemoryColors.secondary,
            onTap: () => Navigator.pop(context),
          ),
          if (_failed) Center(child: Text(l.cardUnreadable)),
        ],
      ),
    );
  }
}

class _CardView extends StatefulWidget {
  const _CardView({required this.card, required this.position});

  final PhotoCard card;
  final String position;

  @override
  State<_CardView> createState() => _CardViewState();
}

class _CardViewState extends State<_CardView>
    with SingleTickerProviderStateMixin {
  final _assets = CardAssets();
  int _version = 0;
  bool _loading = false;

  /// 넘어간 정도. 짝수면 앞면, 홀수면 뒷면.
  late final _turn = AnimationController.unbounded(vsync: this);
  (ui.Image, ui.Image)? _snapshots;

  CardSide get _side =>
      _turn.value.round().isEven ? CardSide.front : CardSide.back;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loading) {
      _loading = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(_CardView old) {
    super.didUpdateWidget(old);
    if (!identical(old.card, widget.card)) {
      _dropSnapshots();
      _load();
    }
  }

  Future<void> _load() async {
    await _assets.load(widget.card, LibraryScope.read(context).files);
    if (!mounted) return;
    _dropSnapshots();
    setState(() => _version++);
  }

  void _dropSnapshots() {
    _snapshots?.$1.dispose();
    _snapshots?.$2.dispose();
    _snapshots = null;
  }

  void _prepare() {
    final ratio =
        MediaQuery.devicePixelRatioOf(context) *
        MediaQuery.sizeOf(context).width /
        canvasSize.width;
    _snapshots ??= (
      snapshotSide(widget.card, CardSide.front, _assets, ratio),
      snapshotSide(widget.card, CardSide.back, _assets, ratio),
    );
  }

  /// 마지막으로 멈춘(또는 멈추러 가는) 면. 면이 바뀔 때만 진동한다.
  double _settled = 0;

  Future<void> _settle(double target) async {
    _prepare();
    if (target != _settled) HapticFeedback.selectionClick();
    _settled = target;
    await _turn.animateTo(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    if (mounted) setState(() {});
  }

  void _dragEnd(DragEndDetails d) {
    final v = -(d.primaryVelocity ?? 0);
    final t = _turn.value;
    _settle(
      v.abs() > 300
          ? (v > 0 ? t.ceilToDouble() : t.floorToDouble())
          : t.roundToDouble(),
    );
  }

  @override
  void dispose() {
    _turn.dispose();
    _dropSnapshots();
    _assets.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _turn.stop();
        _prepare();
      },
      onHorizontalDragUpdate: (d) =>
          _turn.value -= d.primaryDelta! / (context.size!.width * 0.9),
      onHorizontalDragEnd: _dragEnd,
      child: AnimatedBuilder(
        animation: _turn,
        builder: (context, _) {
          final turn = _turn.value;
          final moving = (turn - turn.roundToDouble()).abs() > 0.001;
          final onPhoto = _side == CardSide.front;
          return Stack(
            fit: StackFit.expand,
            children: [
              CardFit(
                builder: (context, _) => CustomPaint(
                  size: Size.infinite,
                  painter: moving && _snapshots != null
                      ? PaperFlipPainter(
                          front: _snapshots!.$1,
                          back: _snapshots!.$2,
                          turn: turn,
                        )
                      : SidePainter(
                          widget.card,
                          _side,
                          _assets,
                          assetsVersion: _version,
                        ),
                ),
              ),
              IgnorePointer(
                ignoring: moving,
                child: AnimatedOpacity(
                  opacity: moving ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: CardOverlay(child: _overlay(l, locale, onPhoto)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _overlay(AppLocalizations l, String locale, bool onPhoto) {
    final color = onPhoto ? MemoryColors.card : MemoryColors.ink;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: onPhoto && cardFills(context)
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (onPhoto) const PhotoShade(),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BarButton(
                      label: l.close,
                      color: color,
                      onTap: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(right: 24),
                      child: Text(
                        widget.position,
                        style: TextStyle(fontSize: 13, color: color),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                if (onPhoto)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: Text(
                      DateFormat.MMMd(locale).format(widget.card.createdAt),
                      style: TextStyle(fontSize: 13, color: color),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Row(
                    children: [
                      PillButton(
                        light: true,
                        label: onPhoto ? l.back : l.front,
                        onTap: () => _settle(_turn.value.roundToDouble() + 1),
                      ),
                      const SizedBox(width: 12),
                      PillButton(
                        light: true,
                        label: l.edit,
                        onTap: () => Navigator.push(
                          context,
                          fadeRoute<void>(
                            EditorPage(card: widget.card, side: _side),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 사진 위의 흰 글씨가 잘 보이게 위아래를 살짝 어둡게 한다.
class PhotoShade extends StatelessWidget {
  const PhotoShade({super.key, this.bottom = true});

  final bool bottom;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Column(
      children: [
        Container(
          height: 140,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x73000000), Color(0x00000000)],
            ),
          ),
        ),
        const Spacer(),
        if (bottom)
          Container(
            height: 240,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x80000000)],
              ),
            ),
          ),
      ],
    ),
  );
}

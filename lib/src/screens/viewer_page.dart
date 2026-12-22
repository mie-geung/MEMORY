import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import '../render/card_assets.dart';
import '../render/export.dart';
import '../render/paper_flip.dart';
import '../render/replay.dart';
import '../render/side_painter.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/people.dart';
import '../widgets/photo_source.dart';
import 'editor_page.dart';
import 'send_page.dart';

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
  int? _current;

  /// 열었을 때의 차례. 보는 동안 새 사진이 와도 보던 사진이 밀려나지 않는다.
  List<String>? _ids;

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = LibraryScope.of(context);
    final all = {
      for (final c in library.cards)
        if (!c.isDraft) c.id: c,
    };
    final received = all[widget.cardId]?.isReceived ?? false;
    final ids = _ids ??= [
      for (final c in all.values)
        if (c.isReceived == received) c.id,
    ];
    final cards = [for (final id in ids) ?all[id]];
    final start = cards.indexWhere((c) => c.id == widget.cardId);
    final pages = _pages ??= PageController(initialPage: start < 0 ? 0 : start);
    return Scaffold(
      body: PageView.builder(
        controller: pages,
        onPageChanged: (i) => setState(() => _current = i),
        scrollDirection: Axis.vertical,
        itemCount: cards.length,
        itemBuilder: (context, i) => _CardPage(
          key: ValueKey(cards[i].id),
          info: cards[i],
          position: '${i + 1} / ${cards.length}',
          deliveries: library.deliveriesOf(cards[i].id),
          active: i == (_current ?? pages.initialPage),
        ),
      ),
    );
  }
}

/// 카드의 그림 기록을 읽어 [_CardView]에 준다. 고치고 돌아오면 다시 읽는다.
class _CardPage extends StatefulWidget {
  const _CardPage({
    super.key,
    required this.info,
    required this.position,
    required this.deliveries,
    required this.active,
  });

  final CardInfo info;
  final String position;
  final List<Delivery> deliveries;

  /// 지금 화면에 있는 카드. 옆 카드는 미리 만들어져도 재생하지 않는다.
  final bool active;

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
    _markSeen();
  }

  void _markSeen() {
    if (widget.active) LibraryScope.read(context).markSeen(widget.info);
  }

  @override
  void didUpdateWidget(_CardPage old) {
    super.didUpdateWidget(old);
    if (old.info.updatedAt != widget.info.updatedAt) _read();
    if (!old.active) _markSeen();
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
    if (card != null) {
      return _CardView(
        card: card,
        position: widget.position,
        deliveries: widget.deliveries,
        active: widget.active,
      );
    }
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
  const _CardView({
    required this.card,
    required this.position,
    required this.deliveries,
    required this.active,
  });

  final PhotoCard card;
  final String position;
  final List<Delivery> deliveries;
  final bool active;

  @override
  State<_CardView> createState() => _CardViewState();
}

class _CardViewState extends State<_CardView> with TickerProviderStateMixin {
  final _assets = CardAssets();
  int _version = 0;
  bool _loading = false;

  /// 넘어간 정도. 짝수면 앞면, 홀수면 뒷면.
  late final _turn = AnimationController.unbounded(vsync: this);
  (ui.Image, ui.Image)? _snapshots;

  /// 다시 그려지기. 재생하지 않을 때는 끝(1)에 멈춰 있다.
  late final _replay = AnimationController(vsync: this, value: 1)
    ..addStatusListener((_) => _replayDone.value++);
  final _replayDone = ValueNotifier(0);
  late final _life = AppLifecycleListener(onInactive: _finishReplay);
  ReplayPlan? _plan;

  /// 이미 그려지는 것을 본 면. 처음 보는 면은 빈 모습에서 시작한다.
  final _seen = <CardSide>{};
  bool _loaded = false;
  bool _saving = false;

  bool get _turning =>
      _turn.isAnimating ||
      (_turn.value - _turn.value.roundToDouble()).abs() > .001;

  CardSide get _side =>
      _turn.value.round().isEven ? CardSide.front : CardSide.back;

  /// [side]를 처음 보여 주면 다시 그린다. [again]이면 본 면도 다시 그린다.
  void _play({bool again = false}) {
    if (!_loaded || !widget.active || _turning) return;
    final side = _side;
    if (!_seen.add(side) && !again) return;
    _dropSnapshots();
    final plan = ReplayPlan(widget.card.items(side));
    if (plan.duration == Duration.zero || _reduceMotion) {
      return _finishReplay();
    }
    setState(() => _plan = plan);
    _replay
      ..duration = plan.duration
      ..forward(from: 0);
  }

  bool get _reduceMotion {
    final f = View.of(context).platformDispatcher.accessibilityFeatures;
    return f.reduceMotion || f.disableAnimations;
  }

  /// 바로 끝 모습으로. 뒤집거나 나가거나 전화를 받을 때도 부른다.
  void _finishReplay() {
    if (_replay.value < 1) _replay.value = 1;
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    final l = AppLocalizations.of(context);
    try {
      if (_assets[widget.card.photo] == null) {
        throw const FormatException('Photo not loaded');
      }
      final card = widget.card;
      // 저장하는 사이 화면이 닫히면 _assets가 비워지므로, 두 면을 먼저 다 만든다.
      final images = await Future.wait([
        for (final side in CardSide.values) exportSide(card, side, _assets),
      ]);
      for (final side in CardSide.values) {
        await Gal.putImageBytes(
          images[side.index],
          name: 'MEMORY_${card.id}_${side.name}',
        );
      }
      if (mounted) showMessage(context, l.savedToPhotos);
    } on GalException catch (e) {
      if (!mounted) return;
      e.type == GalExceptionType.permissionDenied
          ? showSettingsMessage(context, l.photosDenied)
          : showMessage(context, l.saveFailed);
    } on Exception {
      if (mounted) showMessage(context, l.saveFailed);
    } finally {
      _saving = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loading) {
      _loading = true;
      _life;
      _load();
    }
  }

  @override
  void didUpdateWidget(_CardView old) {
    super.didUpdateWidget(old);
    if (!identical(old.card, widget.card)) {
      _finishReplay();
      _dropSnapshots();
      _load();
    }
    if (old.active != widget.active) {
      widget.active ? _play() : _finishReplay();
    }
  }

  Future<void> _load() async {
    await _assets.load(widget.card, LibraryScope.read(context).files);
    if (!mounted) return;
    _dropSnapshots();
    setState(() {
      _version++;
      _loaded = true;
    });
    // 넘기는 도중에 사진이 도착했으면 다 넘어간 뒤에 재생한다.
    _turning ? _prepare() : _play();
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
    _finishReplay();
    // 아직 보지 않은 면은 빈 종이로 넘어와서 그려지기 시작한다.
    final card = widget.card.copyWith(
      front: _seen.contains(CardSide.front) || _reduceMotion ? null : const [],
      back: _seen.contains(CardSide.back) || _reduceMotion ? null : const [],
    );
    _snapshots ??= (
      snapshotSide(card, CardSide.front, _assets, ratio),
      snapshotSide(card, CardSide.back, _assets, ratio),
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
    if (!mounted) return;
    setState(() {});
    // 넘기는 도중 다시 잡으면 아직 멈춘 것이 아니다.
    if (_turn.value == target) _play();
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
    _life.dispose();
    _replay.dispose();
    _replayDone.dispose();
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
      onTap: _finishReplay,
      onHorizontalDragStart: (_) {
        _turn.stop();
        _prepare();
      },
      onHorizontalDragUpdate: (d) {
        if (_snapshots == null) _prepare();
        _turn.value -= d.primaryDelta! / (context.size!.width * 0.9);
      },
      onHorizontalDragEnd: _dragEnd,
      child: AnimatedBuilder(
        // 재생이 끝나면 끝 모습 그림으로 바꾼다. 재생 중에는 그림만 다시 그린다.
        animation: Listenable.merge([_turn, _replayDone]),
        builder: (context, _) {
          final turn = _turn.value;
          final moving = _turning;
          final onPhoto = _side == CardSide.front;
          return Stack(
            fit: StackFit.expand,
            children: [
              CardFit(
                builder: (context, _) => CustomPaint(
                  size: Size.infinite,
                  painter: _painter(turn, moving),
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

  CustomPainter _painter(double turn, bool moving) {
    final snapshots = _snapshots, plan = _plan;
    if (moving && snapshots != null) {
      return PaperFlipPainter(
        front: snapshots.$1,
        back: snapshots.$2,
        turn: turn,
      );
    }
    if (_replay.value < 1 && plan != null) {
      return ReplayPainter(widget.card, _side, _assets, plan, _replay);
    }
    // 사진을 읽는 동안 다 그려진 모습이 먼저 비치지 않게 한다.
    final card = _seen.contains(_side) || _reduceMotion
        ? widget.card
        : widget.card.copyWith(front: const [], back: const []);
    return SidePainter(card, _side, _assets, assetsVersion: _version);
  }

  /// 누구와 주고받았는지와 날짜.
  String _caption(AppLocalizations l, String locale, Sent sent) {
    final date = DateFormat.MMMd(locale).format(widget.card.createdAt);
    if (widget.card.from case final uid?) {
      return '${nameOf(context, uid)} · $date';
    }
    if (sent.failed.isNotEmpty) {
      return l.notDeliveredTo(namesOf(context, sent.failed));
    }
    if (sent.waiting.isNotEmpty) {
      final to = l.sendingTo(namesOf(context, sent.waiting));
      return switch (MailScope.of(context).trouble) {
        Mail.storageFull => '$to\n${l.storageFull}',
        Mail.serverFull => '$to\n${l.serverFull}',
        PostError.offline => '$to\n${l.offline}',
        _ => to,
      };
    }
    return sent.all.isEmpty
        ? date
        : '${l.toOne(namesOf(context, sent.all))} · $date';
  }

  Widget _overlay(AppLocalizations l, String locale, bool onPhoto) {
    final color = onPhoto ? MemoryColors.card : MemoryColors.ink;
    final sent = sentOf(widget.deliveries);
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
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 24),
                        child: Text(
                          widget.position,
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: color),
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                if (onPhoto)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: Text(
                      _caption(l, locale, sent),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: color),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (sent.failed.isNotEmpty)
                        PillButton(
                          light: true,
                          label: l.sendAgain,
                          onTap: () =>
                              MailScope.read(context).retry(widget.card.id),
                        )
                      else if (!widget.card.isReceived)
                        PillButton(
                          light: true,
                          label: l.send,
                          onTap: () {
                            _finishReplay();
                            sendCard(context, widget.card.info);
                          },
                        ),
                      PillButton(
                        light: true,
                        label: onPhoto ? l.back : l.front,
                        onTap: () => _settle(_turn.value.roundToDouble() + 1),
                      ),
                      // 보낸 사진을 고치면 친구가 받은 것과 달라진다.
                      if (!widget.card.isReceived && sent.all.isEmpty)
                        PillButton(
                          light: true,
                          label: l.edit,
                          onTap: () {
                            _finishReplay();
                            Navigator.push(
                              context,
                              fadeRoute<void>(
                                EditorPage(card: widget.card, side: _side),
                              ),
                            );
                          },
                        ),
                      if (widget.card
                          .items(_side)
                          .any((i) => i is! UnknownItem))
                        PillButton(
                          light: true,
                          label: l.replay,
                          onTap: () => _play(again: true),
                        ),
                      PillButton(light: true, label: l.save, onTap: _save),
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

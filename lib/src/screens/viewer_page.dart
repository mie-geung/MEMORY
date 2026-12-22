import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoAlertDialog,
        CupertinoDialogAction,
        showCupertinoDialog,
        showCupertinoModalPopup;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:intl/intl.dart';

import '../data/mail_repository.dart' show CardLinkRow;
import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../net/post_office.dart';
import '../render/card_assets.dart';
import '../render/export.dart';
import '../render/paper_flip.dart';
import '../render/replay.dart';
import '../render/side_painter.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/confirm.dart';
import '../widgets/motion.dart';
import '../widgets/notice.dart' show errorText;
import '../widgets/people.dart';
import '../widgets/veil.dart';
import 'report_page.dart';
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

  /// 버튼 줄의 높이.
  final _tools = ValueNotifier(0.0);
  int? _current;

  /// 열었을 때의 차례. 보는 동안 새 사진이 와도 보던 사진이 밀려나지 않는다.
  List<String>? _ids;

  @override
  void dispose() {
    _pages?.dispose();
    _tools.dispose();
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
    return ValueListenableBuilder(
      valueListenable: _tools,
      builder: (context, height, child) {
        // 아래쪽 안내는 버튼 줄 위에 뜬다.
        final theme = Theme.of(context);
        return Theme(
          data: theme.copyWith(
            snackBarTheme: theme.snackBarTheme.copyWith(
              insetPadding: EdgeInsets.fromLTRB(
                15,
                5,
                15,
                math.min(height, MediaQuery.sizeOf(context).height / 2) + 8,
              ),
            ),
          ),
          child: child!,
        );
      },
      child: Scaffold(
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
            reactions: library.reactionsOf(cards[i].id),
            active: i == (_current ?? pages.initialPage),
            tools: _tools,
            chosen: cards[i].id == widget.cardId,
          ),
        ),
      ),
    );
  }
}

/// 카드의 그림 기록을 읽어 [CardView]에 준다. 고치고 돌아오면 다시 읽는다.
class _CardPage extends StatefulWidget {
  const _CardPage({
    super.key,
    required this.info,
    required this.position,
    required this.deliveries,
    required this.reactions,
    required this.active,
    required this.tools,
    required this.chosen,
  });

  /// 이 사진을 골라서 열었다. 위아래로 넘기다 나온 것이 아니다.
  final bool chosen;

  final ValueNotifier<double> tools;
  final CardInfo info;
  final String position;
  final List<Delivery> deliveries;
  final List<Reaction> reactions;

  /// 지금 화면에 있는 카드. 옆 카드는 미리 만들어져도 재생하지 않는다.
  final bool active;

  @override
  State<_CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<_CardPage> {
  PhotoCard? _card;
  List<DrawnReaction> _reactions = const [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _read();
    _markSeen();
  }

  /// 열기 전에 가릴 까닭. 새 친구의 첫 사진은 골라서 눌렀으면 바로 보여 준다.
  late Cover? _cover = switch (LibraryScope.read(context)) {
    _ when widget.info.isNew && widget.info.sensitive => Cover.sensitive,
    final library when library.isFirst(widget.info) && !widget.chosen =>
      Cover.first,
    _ => null,
  };

  void _markSeen() {
    if (widget.active && _cover == null) {
      LibraryScope.read(context).markSeen(widget.info);
    }
  }

  void _uncover() {
    setState(() => _cover = null);
    _markSeen();
  }

  @override
  void didUpdateWidget(_CardPage old) {
    super.didUpdateWidget(old);
    // 그리는 중인 것은 여기에 보이지 않는다.
    List<String> ids(_CardPage page) => [
      for (final r in page.reactions)
        if (!r.isDraft) r.id,
    ];
    if (old.info.updatedAt != widget.info.updatedAt ||
        !listEquals(ids(old), ids(widget))) {
      _read();
    }
    if (!old.active) _markSeen();
  }

  Future<void> _read() async {
    final library = LibraryScope.read(context);
    final reactions = await library.drawnReactions(widget.info.id);
    final card = await library.open(widget.info.id);
    if (!mounted) return;
    setState(() {
      _card = card;
      _reactions = [
        for (final r in reactions)
          if (!r.info.isDraft) r,
      ];
      _failed = card == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    if (card != null) {
      return CardView(
        card: card,
        position: widget.position,
        deliveries: widget.deliveries,
        reactions: _reactions,
        states: {for (final r in widget.reactions) r.id: r.state},
        active: widget.active,
        tools: widget.tools,
        cover: _cover,
        onUncover: _uncover,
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

/// 링크로 연, 아직 모음에 넣지 않은 카드에 보일 말과 버튼.
typedef Guest = ({String name, String caption, VoidCallback? onAccept});

/// 열기 전에 가리는 까닭.
enum Cover { first, sensitive }

/// 카드 한 장. 넘기고, 다시 그려지고, 반응을 차례로 본다.
class CardView extends StatefulWidget {
  const CardView({
    super.key,
    required this.card,
    this.position = '',
    this.deliveries = const [],
    this.reactions = const [],
    this.states = const {},
    this.active = true,
    this.guest,
    this.tools,
    this.cover,
    this.onUncover,
  });

  /// 가려 둔 사진이면 그 까닭. 열면 [onUncover]를 부른다.
  final Cover? cover;
  final VoidCallback? onUncover;

  /// 버튼 줄의 높이를 알려 줄 곳.
  final ValueNotifier<double>? tools;

  final PhotoCard card;
  final String position;
  final List<Delivery> deliveries;

  /// 던진 차례대로. 그리는 중인 것은 없다.
  final List<DrawnReaction> reactions;

  /// 내가 던진 반응이 지금 어떻게 됐는지.
  final Map<String, DeliveryState?> states;
  final bool active;
  final Guest? guest;

  @override
  State<CardView> createState() => _CardViewState();
}

class _CardViewState extends State<CardView> with TickerProviderStateMixin {
  final _assets = CardAssets();
  final _toolsKey = GlobalKey();

  /// 버튼은 카드와 글씨 크기에 따라 여러 줄이 된다.
  void _measureTools() {
    if (widget.tools case final tools? when widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.active) return;
        if (_toolsKey.currentContext?.size case final size?) {
          tools.value = size.height;
        }
      });
    }
  }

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

  /// 보고 있는 반응. null이면 원래 카드만 본다.
  String? _step;
  int get _index => widget.reactions.indexWhere((r) => r.info.id == _step);
  Reaction? get _reaction => switch (_index) {
    -1 => null,
    final i => widget.reactions[i].info,
  };

  /// 화면에 그리는 카드. 반응이면 원래 카드와 앞선 반응이 아래에 깔린다.
  late PhotoCard _shown = widget.card;

  void _show(String? step) {
    _step = step;
    _seen.clear();
    _stack();
  }

  void _stack() {
    final i = _index;
    _shown = i < 0 ? widget.card : stackAt(widget.card, widget.reactions, i);
  }

  /// 처음 볼 것. 아직 보지 않은 반응, 없으면 마지막 반응이다.
  String? get _first {
    final all = widget.reactions;
    return (all.where((r) => r.info.isNew).firstOrNull ?? all.lastOrNull)
        ?.info
        .id;
  }

  /// 보았다고 적은 반응.
  final _marked = <String>{};

  /// 앞면에 그린 것이 없는 반응은 뒷면부터 보여 준다.
  bool get _startsBehind =>
      _step != null && _shown.front.isEmpty && _shown.back.isNotEmpty;

  /// 원래 카드, 첫 반응, 둘째 반응… 차례로 넘긴다.
  void _next() {
    _finishReplay();
    final next = _index + 1;
    setState(() {
      _show(
        next < widget.reactions.length ? widget.reactions[next].info.id : null,
      );
      _dropSnapshots();
    });
    // 넘기는 동안 붙인 사진을 읽고, 다 읽으면 그려지기 시작한다.
    _load();
    if (_startsBehind != (_side == CardSide.back)) {
      _settle(_turn.value.roundToDouble() + 1);
    }
  }

  @override
  void initState() {
    super.initState();
    _show(_first);
    if (_startsBehind) _turn.value = _settled = 1;
  }

  bool get _turning =>
      _turn.isAnimating ||
      (_turn.value - _turn.value.roundToDouble()).abs() > .001;

  CardSide get _side =>
      _turn.value.round().isEven ? CardSide.front : CardSide.back;

  /// 가렸다가 연 반응.
  final _uncovered = <String>{};

  /// 지금 가려야 하는 까닭. 아래에 깔린 반응이 가려야 할 것이어도 가린다.
  Cover? get _cover {
    if (widget.cover case final cover?) return cover;
    final peer = _reaction?.peer;
    final hidden = widget.reactions
        .take(_index + 1)
        .any(
          (r) =>
              r.info.peer == peer &&
              r.info.sensitive &&
              r.info.isNew &&
              !_uncovered.contains(r.info.id),
        );
    return hidden ? Cover.sensitive : null;
  }

  void _uncover() {
    if (widget.cover != null) {
      widget.onUncover?.call();
    } else {
      setState(
        () => _uncovered.addAll([
          for (final r in widget.reactions.take(_index + 1)) r.info.id,
        ]),
      );
    }
    // 가림이 걷힌 다음 그림에서 그려지기 시작한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _play();
    });
  }

  /// [side]를 처음 보여 주면 다시 그린다. [again]이면 본 면도 다시 그린다.
  void _play({bool again = false}) {
    if (!_loaded || !widget.active || _turning || _cover != null) return;
    if (_reaction case final reaction? when _marked.add(reaction.id)) {
      unawaited(LibraryScope.read(context).markReactionSeen(reaction));
    }
    final side = _side;
    if (!_seen.add(side) && !again) return;
    _dropSnapshots();
    // '동작 줄이기'를 켰으면 저절로 재생하지 않고, 눌렀을 때만 하나씩 나타난다.
    if (_reduceMotion && !again) return _finishReplay();
    final items = _shown.items(side);
    final plan = _reduceMotion ? ReplayPlan.still(items) : ReplayPlan(items);
    if (plan.duration == Duration.zero) return _finishReplay();
    setState(() => _plan = plan);
    _replay
      ..duration = plan.duration
      ..forward(from: 0);
  }

  bool get _reduceMotion => reduceMotion(context);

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
      final card = _shown;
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
  void didUpdateWidget(CardView old) {
    super.didUpdateWidget(old);
    if (!identical(old.card, widget.card) ||
        !identical(old.reactions, widget.reactions)) {
      _finishReplay();
      final known = {for (final r in old.reactions) r.info.id};
      final thrown = widget.reactions
          .where((r) => r.info.mine && !known.contains(r.info.id))
          .firstOrNull;
      if (thrown != null) {
        _show(thrown.info.id);
      } else if (_step != null && _index < 0) {
        // 보고 있던 반응을 되돌렸다.
        _show(_first);
      } else {
        _stack();
      }
      if (thrown != null && _startsBehind != (_side == CardSide.back)) {
        _turn.value = _settled = _turn.value.roundToDouble() + 1;
      }
      _dropSnapshots();
      _load();
    }
    if (old.active != widget.active) {
      widget.active ? _play() : _finishReplay();
    }
  }

  /// 지금 보는 것과 그 아래 깔린 것만 읽는다.
  Future<void> _load() async {
    _loaded = false;
    final files = LibraryScope.read(context).files;
    if (!await _assets.load(_shown, files) || !mounted) return;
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
    final card = _shown.copyWith(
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
    _measureTools();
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
              if (_cover case final cover?)
                _covered(l, cover)
              else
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

  Widget _covered(AppLocalizations l, Cover cover) {
    final guest = widget.guest;
    final (title, body, label) = switch (cover) {
      Cover.sensitive => (l.sensitiveTitle, l.sensitiveBody, l.seePhotos),
      Cover.first => (
        guest == null
            ? l.firstTitle(nameOf(context, widget.card.from!))
            : l.firstGuestTitle,
        [if (guest != null) guest.caption, l.firstBody].join('\n'),
        l.openPhoto,
      ),
    };
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Veil(title: title, body: body, label: label, onOpen: _uncover),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: BarButton(
                label: l.close,
                color: MemoryColors.card,
                onTap: () => Navigator.pop(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 신고하거나 차단할 수 있는, 남이 보낸 것. 내가 만든 것이면 null.
  ({String uid, String name, Reaction? reaction})? get _sender {
    if (widget.guest case final guest?) {
      return (uid: widget.card.from!, name: guest.name, reaction: null);
    }
    final reaction = _reaction;
    final uid = reaction == null
        ? widget.card.from
        : reaction.mine
        ? null
        : reaction.peer;
    if (uid == null) return null;
    return (uid: uid, name: nameOf(context, uid), reaction: reaction);
  }

  Future<void> _more() async {
    final sender = _sender;
    if (sender == null) return;
    _finishReplay();
    final l = AppLocalizations.of(context);
    final friends = FriendsScope.read(context);
    final friend = friends.find(sender.uid);
    CupertinoActionSheetAction action(String label, String value) =>
        CupertinoActionSheetAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(context, value),
          child: Text(label),
        );
    final chosen = await showCupertinoModalPopup<String>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: Text(sender.name),
        actions: [
          action(l.report, 'report'),
          if (friend?.state == FriendState.friend) action(l.block, 'block'),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    if (chosen == 'report') {
      await Navigator.push(
        context,
        fadeRoute<void>(
          ReportPage(
            card: _shown,
            original: widget.card.info,
            from: sender.uid,
            name: sender.name,
            reaction: sender.reaction,
            guest: widget.guest != null,
          ),
        ),
      );
      return;
    }
    final yes = await confirm(
      context,
      title: l.blockAsk(sender.name),
      body: l.blockAskBody,
      label: l.block,
    );
    if (!yes || !mounted) return;
    try {
      await friends.block(friend!);
      if (mounted) setState(() {});
    } on PostError catch (e) {
      if (mounted) showMessage(context, errorText(l, e));
    }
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
      return ReplayPainter(_shown, _side, _assets, plan, _replay);
    }
    // 사진을 읽는 동안 다 그려진 모습이 먼저 비치지 않게 한다.
    final card = _seen.contains(_side) || _reduceMotion
        ? _shown
        : _shown.copyWith(front: const [], back: const []);
    return SidePainter(card, _side, _assets, assetsVersion: _version);
  }

  /// 누구와 주고받았는지와 날짜.
  String _caption(AppLocalizations l, String locale, Sent sent) {
    if (widget.guest case final guest?) return guest.caption;
    String day(DateTime at) => DateFormat.MMMd(locale).format(at);
    final date = day(widget.card.createdAt);
    final reaction = _reaction;
    if (reaction == null) {
      if (widget.card.from case final uid?) {
        return '${nameOf(context, uid)} · $date';
      }
    } else if (sent.failed.isEmpty && sent.waiting.isEmpty) {
      final name = nameOf(context, reaction.peer);
      final what = reaction.mine ? l.reactionTo(name) : l.reactionOf(name);
      return '$what · ${day(reaction.at!)}';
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

  /// 반응을 던질 친구. 받은 카드면 보낸 사람, 반응을 보고 있으면 그 친구다.
  ({String peer, String ref})? get _target {
    if (widget.guest != null) return null;
    final (peer, ref) = switch (_reaction) {
      final r? => (r.peer, r.ref),
      null => (widget.card.from, widget.card.mid),
    };
    if (peer == null || ref == null) return null;
    final friend = FriendsScope.of(context).find(peer);
    return friend?.state == FriendState.friend ? (peer: peer, ref: ref) : null;
  }

  /// 내 사진을 열어 봤다고 알려 온 친구들의 이름. 없으면 null.
  String? get _openers {
    if (_reaction != null) return null;
    final opened = [
      for (final d in widget.deliveries)
        if (d.seenAt != null) d.uid,
    ];
    return opened.isEmpty ? null : namesOf(context, opened);
  }

  bool _reacting = false;

  /// 지금까지 주고받은 것 위에 덧그리고, 이어서 위로 던진다.
  Future<void> _react(String peer, String ref) async {
    if (_reacting) return;
    final l = AppLocalizations.of(context);
    final library = LibraryScope.read(context);
    final mail = MailScope.read(context);
    final before = [
      for (final r in widget.reactions)
        if (r.info.peer == peer) r,
    ];
    if (before.length >= Reaction.most) {
      return showMessage(context, l.reactionFull(Reaction.most));
    }
    _reacting = true;
    _finishReplay();
    // 다시 그리기 시작하면 앞의 반응은 되돌릴 수 없다.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    try {
      final card = widget.card;
      // 그리다 만 것이 있으면 이어서 그린다.
      final draft = (await library.drawnReactions(card.id))
          .where((r) => r.info.isDraft && r.info.peer == peer)
          .firstOrNull;
      if (!mounted) return;
      final info = draft?.info ?? mail.newReaction(card, peer, ref);
      PhotoCard over(PhotoCard? top) =>
          stack(card, before, peer: peer, id: info.id, top: top);
      final finished = await Navigator.push(
        context,
        fadeRoute<bool>(
          EditorPage(
            card: over(draft?.drawing),
            side: _side,
            onSave: (drawing) => library.saveReaction(info, drawing),
          ),
        ),
      );
      final drawn = (await library.drawnReactions(card.id))
          .where((r) => r.info.id == info.id)
          .firstOrNull;
      if (drawn == null) return;
      if (drawn.drawing.front.isEmpty && drawn.drawing.back.isEmpty) {
        await library.deleteReaction(info.id);
        return;
      }
      if (finished != true || !mounted) return;
      await sendCard(
        context,
        card.info,
        reaction: (info: info, drawing: over(drawn.drawing)),
      );
    } finally {
      _reacting = false;
    }
  }

  Future<void> _endLinks(List<CardLinkRow> links) async {
    final l = AppLocalizations.of(context);
    final mail = MailScope.read(context);
    final end = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(l.endLinkAsk),
        content: Text(l.endLinkBody),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.endLink),
          ),
        ],
      ),
    );
    if (end != true) return;
    try {
      for (final link in links) {
        await mail.links.end(link);
      }
      if (mounted) showMessage(context, l.linkEndedDone);
    } on PostError catch (e) {
      if (mounted) showMessage(context, errorText(l, e));
    }
  }

  Widget _overlay(AppLocalizations l, String locale, bool onPhoto) {
    final color = onPhoto ? MemoryColors.card : MemoryColors.ink;
    final reaction = _reaction;
    final sent = sentOf(switch (reaction) {
      null => widget.deliveries,
      Reaction(:final id, :final peer) => [
        if (widget.states[id] case final state?)
          (uid: peer, state: state, seenAt: null),
      ],
    });
    final to = _target;
    final guest = widget.guest;
    final mine = !widget.card.isReceived && guest == null;
    final links = !mine
        ? const <CardLinkRow>[]
        : LibraryScope.of(context).linksOf(widget.card.id, DateTime.now());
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
                        padding: EdgeInsets.only(
                          right: _sender == null ? 24 : 8,
                        ),
                        child: Text(
                          widget.position,
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: color),
                        ),
                      ),
                    ),
                    if (_sender != null)
                      Semantics(
                        button: true,
                        label: l.more,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _more,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 20, 10),
                            child: Icon(
                              Icons.more_horiz,
                              size: 24,
                              color: color,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                // 글씨가 아주 크면 버튼이 위로 넘치므로 밀어서 본다.
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: SingleChildScrollView(
                      reverse: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (widget.reactions.isNotEmpty)
                            _ReactionDots(
                              count: widget.reactions.length,
                              index: _index,
                              color: color,
                              onTap: _next,
                            ),
                          if (onPhoto || reaction != null || guest != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                              child: Text(
                                [
                                  _caption(l, locale, sent),
                                  if (_openers case final names?)
                                    l.openedBy(names),
                                  if (links.lastOrNull case final link?)
                                    l.linkUntil(
                                      DateFormat.MMMd(locale)
                                          .format(link.expiresAt),
                                    ),
                                ].join('\n'),
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: color),
                              ),
                            ),
                          Padding(
                            key: _toolsKey,
                            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (guest?.onAccept case final accept?)
                                  PillButton(
                                    light: true,
                                    label: l.accept,
                                    onTap: accept,
                                  ),
                                if (to != null)
                                  PillButton(
                                    light: true,
                                    label: l.react,
                                    onTap: () => _react(to.peer, to.ref),
                                  ),
                                if (sent.failed.isNotEmpty)
                                  PillButton(
                                    light: true,
                                    label: l.sendAgain,
                                    onTap: () =>
                                        MailScope.read(context)
                                            .retry(widget.card.id),
                                  )
                                else if (mine)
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
                                  onTap: () =>
                                      _settle(_turn.value.roundToDouble() + 1),
                                ),
                                // 보낸 사진을 고치면 친구가 받은 것과 달라진다.
                                if (mine &&
                                    widget.deliveries.isEmpty &&
                                    widget.reactions.isEmpty &&
                                    links.isEmpty)
                                  PillButton(
                                    light: true,
                                    label: l.edit,
                                    onTap: () {
                                      _finishReplay();
                                      Navigator.push(
                                        context,
                                        fadeRoute<void>(
                                          EditorPage(
                                            card: widget.card,
                                            side: _side,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                if (_shown
                                    .items(_side)
                                    .any((i) => i is! UnknownItem))
                                  PillButton(
                                    light: true,
                                    label: l.replay,
                                    onTap: () => _play(again: true),
                                  ),
                                PillButton(
                                  light: true,
                                  label: l.save,
                                  onTap: _save,
                                ),
                                if (links.isNotEmpty)
                                  PillButton(
                                    light: true,
                                    label: l.endLink,
                                    onTap: () => _endLinks(links),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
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

/// 반응의 수만큼 놓인 작은 점. 누르면 다음 반응으로 넘어간다.
class _ReactionDots extends StatelessWidget {
  const _ReactionDots({
    required this.count,
    required this.index,
    required this.color,
    required this.onTap,
  });

  final int count;

  /// 보고 있는 반응. 원래 사진이면 -1.
  final int index;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: index < 0
          ? l.reactionNone(count)
          : l.reactionNumber(count, index + 1),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 88),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          // 많으면 줄어들어 한 줄에 들어간다.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                for (var i = 0; i < count; i++)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(right: 7),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == index ? color : color.withValues(alpha: .4),
                    ),
                  ),
              ],
            ),
          ),
        ),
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

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';

import '../crypto/package.dart' show ReactionsFull, TooBig;
import '../l10n/app_localizations.dart';
import '../models/bad_words.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/motion.dart';
import '../widgets/notice.dart';
import '../widgets/share_card.dart';
import 'invite_page.dart';

/// 받을 사람을 골라 보낸다. 보냈으면 5초 동안 되돌릴 수 있게 알린다.
/// [reaction]을 주면 [card]에 단 반응을 그 친구에게만 보낸다.
Future<void> sendCard(
  BuildContext context,
  CardInfo card, {
  DrawnReaction? reaction,
}) async {
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  final mail = MailScope.read(context);
  final l = AppLocalizations.of(context);
  if (FriendsScope.read(context).moved) {
    return showMessage(context, l.movedBody);
  }
  final mid = await Navigator.push(
    context,
    fadeRoute<String>(SendPage(card: card, reaction: reaction)),
  );
  if (mid == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(switch (mail.trouble) {
          null => reaction == null ? l.photoSent : l.reactionSent,
          PostError.offline => l.willSend,
          _ => l.willSendRoom,
        }),
        duration: Mail.undoTime,
        persist: false,
        action: SnackBarAction(
          label: l.undo,
          onPressed: () async {
            final undone = await mail.undo(mid);
            if (!undone && context.mounted) showMessage(context, l.tooLate);
          },
        ),
      ),
    );
}

/// 친구를 고르고 사진을 위로 밀어 보낸다. 보냈으면 번호를 돌려준다.
class SendPage extends StatefulWidget {
  const SendPage({super.key, required this.card, this.reaction});

  final CardInfo card;

  /// 그림은 원래 카드 위에 겹친 것이다.
  final DrawnReaction? reaction;

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> with TickerProviderStateMixin {
  final _chosen = <String>{};
  bool _ready = false;
  bool _sending = false;

  /// 손가락을 따라 움직인 만큼. 화면 크기를 1로 센다.
  final _pull = ValueNotifier(Offset.zero);
  Offset _from = Offset.zero;
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addListener(_follow);

  void _follow() =>
      _pull.value = _from * (1 - Curves.easeOutCubic.transform(_settle.value));

  /// 전화가 오거나 화면이 꺼져서 손을 뗀 것으로 처리되면 보내지 않는다.
  bool _interrupted = false;

  /// 던진 뒤의 움직임. 0에서 [_inFaces]까지 얼굴로 들어가고, 1에서 '보냈어요'가 보인다.
  late final _throw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  static const _inFaces = 450 / 600;

  /// '보냈어요'를 읽을 시간.
  static const _hold = Duration(milliseconds: 500);

  final _page = GlobalKey(), _photo = GlobalKey(), _faces = GlobalKey();
  final _scroll = ScrollController();

  /// 던지는 순간의 사진. 여러 장으로 나뉘어도 사진은 한 번만 읽는다.
  ui.Image? _shot;
  _Flight? _flight;

  @override
  void dispose() {
    _settle.dispose();
    _throw.dispose();
    _pull.dispose();
    _scroll.dispose();
    _shot?.dispose();
    super.dispose();
  }

  /// 보내는 동안의 목록. 보내기로 적는 순간 목록에서 빠지지 않게 붙들어 둔다.
  List<Friend>? _held;

  /// 아직 이 사진을 보내지 않은 친구. 최근에 주고받은 사람부터.
  List<Friend> _people(BuildContext context) {
    if (_held case final held?) return held;
    if (widget.reaction case final reaction?) {
      return [
        for (final f in FriendsScope.of(context).friends)
          if (f.uid == reaction.info.peer) f,
      ];
    }
    final got = {
      for (final d in LibraryScope.of(context).deliveriesOf(widget.card.id))
        if (d.state != DeliveryState.failed) d.uid,
    };
    DateTime last(Friend f) => f.lastAt ?? f.addedAt;
    return [
      for (final f in FriendsScope.of(context).friends)
        if (!got.contains(f.uid)) f,
    ]..sort((a, b) => last(b).compareTo(last(a)));
  }

  void _toggle(Friend friend) {
    HapticFeedback.selectionClick();
    if (_chosen.remove(friend.uid)) return setState(() {});
    if (_chosen.length >= Mail.maxPeople) {
      return showMessage(
        context,
        AppLocalizations.of(context).tooManyChosen(Mail.maxPeople),
      );
    }
    setState(() => _chosen.add(friend.uid));
  }

  void _drag(DragUpdateDetails d, List<Friend> to) {
    _settle.stop();
    final screen = MediaQuery.sizeOf(context);
    // 아래로 끌거나 받을 사람이 없으면 조금만 따라온다.
    final heavy = to.isEmpty || _pull.value.dy > 0;
    _pull.value += Offset(
      d.delta.dx / screen.width * (to.isEmpty ? .25 : .5),
      d.delta.dy / screen.height * (heavy ? .25 : 1),
    );
  }

  void _dragEnd(DragEndDetails d, List<Friend> to) {
    final lift = -_pull.value.dy;
    final v = d.velocity.pixelsPerSecond;
    final flick = v.dy < -700 && v.dy.abs() > v.dx.abs() && lift > .03;
    if (to.isNotEmpty && !_interrupted && (flick || lift > .18)) {
      _send(to);
    } else {
      _back();
    }
  }

  void _back() {
    _from = _pull.value;
    _settle.forward(from: 0);
  }

  bool _sharing = false;

  /// 앱 밖으로 보낸다. 링크를 만드는 동안 기다린다.
  Future<void> _share() async {
    if (_sharing || _sending) return;
    setState(() => _sharing = true);
    final l = AppLocalizations.of(context);
    String? problem;
    try {
      final shared = await shareCard(context, widget.card);
      if (shared && mounted) {
        showMessage(context, l.linkMade);
        closePage(context);
      }
    } on TooBig {
      problem = l.tooBig;
    } on BadWords {
      problem = l.badWords;
    } on FormatException {
      problem = l.cardUnreadable;
    } on PostError catch (e) {
      problem = errorText(l, e);
    } on Exception catch (e) {
      debugPrint('share failed: ${e.runtimeType}');
      problem = l.saveFailed;
    }
    if (!mounted) return;
    setState(() => _sharing = false);
    if (problem != null) showMessage(context, problem);
  }

  Future<void> _send(List<Friend> to) async {
    if (_sending || _sharing || to.isEmpty) return;
    _settle.stop();
    setState(() {
      _held = _people(context);
      _sending = true;
    });
    final l = AppLocalizations.of(context);
    try {
      final mail = MailScope.read(context);
      final after = _throw.duration! + _hold;
      final sent = switch (widget.reaction) {
        final reaction? => mail.sendReaction(reaction.info, after: after),
        null => mail.send(widget.card, to, after: after),
      };
      // 날아가는 사이에 실패해도 다 날아간 뒤에 알린다.
      sent.ignore();
      await _takeOff(to);
      await _throw.animateTo(_inFaces);
      final mid = await sent;
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      await _throw.animateTo(1);
      await Future<void>.delayed(_hold);
      if (mounted) closePage(context, mid);
      return;
    } on TooBig {
      if (mounted) showMessage(context, l.tooBig);
    } on ReactionsFull {
      if (mounted) showMessage(context, l.reactionsHeavy);
    } on BadWords {
      if (mounted) showMessage(context, l.badWords);
    } on FormatException {
      if (mounted) showMessage(context, l.cardUnreadable);
    } on Exception {
      if (mounted) showMessage(context, l.saveFailed);
    }
    if (!mounted) return;
    await _throw.animateBack(0);
    if (!mounted) return;
    _shot?.dispose();
    setState(() {
      _shot = null;
      _flight = null;
      _held = null;
      _sending = false;
    });
    _back();
  }

  /// 지금 모습의 사진과 친구 얼굴의 자리를 적어 둔다.
  Future<void> _takeOff(List<Friend> to) async {
    if (reduceMotion(context)) return;
    final people = _people(context);
    // 지금 바뀐 것까지 그려진 다음이어야 사진을 뜰 수 있다.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    RenderBox box(GlobalKey key) =>
        key.currentContext!.findRenderObject()! as RenderBox;
    final page = box(_page), photo = box(_photo), faces = box(_faces);
    final image = (photo as RenderRepaintBoundary).toImageSync(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final row = faces.localToGlobal(Offset.zero, ancestor: page);
    setState(() {
      _shot = image;
      _flight = _Flight(
        size: photo.size,
        start: photo.localToGlobal(
          photo.size.center(Offset.zero),
          ancestor: page,
        ),
        tilt: _tilt,
        // 목록 밖으로 밀려나 보이지 않는 친구에게는 화면 옆으로 날아간다.
        faces: [
          for (final (i, f) in people.indexed)
            if (to.contains(f))
              row +
                  Offset(
                    (_Person.left(i) + _Person.width / 2 - _scroll.offset)
                        .clamp(-40, faces.size.width + 40),
                    _Person.face / 2,
                  ),
        ],
        page: page.size,
      );
    });
  }

  /// 옆으로 끄는 쪽에 따라 살짝 기운다.
  double get _tilt => (-_pull.value.dx * 2).clamp(-.14, .14);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final people = _people(context);
    if (!_ready) {
      // 친구가 한 명뿐이면 고를 것이 없다.
      _ready = true;
      if (people.length == 1) _chosen.add(people.single.uid);
    }
    final later = Center(
      child: BarButton(
        label: widget.reaction == null ? l.sendLater : l.close,
        color: MemoryColors.secondary,
        onTap: _sending ? null : () => Navigator.pop(context),
      ),
    );
    // 던진 뒤에 뒤로 가면 보내지기만 하고 되돌릴 수 없으므로 끝까지 기다린다.
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        body: SafeArea(
          minimum: const EdgeInsets.only(bottom: 16),
          child: people.isEmpty && !_sending
              ? Column(
                  children: [
                    Expanded(child: _nobody(context, l)),
                    later,
                  ],
                )
              // 글씨를 아주 크게 해도 사진을 밀 자리가 남는다.
              : MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.5,
                  child: _stage(l, people, later),
                ),
        ),
      ),
    );
  }

  Widget _nobody(BuildContext context, AppLocalizations l) {
    final alone = FriendsScope.of(context).friends.isEmpty;
    final other = _sharing
        ? const SizedBox(
            height: 44,
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        : BarButton(
            label: l.toOtherApp,
            onTap: _share,
            color: MemoryColors.ink,
          );
    return alone
        ? Notice(
            title: l.friendsEmptyTitle,
            body: l.sendNobodyBody,
            children: [
              PillButton(
                label: l.inviteTitle,
                onTap: () => Navigator.push(
                  context,
                  fadeRoute<void>(const InvitePage()),
                ),
              ),
              const SizedBox(height: 8),
              other,
            ],
          )
        : Notice(title: l.sentToAll, children: [other]);
  }

  static String _names(List<Friend> to) =>
      [for (final f in to) f.shownName].join(', ');

  /// 고르는 화면 위로 던진 사진이 날아가고, 끝나면 '보냈어요'가 나타난다.
  Widget _stage(AppLocalizations l, List<Friend> people, Widget later) {
    final to = [
      for (final f in people)
        if (_chosen.contains(f.uid)) f,
    ];
    return Stack(
      key: _page,
      children: [
        Positioned.fill(child: _choose(l, people, to, later)),
        if ((_shot, _flight) case (final shot?, final flight?))
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _FlightPainter(shot, flight, _throw)),
            ),
          ),
        if (_sending)
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _throw,
              builder: (context, child) => Opacity(
                opacity: ((_throw.value - _inFaces) / (1 - _inFaces)).clamp(
                  0,
                  1,
                ),
                child: child,
              ),
              child: _Sent(
                title: switch (MailScope.of(context).trouble) {
                  null => l.sentDone,
                  PostError.offline => l.willSend,
                  _ => l.willSendRoom,
                },
                names: _names(to),
              ),
            ),
          ),
      ],
    );
  }

  Widget _choose(
    AppLocalizations l,
    List<Friend> people,
    List<Friend> to,
    Widget later,
  ) {
    final names = _names(to);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 18),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              widget.reaction == null ? l.sendTo : l.reactTo(_names(people)),
              style: MemoryText.title,
            ),
          ),
        ),
        SizedBox(
          height: 66 + MediaQuery.textScalerOf(context).scale(20),
          child: ListView.builder(
            key: _faces,
            controller: _scroll,
            itemExtent: _Person.width,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: _Person.margin),
            itemCount: people.length + (widget.reaction == null ? 1 : 0),
            itemBuilder: (context, i) => i == people.length
                ? _OtherApp(busy: _sharing, onTap: _sending ? null : _share)
                : _Person(
                    friend: people[i],
                    chosen: _chosen.contains(people[i].uid),
                    onTap: _sending || widget.reaction != null
                        ? null
                        : () => _toggle(people[i]),
                  ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Listener(
              onPointerDown: (_) => _interrupted = false,
              onPointerCancel: (_) => _interrupted = true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: _sending ? null : (d) => _drag(d, to),
                onPanEnd: _sending ? null : (d) => _dragEnd(d, to),
                child: AnimatedBuilder(
                  animation: Listenable.merge([_pull, _throw]),
                  builder: (context, child) {
                    final screen = MediaQuery.sizeOf(context);
                    return Opacity(
                      // '동작 줄이기'를 켰으면 날아가지 않고 제자리에서 흐려진다.
                      opacity: _flight != null
                          ? 0
                          : (1 - _throw.value / _inFaces).clamp(0, 1),
                      child: Transform.translate(
                        offset: _pull.value.scale(screen.width, screen.height),
                        child: Transform.rotate(angle: _tilt, child: child),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 360),
                        child: AspectRatio(
                          aspectRatio: 260 / 340,
                          child: Semantics(
                            button: true,
                            enabled: to.isNotEmpty,
                            label: l.send,
                            onTap: to.isEmpty ? null : () => _send(to),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: paperShadow(),
                              ),
                              child: RepaintBoundary(
                                key: _photo,
                                child: CardThumb(
                                  card: widget.card,
                                  radius: 28,
                                  drawing: widget.reaction?.drawing,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        AnimatedOpacity(
          opacity: _sending ? 0 : 1,
          duration: const Duration(milliseconds: 150),
          child: Column(
            children: [
              Icon(
                Icons.arrow_upward_rounded,
                size: 34,
                color: to.isEmpty ? MemoryColors.line : MemoryColors.ink,
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    to.isEmpty ? l.sendChoose : l.sendHint,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  to.isEmpty ? '' : l.sendPeople(names, to.length),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MemoryText.caption,
                ),
              ),
              const SizedBox(height: 16),
              later,
            ],
          ),
        ),
      ],
    );
  }
}

/// 던진 사진이 지나가는 길.
class _Flight {
  const _Flight({
    required this.size,
    required this.start,
    required this.tilt,
    required this.faces,
    required this.page,
  });

  final Size size;

  /// 놓은 순간의 자리와 기울기.
  final Offset start;
  final double tilt;

  /// 고른 친구들의 얼굴.
  final List<Offset> faces;
  final Size page;
}

/// Figma F-2의 '보내기'. 놓으면 작아지며 위로 날다가 고른 친구 수만큼 나뉘어
/// 얼굴로 쏙 들어간다.
class _FlightPainter extends CustomPainter {
  _FlightPainter(this.shot, this.flight, this.time) : super(repaint: time);

  final ui.Image shot;
  final _Flight flight;
  final Animation<double> time;

  static const _split = 250.0, _in = 450.0, _end = 600.0;

  @override
  void paint(Canvas canvas, Size size) {
    final ms = time.value * _end;
    final _Flight(:start, :tilt, :faces, :page, size: card) = flight;
    // 얼굴에 닿을 때의 폭은 얼굴보다 조금 작다.
    final small = 44 / card.width;
    final middle = Offset(
      page.width * .485,
      faces.first.dy + (start.dy - faces.first.dy) * .22,
    );
    final angle = glide([(0, tilt), (_split, .07), (_in, 0)], ms);
    final scale = glide([(0, 1), (_split, .49), (_in, small), (_end, 0)], ms);
    if (scale <= 0) return;
    for (final face in ms < _split ? faces.take(1) : faces) {
      canvas
        ..save()
        ..translate(
          glide([(0, start.dx), (_split, middle.dx), (_in, face.dx)], ms),
          glide([(0, start.dy), (_split, middle.dy), (_in, face.dy + 3)], ms),
        )
        ..rotate(angle)
        ..scale(scale);
      final rect = Rect.fromCenter(
        center: Offset.zero,
        width: card.width,
        height: card.height,
      );
      final shape = RRect.fromRectAndRadius(rect, const Radius.circular(28));
      for (final shadow in paperShadow()) {
        canvas.drawRRect(shape.shift(shadow.offset), shadow.toPaint());
      }
      canvas
        ..drawImageRect(
          shot,
          Offset.zero & Size(shot.width * 1, shot.height * 1),
          rect,
          Paint()..filterQuality = FilterQuality.medium,
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_FlightPainter old) =>
      old.shot != shot || old.flight != flight;
}

class _Sent extends StatelessWidget {
  const _Sent({required this.title, required this.names});

  final String title;
  final String names;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 144,
            height: 144,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: MemoryColors.line, width: 2),
            ),
            child: const Icon(Icons.check_rounded, size: 56),
          ),
          const SizedBox(height: 24),
          Text(title, textAlign: TextAlign.center, style: MemoryText.title),
          const SizedBox(height: 6),
          Text(
            names,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, color: MemoryColors.secondary),
          ),
        ],
      ),
    ),
  );
}

/// 친구 줄의 끝. 카카오톡처럼 다른 앱으로 보낸다.
class _OtherApp extends StatelessWidget {
  const _OtherApp({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onTap,
      child: Column(
        children: [
          Container(
            width: _Person.face,
            height: _Person.face,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: MemoryColors.line, width: 1.5),
            ),
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator.adaptive(),
                  )
                : const Icon(Icons.arrow_outward_rounded, size: 24),
          ),
          const SizedBox(height: 8),
          Text(
            AppLocalizations.of(context).otherApp,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: MemoryColors.secondary),
          ),
        ],
      ),
    ),
  );
}

class _Person extends StatelessWidget {
  const _Person({
    required this.friend,
    required this.chosen,
    required this.onTap,
  });

  static const width = 72.0, face = 54.0, margin = 16.0;

  /// 목록에서 [i]번째 사람의 왼쪽 끝.
  static double left(int i) => margin + width * i;

  final Friend friend;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: chosen,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedOpacity(
                  opacity: chosen ? 1 : .45,
                  duration: const Duration(milliseconds: 150),
                  child: Face(
                    name: friend.shownName,
                    uid: friend.uid,
                    photo: friend.photo,
                    size: face,
                  ),
                ),
                if (chosen)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: MemoryColors.alert,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: MemoryColors.background,
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 11,
                        color: MemoryColors.card,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              friend.shownName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                color: chosen ? MemoryColors.ink : MemoryColors.secondary,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../crypto/package.dart' show TooBig;
import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/notice.dart';
import 'invite_page.dart';

/// 받을 사람을 골라 보낸다. 보냈으면 5초 동안 되돌릴 수 있게 알린다.
Future<void> sendCard(BuildContext context, CardInfo card) async {
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  final mail = MailScope.read(context);
  final l = AppLocalizations.of(context);
  final mid = await Navigator.push(
    context,
    fadeRoute<String>(SendPage(card: card)),
  );
  if (mid == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(switch (mail.trouble) {
          null => l.photoSent,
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
  const SendPage({super.key, required this.card});

  final CardInfo card;

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage>
    with SingleTickerProviderStateMixin {
  final _chosen = <String>{};
  bool _ready = false;
  bool _sending = false;

  /// 사진이 올라간 만큼. 1이면 화면 하나만큼이다.
  late final _lift = AnimationController.unbounded(vsync: this);

  @override
  void dispose() {
    _lift.dispose();
    super.dispose();
  }

  /// 아직 이 사진을 보내지 않은 친구. 최근에 주고받은 사람부터.
  List<Friend> _people(BuildContext context) {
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

  void _dragEnd(DragEndDetails d, List<Friend> to) {
    final flick = d.velocity.pixelsPerSecond.dy < -700 && _lift.value > .03;
    if (to.isNotEmpty && (flick || _lift.value > .18)) {
      _send(to);
    } else {
      _back();
    }
  }

  Future<void> _back() => _lift.animateTo(
    0,
    duration: const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
  );

  Future<void> _send(List<Friend> to) async {
    if (_sending || to.isEmpty) return;
    setState(() => _sending = true);
    HapticFeedback.mediumImpact();
    final l = AppLocalizations.of(context);
    try {
      final sent = MailScope.read(context).send(widget.card, to);
      await _lift.animateTo(
        1.1,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeIn,
      );
      final mid = await sent;
      if (mounted) Navigator.pop(context, mid);
      return;
    } on TooBig {
      if (mounted) showMessage(context, l.tooBig);
    } on FormatException {
      if (mounted) showMessage(context, l.cardUnreadable);
    } on Exception {
      if (mounted) showMessage(context, l.saveFailed);
    }
    if (!mounted) return;
    setState(() => _sending = false);
    await _back();
  }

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
        label: l.sendLater,
        color: MemoryColors.secondary,
        onTap: _sending ? null : () => Navigator.pop(context),
      ),
    );
    return Scaffold(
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
                child: _choose(l, people, later),
              ),
      ),
    );
  }

  Widget _nobody(BuildContext context, AppLocalizations l) {
    final alone = FriendsScope.of(context).friends.isEmpty;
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
            ],
          )
        : Notice(title: l.sentToAll);
  }

  Widget _choose(AppLocalizations l, List<Friend> people, Widget later) {
    final to = [
      for (final f in people)
        if (_chosen.contains(f.uid)) f,
    ];
    final names = [for (final f in to) f.shownName].join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 18),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(l.sendTo, style: MemoryText.title),
          ),
        ),
        SizedBox(
          height: 66 + MediaQuery.textScalerOf(context).scale(20),
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: people.length,
            itemBuilder: (context, i) => _Person(
              friend: people[i],
              chosen: _chosen.contains(people[i].uid),
              onTap: _sending ? null : () => _toggle(people[i]),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: _sending
                  ? null
                  : (d) {
                      final screen = MediaQuery.sizeOf(context).height;
                      // 아래로 끌거나 받을 사람이 없으면 조금만 따라온다.
                      final heavy = to.isEmpty || _lift.value < 0;
                      _lift.value -= d.delta.dy / screen * (heavy ? 0.25 : 1);
                    },
              onVerticalDragEnd: _sending ? null : (d) => _dragEnd(d, to),
              onVerticalDragCancel: _sending ? null : _back,
              child: AnimatedBuilder(
                animation: _lift,
                builder: (context, child) => Transform.translate(
                  offset: Offset(
                    0,
                    -_lift.value * MediaQuery.sizeOf(context).height,
                  ),
                  child: child,
                ),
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
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x1F000000),
                                  blurRadius: 32,
                                  offset: Offset(0, 14),
                                ),
                              ],
                            ),
                            child: CardThumb(card: widget.card, radius: 28),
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
            ],
          ),
        ),
        later,
      ],
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    required this.friend,
    required this.chosen,
    required this.onTap,
  });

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
        width: 72,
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

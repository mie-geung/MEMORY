import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show showCupertinoModalPopup;
import 'package:flutter/cupertino.dart' as cupertino;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../state/push.dart';
import '../theme/memory_colors.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/film_strip.dart';
import '../widgets/notice.dart';
import '../widgets/people.dart';
import '../widgets/photo_source.dart';
import 'editor_page.dart';
import 'main_page.dart';
import 'send_page.dart';
import 'settings_page.dart';
import 'viewer_page.dart';

const _smallestPhoto = 150.0;

/// 사진을 골라 새 카드를 꾸민다. 고르지 않고 돌아왔으면 false.
Future<bool> createCard(BuildContext context) async {
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  final library = LibraryScope.read(context);
  final l = AppLocalizations.of(context);
  final path = await pickPhoto(context);
  if (path == null || !context.mounted) return false;
  final PhotoCard card;
  try {
    card = await library.newCard(path);
  } on Exception {
    if (context.mounted) showMessage(context, l.photoFailed);
    return false;
  } finally {
    // 꾸미는 도중 앱이 꺼져도 원본이 남지 않게 옮기자마자 지운다.
    await discardPicked(path);
  }
  if (!context.mounted) return false;
  await _decorate(context, card);
  return true;
}

/// 꾸미고, 다 꾸몄으면 이어서 보낸다.
Future<void> _decorate(BuildContext context, PhotoCard card) async {
  final finished = await Navigator.push(
    context,
    fadeRoute<bool>(EditorPage(card: card)),
  );
  if (finished == true && context.mounted) await sendCard(context, card.info);
}

/// 메인. 가장 최근 사진 하나를 크게, 나머지는 아래에 작게.
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.mine,
    required this.onMine,
    required this.onCreate,
  });

  /// 내 사진을 보여 주는지. 아니면 받은 사진이다.
  final bool mine;
  final ValueChanged<bool> onMine;
  final VoidCallback onCreate;

  Future<void> _open(BuildContext context, CardInfo info) async {
    // 아래쪽 안내가 다음 화면의 도구를 가리지 않게 먼저 치운다.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    if (!info.isDraft) {
      await Navigator.push(
        context,
        fadeRoute<void>(ViewerPage(cardId: info.id)),
      );
      return;
    }
    final card = await LibraryScope.read(context).open(info.id);
    if (!context.mounted) return;
    if (card == null) {
      return showMessage(context, AppLocalizations.of(context).cardUnreadable);
    }
    await _decorate(context, card);
  }

  Future<void> _menu(BuildContext context, CardInfo info) async {
    final library = LibraryScope.read(context);
    final mail = MailScope.read(context);
    final l = AppLocalizations.of(context);
    final delete = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (context) => cupertino.CupertinoActionSheet(
        actions: [
          cupertino.CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.delete),
          ),
        ],
        cancelButton: cupertino.CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
      ),
    );
    if (delete != true) return;
    final undo = await library.delete(info);
    if (!context.mounted) return mail.finishDelete(info);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    Future<bool> bringBack() async {
      try {
        await undo();
      } on Exception catch (e) {
        debugPrint('undo failed: ${e.runtimeType}');
        return false;
      }
      // 보내다 만 것이면 이어서 보낸다.
      await mail.wake();
      return true;
    }

    // 되돌리지 못했으면 그렇다고 알리고 다시 누를 수 있게 한다.
    var text = l.deleted;
    while (true) {
      Future<bool>? undone;
      final bar = messenger.showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: l.undo,
            onPressed: () => undone = bringBack(),
          ),
        ),
      );
      await bar.closed;
      if (undone == null || await undone!) break;
      text = l.undoFailed;
    }
    await mail.finishDelete(info);
  }

  Future<void> _refresh(BuildContext context) async {
    try {
      await MailScope.read(context).sync();
    } on PostError catch (e) {
      if (!context.mounted) return;
      showMessage(context, errorText(AppLocalizations.of(context), e));
    } on Exception {
      if (!context.mounted) return;
      showMessage(context, AppLocalizations.of(context).receiveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final library = LibraryScope.of(context);
    final cards = mine ? library.mine : library.received;
    return LayoutBuilder(
      builder: (context, box) => RefreshIndicator.adaptive(
        color: MemoryColors.ink,
        onRefresh: () => _refresh(context),
        child: library.cards.isEmpty
            ? _fill(
                box,
                Stack(
                  children: [
                    _Empty(onPick: onCreate),
                    const Positioned(top: 8, right: 14, child: _MyFace()),
                  ],
                ),
              )
            : cards.isEmpty
            ? _fill(
                box,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(context, l, library),
                    Expanded(
                      child: mine
                          ? _Empty(onPick: onCreate)
                          : Notice(
                              title: l.receivedEmptyTitle,
                              body: l.receivedEmptyBody,
                            ),
                    ),
                  ],
                ),
                bottom: navSpace(context),
              )
            : _grid(context, box, l, library, cards),
      ),
    );
  }

  /// 내용이 짧아도 당겨서 새로 받을 수 있게 화면을 채운다.
  Widget _fill(BoxConstraints box, Widget child, {double bottom = 0}) =>
      SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Container(
          height: box.maxHeight,
          padding: EdgeInsets.only(bottom: bottom),
          child: child,
        ),
      );

  Widget _header(BuildContext context, AppLocalizations l, Library library) {
    final locale = Localizations.localeOf(context).toString();
    Widget title(String text, {required bool forMine, bool dot = false}) =>
        Semantics(
          button: true,
          selected: mine == forMine,
          label: dot ? '$text, ${forMine ? l.newReaction : l.newPhoto}' : null,
          excludeSemantics: dot,
          onTap: dot ? () => onMine(forMine) : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onMine(forMine),
            child: Padding(
              padding: const EdgeInsets.only(top: 2, right: 14, bottom: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: mine == forMine
                          ? MemoryColors.ink
                          : MemoryColors.faint,
                    ),
                  ),
                  if (dot)
                    const Padding(
                      padding: EdgeInsets.only(left: 3, top: 6),
                      child: _Dot(),
                    ),
                ],
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DateFormat.MMMMEEEEd(locale).format(DateTime.now()),
                  style: const TextStyle(
                    fontSize: 13,
                    color: MemoryColors.secondary,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      title(
                        l.received,
                        forMine: false,
                        dot: mine && library.received.any(library.hasNews),
                      ),
                      title(
                        l.mine,
                        forMine: true,
                        dot: !mine && library.mine.any(library.hasNews),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const _MyFace(),
        ],
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    BoxConstraints box,
    AppLocalizations l,
    Library library,
    List<CardInfo> all,
  ) {
    final locale = Localizations.localeOf(context).toString();
    final trouble = MailScope.of(context).trouble;
    final rest = all.skip(1).toList();
    String date(CardInfo card) =>
        DateFormat.MMMd(locale).format(card.createdAt);

    /// 끝나지 않은 일. 작은 사진에도 적는다.
    Widget? status(CardInfo card) {
      if (card.isDraft) return _Badge(l.draftBadge);
      final sent = sentOf([
        ...library.deliveriesOf(card.id),
        for (final r in library.reactionsOf(card.id))
          if (r.state case final state?)
            (uid: r.peer, state: state, seenAt: null),
      ]);
      if (sent.failed.isNotEmpty) return _Badge(l.notDelivered, alert: true);
      if (sent.waiting.isEmpty) return null;
      return _Badge(switch (trouble) {
        null => l.sending,
        PostError.offline => l.sendWhenOnline,
        _ => l.sendWhenRoom,
      });
    }

    String? people(CardInfo card) {
      if (card.from case final uid?) return nameOf(context, uid);
      final sent = sentOf(library.deliveriesOf(card.id)).all;
      return switch (sent.length) {
        0 => null,
        1 => l.toOne(nameOf(context, sent.first)),
        final n => l.toMany(nameOf(context, sent.first), n - 1),
      };
    }

    Widget tile(CardInfo card, double radius, {bool large = false}) {
      final who = people(card);
      final news = library.hasNews(card);
      final badge =
          status(card) ??
          (large && who != null
              ? _Badge(
                  who,
                  when: card.isReceived
                      ? whenOf(context, card.createdAt)
                      : null,
                  dot: news,
                )
              : news
              ? const _Dot()
              : null);
      return Semantics(
        button: true,
        label: [
          ?who,
          date(card),
          if (card.isNew) l.newPhoto else if (news) l.newReaction,
        ].join(', '),
        child: GestureDetector(
          onTap: () => _open(context, card),
          onLongPress: () => _menu(context, card),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CardThumb(
                key: ValueKey(card.id),
                card: card,
                radius: radius,
                blurred: library.isVeiled(card),
              ),
              if (badge != null)
                Positioned(
                  left: radius / 2,
                  top: radius / 2,
                  right: radius / 2,
                  child: Align(alignment: Alignment.topLeft, child: badge),
                ),
            ],
          ),
        ),
      );
    }

    final header = _header(context, l, library);
    final recent = [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l.recent,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            Text(
              '${rest.length}',
              style: const TextStyle(
                fontSize: 15,
                color: MemoryColors.secondary,
              ),
            ),
          ],
        ),
      ),
      FilmStrip(
        // 받은 사진과 내 사진은 저마다 넘기던 자리를 기억하지 않고 처음부터 본다.
        key: ValueKey(mine),
        count: rest.length,
        itemBuilder: (context, i) => tile(rest[i], 20),
        labelOf: (i) => [?people(rest[i]), date(rest[i])].join(' · '),
      ),
    ];

    final below = navSpace(context);
    final photoHeight = (box.maxWidth - 40) * 410 / 353;
    final photo = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: SizedBox(
        width: double.infinity,
        height: photoHeight,
        child: tile(all.first, 28, large: true),
      ),
    );
    if (rest.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: below),
        children: [header, photo],
      );
    }
    // 첫 화면에서 '최근' 줄이 아래 메뉴에 가리지 않게 큰 사진이 남는 자리에 맞춘다.
    // 글씨가 아주 커서 자리가 모자라면 화면이 아래로 넘어간다.
    final texts = MediaQuery.textScalerOf(context).scale(80) * 1.5;
    final needed = texts + FilmStrip.itemSize.height + 76 + _smallestPhoto;
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: below),
      child: SizedBox(
        height: math.max(box.maxHeight - below, needed),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Flexible(child: photo),
            ...recent,
          ],
        ),
      ),
    );
  }
}

/// 새로 온 것이 있다는 빨간 점.
class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: const BoxDecoration(
      color: MemoryColors.alert,
      shape: BoxShape.circle,
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {this.when, this.dot = false, this.alert = false});

  final String text;

  /// 이름 뒤에 흐리게 적는 때.
  final String? when;
  final bool dot;
  final bool alert;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      color: Color(0xE6FFFFFF),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot)
          const Padding(padding: EdgeInsets.only(right: 6), child: _Dot()),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: text,
              children: [
                if (when case final time?)
                  TextSpan(
                    text: ' · $time',
                    style: const TextStyle(
                      fontWeight: FontWeight.w400,
                      color: Color(0xFF6B6B6F),
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: alert ? MemoryColors.alertText : MemoryColors.ink,
            ),
          ),
        ),
      ],
    ),
  );
}

/// 내 얼굴. 누르면 설정이 열린다.
class _MyFace extends StatelessWidget {
  const _MyFace();

  @override
  Widget build(BuildContext context) {
    final friends = FriendsScope.of(context);
    final me = friends.me;
    if (me == null || !friends.ready) return const SizedBox();
    return Semantics(
      button: true,
      label: AppLocalizations.of(context).settings,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          final push = PushScope.read(context);
          ScaffoldMessenger.of(context).removeCurrentSnackBar();
          Navigator.push(context, fadeRoute<void>(SettingsPage(push: push)));
        },
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Face(
            name: me.name,
            uid: friends.office.me.uid,
            photo: me.photo,
            size: 36,
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Notice(
      title: l.emptyTitle,
      body: l.emptyBody,
      children: [PillButton(label: l.pickPhoto, onTap: onPick)],
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show showCupertinoModalPopup;
import 'package:flutter/cupertino.dart' as cupertino;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../state/library.dart';
import '../theme/memory_colors.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/film_strip.dart';
import '../widgets/photo_source.dart';
import 'editor_page.dart';
import 'viewer_page.dart';

const _buttonSize = 56.0;
const _smallestPhoto = 150.0;

/// 메인. 가장 최근 사진 하나를 크게, 나머지는 아래에 작게.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  Future<void> _create(BuildContext context) async {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final library = LibraryScope.read(context);
    final l = AppLocalizations.of(context);
    final path = await pickPhoto(context);
    if (path == null || !context.mounted) return;
    final PhotoCard card;
    try {
      card = await library.newCard(path);
    } on Exception {
      if (context.mounted) showMessage(context, l.photoFailed);
      return;
    } finally {
      // 꾸미는 도중 앱이 꺼져도 원본이 남지 않게 옮기자마자 지운다.
      await discardPicked(path);
    }
    if (!context.mounted) return;
    await Navigator.push(context, fadeRoute<void>(EditorPage(card: card)));
  }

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
    await Navigator.push(context, fadeRoute<void>(EditorPage(card: card)));
  }

  Future<void> _menu(BuildContext context, CardInfo info) async {
    final library = LibraryScope.read(context);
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
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l.deleted),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(label: l.undo, onPressed: undo),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final cards = LibraryScope.of(context).cards;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: cards.isEmpty
            ? _Empty(onPick: () => _create(context))
            : _grid(context, l, cards),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: cards.isEmpty
          ? null
          : Semantics(
              button: true,
              label: l.pickPhoto,
              child: GestureDetector(
                onTap: () => _create(context),
                child: Container(
                  width: _buttonSize,
                  height: _buttonSize,
                  decoration: const BoxDecoration(
                    color: MemoryColors.ink,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x24000000),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.add, color: MemoryColors.card),
                ),
              ),
            ),
    );
  }

  Widget _grid(BuildContext context, AppLocalizations l, List<CardInfo> all) {
    final locale = Localizations.localeOf(context).toString();
    final rest = all.skip(1).toList();
    Widget tile(CardInfo card, double radius) => Semantics(
      button: true,
      label: DateFormat.MMMd(locale).format(card.createdAt),
      child: GestureDetector(
        onTap: () => _open(context, card),
        onLongPress: () => _menu(context, card),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CardThumb(key: ValueKey(card.id), card: card, radius: radius),
            if (card.isDraft)
              Positioned(
                left: radius / 2,
                top: radius / 2,
                child: _Badge(l.draftBadge),
              ),
          ],
        ),
      ),
    );

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            DateFormat.MMMMEEEEd(locale).format(DateTime.now()),
            style: const TextStyle(fontSize: 13, color: MemoryColors.secondary),
          ),
          const SizedBox(height: 2),
          Text(
            l.homeTitle,
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
            ),
          ),
        ],
      ),
    );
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
        count: rest.length,
        itemBuilder: (context, i) => tile(rest[i], 20),
        labelOf: (i) => DateFormat.MMMd(locale).format(rest[i].createdAt),
      ),
    ];

    // + 단추와 그 위 틈까지의 자리.
    final below =
        _buttonSize +
        kFloatingActionButtonMargin +
        MediaQuery.viewPaddingOf(context).bottom +
        12;
    return LayoutBuilder(
      builder: (context, box) {
        final photoHeight = (box.maxWidth - 40) * 410 / 353;
        final photo = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: SizedBox(
            width: double.infinity,
            height: photoHeight,
            child: tile(all.first, 28),
          ),
        );
        if (rest.isEmpty) {
          return ListView(
            padding: EdgeInsets.only(bottom: below),
            children: [header, photo],
          );
        }
        // 첫 화면에서 '최근' 줄이 + 단추에 가리지 않게 큰 사진이 남는 자리에 맞춘다.
        // 글씨가 아주 커서 자리가 모자라면 화면이 아래로 넘어간다.
        final texts = MediaQuery.textScalerOf(context).scale(80) * 1.5;
        final needed = texts + FilmStrip.itemSize.height + 76 + _smallestPhoto;
        return SingleChildScrollView(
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
      },
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      color: Color(0xE6FFFFFF),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l.emptyTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l.emptyBody,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                color: MemoryColors.secondary,
              ),
            ),
            const SizedBox(height: 32),
            PillButton(label: l.pickPhoto, onTap: onPick),
          ],
        ),
      ),
    );
  }
}

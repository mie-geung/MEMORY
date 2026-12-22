import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/notice.dart';
import 'invite_page.dart';
import 'main_page.dart';

/// 친구 목록.
class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  @override
  void initState() {
    super.initState();
    _sync(quiet: true);
  }

  Future<void> _sync({bool quiet = false}) async {
    try {
      await MailScope.read(context).sync();
    } on PostError catch (e) {
      if (!quiet && mounted) {
        showMessage(context, errorText(AppLocalizations.of(context), e));
      }
    } on Exception {
      if (!quiet && mounted) {
        showMessage(context, AppLocalizations.of(context).receiveFailed);
      }
    }
  }

  void _invite() =>
      Navigator.push(context, fadeRoute<void>(const InvitePage()));

  Future<void> _menu(Friend friend) async {
    final l = AppLocalizations.of(context);
    final friends = FriendsScope.read(context);
    CupertinoActionSheetAction action(
      String label,
      Future<void> Function() run, {
      bool red = false,
    }) => CupertinoActionSheetAction(
      isDestructiveAction: red,
      onPressed: () => Navigator.pop(context, run),
      child: Text(label),
    );
    final run = await showCupertinoModalPopup<Future<void> Function()>(
      context: context,
      builder: (_) => CupertinoActionSheet(
        title: Text(friend.shownName),
        actions: [
          action(l.rename, () => _rename(friend)),
          action(
            l.unfriend,
            () => _confirm(
              l.unfriendAsk(friend.shownName),
              l.unfriendAskBody,
              l.unfriend,
              () => friends.unfriend(friend),
            ),
            red: true,
          ),
          action(
            l.block,
            () => _confirm(
              l.blockAsk(friend.shownName),
              l.blockAskBody,
              l.block,
              () => friends.block(friend),
            ),
            red: true,
          ),
        ],
        cancelButton: action(l.cancel, () async {}),
      ),
    );
    if (mounted) await run?.call();
  }

  Future<void> _confirm(
    String title,
    String body,
    String label,
    Future<void> Function() run,
  ) async {
    final l = AppLocalizations.of(context);
    final yes = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await run();
    } on PostError catch (e) {
      if (mounted) showMessage(context, errorText(l, e));
    }
  }

  Future<void> _rename(Friend friend) async {
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(friend),
    );
    if (name != null && mounted) {
      await FriendsScope.read(context).rename(friend, name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final friends = FriendsScope.of(context).friends;
    if (friends.isEmpty) {
      return Notice(
        title: l.friendsEmptyTitle,
        body: l.friendsEmptyBody,
        children: [PillButton(label: l.inviteTitle, onTap: _invite)],
      );
    }
    final locale = Localizations.localeOf(context).toString();
    return RefreshIndicator.adaptive(
      color: MemoryColors.ink,
      onRefresh: _sync,
      child: ListView(
        padding: EdgeInsets.only(bottom: navSpace(context)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 0, 16),
            child: Row(
              children: [
                Expanded(
                  // 글씨가 아주 커도 제목이 낱말 가운데서 끊기지 않는다.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l.friends,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                ),
                BarButton(
                  label: l.invite,
                  onTap: _invite,
                  color: MemoryColors.ink,
                  strong: true,
                ),
              ],
            ),
          ),
          for (final friend in friends)
            Semantics(
              button: true,
              child: GestureDetector(
                key: ValueKey(friend.uid),
                behavior: HitTestBehavior.opaque,
                onTap: () => _menu(friend),
                onLongPress: () => _menu(friend),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Face(
                        name: friend.shownName,
                        uid: friend.uid,
                        photo: friend.photo,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              friend.shownName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              switch (friend.lastAt) {
                                final at? => DateFormat.MMMd(locale).format(at),
                                null => l.neverSent,
                              },
                              style: const TextStyle(
                                fontSize: 13,
                                color: MemoryColors.secondary,
                              ),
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
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog(this.friend);

  final Friend friend;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _text = TextEditingController(text: widget.friend.shownName);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return CupertinoAlertDialog(
      title: Text(l.rename),
      content: Column(
        children: [
          Text(l.renameBody),
          const SizedBox(height: 12),
          CupertinoTextField(
            controller: _text,
            autofocus: true,
            maxLength: maxNameLength,
            placeholder: widget.friend.name,
            clearButtonMode: OverlayVisibilityMode.editing,
            onSubmitted: (text) => Navigator.pop(context, text),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(context, _text.text),
          child: Text(l.done),
        ),
      ],
    );
  }
}

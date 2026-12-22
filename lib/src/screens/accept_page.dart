import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/notice.dart';

/// 받은 초대. 누구인지 보여 주고, 누르면 친구가 된다.
class AcceptPage extends StatefulWidget {
  const AcceptPage({super.key, required this.link, this.owner});

  final InviteLink link;

  /// 초대한 사람이 이 사람이어야 한다. 사진과 함께 온 초대를 열 때 준다.
  final String? owner;

  @override
  State<AcceptPage> createState() => _AcceptPageState();
}

class _AcceptPageState extends State<AcceptPage> {
  Invitation? _invitation;
  PostError? _error;
  bool _busy = false;

  /// 누른 뒤에 연결이 끊겼다. 연결되면 앱이 알아서 이어서 한다.
  bool _later = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() => _error = null);
    try {
      final invitation = await FriendsScope.read(context).read(widget.link);
      if (widget.owner case final owner? when owner != invitation.owner) {
        throw const PostError(Friends.brokenInvite);
      }
      if (mounted) setState(() => _invitation = invitation);
    } on PostError catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _accept(Invitation invitation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FriendsScope.read(context).accept(invitation);
      if (!mounted) return;
      showMessage(
        context,
        AppLocalizations.of(context).friendNow(invitation.intro.name),
      );
      closePage(context);
    } on PostError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _later = e.canRetry;
        _error = e;
      });
    }
  }

  Future<void> _unblock(String uid) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FriendsScope.read(context).unblock(uid);
      await _read();
    } on PostError catch (e) {
      if (mounted) {
        showMessage(context, errorText(AppLocalizations.of(context), e));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: switch ((_error, _invitation)) {
          (final error?, _) => _problem(l, error),
          (_, final invitation?) => _ask(l, invitation),
          _ => const Center(child: CircularProgressIndicator.adaptive()),
        },
      ),
    );
  }

  Widget _ask(AppLocalizations l, Invitation invitation) => Notice(
    top: Face(
      name: invitation.intro.name,
      uid: invitation.owner,
      photo: invitation.intro.photo,
      size: 120,
    ),
    title: l.friendAsk(invitation.intro.name),
    children: [
      PillButton(
        label: l.accept,
        onTap: _busy ? null : () => _accept(invitation),
      ),
      const SizedBox(height: 8),
      _close(l.notNow),
    ],
  );

  Widget _problem(AppLocalizations l, PostError error) {
    final (title, body) = switch (error.code) {
      _ when _later => (l.offlineTitle, l.acceptLater),
      'ended' || 'not_found' => (l.inviteEnded, l.inviteEndedBody),
      'own_invite' => (l.inviteOwn, l.inviteOwnBody),
      'already_friends' => (l.inviteFriends, null),
      'you_blocked' => (l.inviteBlocked, l.inviteBlockedBody),
      Friends.brokenInvite ||
      'bad_request' => (l.inviteBroken, l.inviteBrokenBody),
      _ => (l.offlineTitle, errorText(l, error)),
    };
    final retry = error.canRetry && !_later;
    return Notice(
      title: title,
      body: body,
      children: [
        if (retry) ...[
          PillButton(label: l.retry, onTap: _read),
          const SizedBox(height: 8),
          _close(l.notNow),
        ] else if (error.uid ?? _blocked(error) case final uid?) ...[
          PillButton(
            label: l.unblock,
            onTap: _busy ? null : () => _unblock(uid),
          ),
          const SizedBox(height: 8),
          _close(l.notNow),
        ] else
          PillButton(label: l.close, onTap: () => Navigator.pop(context)),
      ],
    );
  }

  /// 이 휴대폰의 기록에는 없지만 서버에는 차단으로 남아 있던 사람.
  String? _blocked(PostError error) =>
      error.code == 'you_blocked' ? _invitation?.owner : null;

  Widget _close(String label) => BarButton(
    label: label,
    onTap: () => Navigator.pop(context),
    color: MemoryColors.secondary,
  );
}

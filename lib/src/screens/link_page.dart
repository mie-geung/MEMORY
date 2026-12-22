import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/card_link.dart';
import '../models/friend.dart';
import '../models/memory_link.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/links.dart';
import '../state/mail.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import 'accept_page.dart';
import 'viewer_page.dart';

/// 링크에 맞는 화면. 초대면 누구인지 묻고, 사진이면 바로 보여 준다.
Widget pageOf(MemoryLink link) => switch (link) {
  final CardLink card => LinkPage(link: card),
  _ => AcceptPage(link: link as InviteLink),
};

/// 링크로 받은 사진. 친구가 되기 전에는 여기서만 보이고 모음에 남지 않는다.
class LinkPage extends StatefulWidget {
  const LinkPage({super.key, required this.link});

  final CardLink link;

  @override
  State<LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends State<LinkPage> {
  LinkedCard? _guest;
  PostError? _error;
  bool _busy = false;

  /// 모르는 사람이 보냈을 수 있어서 늘 가려 두고 묻는다.
  bool _covered = true;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Links get _links => MailScope.read(context).links;

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final (:cardId, :guest) = await _links.open(widget.link);
      if (!mounted) return;
      if (cardId != null) return _view(cardId);
      setState(() => _guest = guest);
    } on PostError catch (e) {
      if (mounted) setState(() => _error = e);
    } on Exception catch (e) {
      debugPrint('link not opened: ${e.runtimeType}');
      if (mounted) setState(() => _error = const PostError('not_saved'));
    }
  }

  /// 모음에 있는 사진으로 바꿔 보여 준다.
  void _view(String cardId) {
    final route = ModalRoute.of(context)!;
    if (!route.isActive) return;
    Navigator.replace(
      context,
      oldRoute: route,
      newRoute: fadeRoute<void>(ViewerPage(cardId: cardId)),
    );
  }

  Future<void> _accept(LinkedCard guest) async {
    if (_busy) return;
    _busy = true;
    final friends = FriendsScope.read(context);
    final from = guest.card.from!;
    try {
      await Navigator.push(
        context,
        fadeRoute<void>(AcceptPage(link: guest.invite!, owner: from)),
      );
      if (friends.find(from)?.state != FriendState.friend || !mounted) return;
      final cardId = await _links.adopt(guest, seen: true);
      if (mounted) _view(cardId);
    } on Exception catch (e) {
      debugPrint('link not kept: ${e.runtimeType}');
      if (mounted) {
        showMessage(context, AppLocalizations.of(context).saveFailed);
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: switch ((_error, _guest)) {
        (final error?, _) => SafeArea(child: _problem(l, error)),
        (_, final guest?) => CardView(
          card: guest.card,
          cover: _covered
              ? guest.card.sensitive
                    ? Cover.sensitive
                    : Cover.first
              : null,
          onUncover: () => setState(() => _covered = false),
          guest: (
            name: guest.name,
            caption: l.linkFrom(guest.name),
            onAccept: guest.invite == null ? null : () => _accept(guest),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator.adaptive()),
      },
    );
  }

  Widget _problem(AppLocalizations l, PostError error) {
    final (title, body) = switch (error.code) {
      'ended' || 'not_found' => (l.linkGone, l.linkGoneBody),
      Links.broken || 'bad_request' => (l.linkBroken, l.linkBrokenBody),
      Links.newer => (l.linkNewer, l.linkNewerBody),
      'you_blocked' => (l.linkBlocked, null),
      'not_saved' => (l.saveFailed, null),
      _ => (l.offlineTitle, errorText(l, error)),
    };
    return Notice(
      title: title,
      body: body,
      children: [
        if (error.canRetry) ...[
          PillButton(label: l.retry, onTap: _open),
          const SizedBox(height: 8),
          BarButton(
            label: l.close,
            onTap: () => Navigator.pop(context),
            color: MemoryColors.secondary,
          ),
        ] else
          PillButton(label: l.close, onTap: () => Navigator.pop(context)),
      ],
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../models/memory_link.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import 'link_page.dart';
import 'scan_page.dart';

/// 내 QR과 초대 링크. 열려 있는 동안 친구가 찍었는지 몇 초마다 본다.
class InvitePage extends StatefulWidget {
  const InvitePage({super.key});

  @override
  State<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<InvitePage> {
  late final Friends _friends = FriendsScope.read(context);
  Invite? _invite;
  PostError? _error;
  bool _sent = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _invite = null;
      _error = null;
    });
    try {
      final invite = await _friends.invite();
      if (mounted) setState(() => _invite = invite);
    } on PostError catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _check() async {
    final invite = _invite;
    if (invite == null || ModalRoute.of(context)?.isCurrent != true) return;
    try {
      await _friends.sync();
    } on PostError {
      return; // 다음 번에 다시 본다.
    }
    final friend = _friends.joinedBy(invite.link.id);
    if (friend == null || !mounted || _invite != invite) return;
    // 확인이 늦어져 두 번이 겹쳐 돌아와도 한 번만 닫는다.
    if (_timer?.isActive != true) return;
    _timer?.cancel();
    showMessage(
      context,
      AppLocalizations.of(context).friendNow(friend.shownName),
    );
    closePage(context);
  }

  Future<void> _share(Invite invite) async {
    final l = AppLocalizations.of(context);
    final box = context.findRenderObject()! as RenderBox;
    // 보내고 나서 앱이 꺼져도 같은 초대를 다른 사람에게 또 주지 않는다.
    await _friends.setShared(invite, shared: true);
    final result = await SharePlus.instance.share(
      ShareParams(
        text: l.shareText('${invite.link.on(_friends.server)}'),
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    if (result.status == ShareResultStatus.dismissed) {
      await _friends.setShared(invite, shared: false);
      return;
    }
    if (!mounted) return;
    _sent = true;
    await _load();
  }

  Future<void> _scan() async {
    final link = await Navigator.push(
      context,
      fadeRoute<MemoryLink>(const ScanPage()),
    );
    if (link == null || !mounted) return;
    final navigator = Navigator.of(context);
    final accept = fadeRoute<void>(pageOf(link));
    if (ModalRoute.of(context)!.isCurrent) {
      await navigator.pushReplacement(accept);
    } else {
      closePage(context);
      await navigator.push(accept);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final invite = _invite;
    final error = _error;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BarButton(
              label: l.close,
              onTap: () => Navigator.pop(context),
              color: MemoryColors.ink,
            ),
            Expanded(
              child: Notice(
                title: l.inviteTitle,
                body: l.inviteBody,
                children: [
                  Container(
                    width: 261,
                    height: 261,
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: MemoryColors.card,
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: switch (invite) {
                      final invite? => QrImageView(
                        data: '${invite.link.on(_friends.server)}',
                        padding: EdgeInsets.zero,
                        semanticsLabel: l.qrLabel,
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: MemoryColors.ink,
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: MemoryColors.ink,
                        ),
                      ),
                      null when error != null => Center(
                        child: Text(
                          errorText(l, error),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: MemoryColors.secondary),
                        ),
                      ),
                      null => const Center(
                        child: CircularProgressIndicator.adaptive(),
                      ),
                    },
                  ),
                  const SizedBox(height: 18),
                  Text(
                    _sent ? l.inviteAgain : l.inviteLimit,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      color: MemoryColors.secondary,
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (error == null)
                    PillButton(
                      label: l.sendLink,
                      onTap: invite == null ? null : () => _share(invite),
                    )
                  else
                    PillButton(label: l.retry, onTap: _load),
                  const SizedBox(height: 8),
                  BarButton(
                    label: l.scanQr,
                    onTap: _scan,
                    color: MemoryColors.ink,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../config.dart';
import '../l10n/app_localizations.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../state/report.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import '../widgets/white_list.dart';

/// 받은 사진이나 반응을 신고한다. 보내고 나면 이 휴대폰에서 지우고, 차단할지 묻는다.
class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.card,
    required this.original,
    required this.from,
    required this.name,
    this.reaction,
    this.guest = false,
    this.reportKey = Config.reportKey,
  });

  /// 화면에 보이던 그대로. 반응이면 원래 사진 위에 겹친 것이다.
  final PhotoCard card;

  /// 모음에 있는 원래 사진.
  final CardInfo original;

  /// 보낸 사람.
  final String from;
  final String name;

  /// 신고하는 것이 반응이면 그 반응.
  final Reaction? reaction;

  /// 링크로 열어 모음에 없는 사진.
  final bool guest;
  final String reportKey;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  ReportReason? _reason;
  bool _agreed = false;
  bool _busy = false;
  bool _done = false;

  Future<void> _send() async {
    if (_busy) return;
    setState(() => _busy = true);
    final l = AppLocalizations.of(context);
    final library = LibraryScope.read(context);
    final mail = MailScope.read(context);
    String? problem;
    try {
      await sendReport(
        FriendsScope.read(context).office,
        library.files,
        widget.card,
        from: widget.from,
        name: widget.name,
        at: widget.reaction?.at ?? widget.original.createdAt,
        reason: _reason!,
        key: widget.reportKey,
      );
      if (widget.reaction case final reaction?) {
        await library.deleteReaction(reaction.id);
      } else if (!widget.guest) {
        await library.delete(widget.original);
        await mail.finishDelete(widget.original);
      }
    } on NoReports {
      problem = l.noReports;
    } on PostError catch (e) {
      problem = e.code == 'too_many' ? l.tooManyReports : errorText(l, e);
    } on Exception catch (e) {
      debugPrint('report failed: ${e.runtimeType}');
      problem = l.tryLater;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = problem == null;
    });
    if (problem != null) showMessage(context, problem);
  }

  /// 신고한 사진을 보던 화면은 이제 볼 것이 없다.
  void _close() => Navigator.popUntil(context, (route) => route.isFirst);

  Future<void> _block(Friend friend) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FriendsScope.read(context).block(friend);
      if (mounted) _close();
    } on PostError catch (e) {
      if (!mounted) return;
      showMessage(context, errorText(AppLocalizations.of(context), e));
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _done ? _after(l) : _ask(l);
  }

  Widget _after(AppLocalizations l) {
    final friend = FriendsScope.of(context).find(widget.from);
    final canBlock = friend?.state == FriendState.friend;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Notice(
            title: l.reported,
            body: widget.guest
                ? l.reportedGuestBody
                : canBlock
                ? l.reportedAsk
                : l.reportedBody,
            children: [
              if (canBlock) ...[
                PillButton(
                  label: l.block,
                  onTap: _busy ? null : () => _block(friend!),
                ),
                const SizedBox(height: 8),
                BarButton(
                  label: l.noBlock,
                  color: MemoryColors.secondary,
                  onTap: _busy ? null : _close,
                ),
              ] else
                PillButton(label: l.close, onTap: _close),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ask(AppLocalizations l) => SheetPage(
    title: l.reportTitle,
    close: l.close,
    canClose: !_busy,
    children: [
      WhiteList(
        children: [
          for (final reason in ReportReason.values)
            WhiteRow(
              label: switch (reason) {
                ReportReason.abuse => l.reportAbuse,
                ReportReason.sexual => l.reportSexual,
                ReportReason.danger => l.reportDanger,
                ReportReason.spam => l.reportSpam,
                ReportReason.other => l.reportOther,
              },
              selected: _reason == reason,
              end: _reason == reason ? const Icon(Icons.check, size: 20) : null,
              onTap: () => setState(() => _reason = reason),
            ),
        ],
      ),
      SmallNote(l.reportBody),
      MergeSemantics(
        child: Semantics(
          enabled: true,
          checked: _agreed,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _agreed = !_agreed),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
              child: Row(
                children: [
                  Icon(
                    _agreed ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: 24,
                    color: _agreed ? MemoryColors.ink : MemoryColors.faint,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l.reportAgree,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      PillButton(
        label: _busy ? l.reporting : l.report,
        onTap: _reason == null || !_agreed || _busy ? null : _send,
      ),
    ],
  );
}

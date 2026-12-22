import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../state/push.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/notice.dart';

/// 첫 친구가 생겼을 때 한 번만, 무엇을 알려 주는지 먼저 보여 주고 권한을 묻는다.
class NotifyPage extends StatefulWidget {
  const NotifyPage({super.key, required this.push});

  final Push push;

  @override
  State<NotifyPage> createState() => _NotifyPageState();
}

class _NotifyPageState extends State<NotifyPage> {
  bool _busy = false;

  Future<void> _done(Future<void> Function() answer) async {
    setState(() => _busy = true);
    try {
      await answer();
    } finally {
      if (mounted) closePage<void>(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped && !_busy) widget.push.later();
      },
      child: Scaffold(
        body: SafeArea(
          child: Notice(
            top: const _Sample(),
            title: l.notifyTitle,
            body: l.notifyBody,
            children: [
              PillButton(
                label: l.notifyOn,
                onTap: _busy ? null : () => _done(widget.push.ask),
              ),
              const SizedBox(height: 8),
              BarButton(
                label: l.notNow,
                color: MemoryColors.secondary,
                onTap: _busy ? null : () => _done(widget.push.later),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 알림이 어떻게 보이는지. 누르는 것이 아니다.
class _Sample extends StatelessWidget {
  const _Sample();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MemoryColors.card,
        borderRadius: BorderRadius.circular(24),
        boxShadow: paperShadow(.6),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: MemoryColors.ink,
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.image_outlined,
              size: 20,
              color: MemoryColors.card,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'MEMORY',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                Text(
                  AppLocalizations.of(context).notifySample,
                  style: const TextStyle(fontSize: 15),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

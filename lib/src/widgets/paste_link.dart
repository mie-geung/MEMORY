import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/memory_link.dart';
import '../state/friends.dart';
import '../theme/memory_colors.dart';
import 'common.dart';

/// 누를 때만 복사한 글을 읽는다. iPhone은 이때 붙여넣어도 되는지 한 번 묻는다.
class PasteLinkButton extends StatelessWidget {
  const PasteLinkButton({
    super.key,
    required this.onLink,
    this.color = MemoryColors.secondary,
  });

  final ValueChanged<MemoryLink> onLink;
  final Color color;

  Future<void> _paste(BuildContext context) async {
    final server = FriendsScope.read(context).server;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    if (MemoryLink.find(data?.text ?? '', server) case final link?) {
      onLink(link);
    } else {
      showMessage(context, AppLocalizations.of(context).linkUnknown);
    }
  }

  @override
  Widget build(BuildContext context) => BarButton(
    label: AppLocalizations.of(context).pasteLink,
    onTap: () => _paste(context),
    color: color,
  );
}

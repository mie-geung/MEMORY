import 'package:flutter/cupertino.dart';

import '../l10n/app_localizations.dart';

/// 되돌리기 어려운 일을 하기 전에 한 번 묻는다. [label]이 빨간 버튼이다.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? body,
  required String label,
}) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: body == null ? null : Text(body),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(AppLocalizations.of(context).cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    ) ??
    false;

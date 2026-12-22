import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show ScaffoldMessenger, SnackBar, SnackBarAction;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import 'common.dart';

/// 사진첩에서 고르거나 바로 찍는다. 그만두면 null.
Future<String?> pickPhoto(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final source = await showCupertinoModalPopup<ImageSource>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      actions: [
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, ImageSource.gallery),
          child: Text(l.fromLibrary),
        ),
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, ImageSource.camera),
          child: Text(l.takePhoto),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: Text(l.cancel),
      ),
    ),
  );
  if (source == null) return null;
  try {
    // 원본을 그대로 받아 앱이 한 번만 줄인다. 사진첩 전체 권한은 묻지 않는다.
    final file = await ImagePicker().pickImage(
      source: source,
      requestFullMetadata: false,
    );
    return file?.path;
  } on PlatformException catch (e) {
    if (!context.mounted) return null;
    if (e.code == 'camera_access_denied' || e.code == 'photo_access_denied') {
      _askSettings(context, l);
    } else {
      showMessage(context, l.photoFailed);
    }
    return null;
  }
}

void _askSettings(BuildContext context, AppLocalizations l) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l.cameraDenied),
          persist: false,
          action: defaultTargetPlatform == TargetPlatform.iOS
              ? SnackBarAction(
                  label: l.openSettings,
                  onPressed: () => launchUrl(Uri.parse('app-settings:')),
                )
              : null,
        ),
      );

/// 고르는 창이 만들어 준 임시 사본을 지운다. 위치 정보가 든 원본이기 때문이다.
Future<void> discardPicked(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // 이미 없으면 할 일이 없다.
  }
}

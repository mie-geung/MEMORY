import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show ScaffoldMessenger, SnackBar, SnackBarAction;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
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
      showSettingsMessage(context, l.cameraDenied);
    } else {
      showMessage(context, l.photoFailed);
    }
    return null;
  }
}

/// 권한이 꺼져 있을 때의 안내. iPhone에서는 설정으로 바로 갈 수 있다.
void showSettingsMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          persist: false,
          action: defaultTargetPlatform == TargetPlatform.iOS
              ? SnackBarAction(
                  label: AppLocalizations.of(context).openSettings,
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

/// 고르는 도중 앱이 꺼져서 남은 사본을 지운다. 앱을 켤 때 부른다.
/// iPhone은 image_picker_로 시작하는 파일, Android는 UUID 이름으로 남긴다.
Future<void> discardLeftovers(List<Directory> folders) async {
  final picked = RegExp(
    r'^(image_picker_|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})',
    caseSensitive: false,
  );
  // 보내고 남은 백업 파일.
  bool mine(String name) => picked.hasMatch(name) || name.endsWith('.memory');
  for (final folder in folders) {
    try {
      await for (final entry in folder.list()) {
        if (mine(p.basename(entry.path))) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('leftover cleanup failed: ${e.osError}');
    }
  }
}

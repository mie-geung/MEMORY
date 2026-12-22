import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data/file_store.dart' show encodeJpeg;
import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';
import '../state/friends.dart';
import '../state/library.dart';
import '../state/mail.dart';

/// 앞면과 뒷면 그림, 7일 동안 열리는 링크를 다른 앱으로 보낸다.
/// 공유 창을 그냥 닫았거나, 링크를 만드는 사이 화면이 닫혔으면 false.
Future<bool> shareCard(BuildContext context, CardInfo info) async {
  final l = AppLocalizations.of(context);
  final library = LibraryScope.read(context);
  final links = MailScope.read(context).links;
  final server = FriendsScope.read(context).server;
  // 아이패드의 공유 창은 이 자리에서 나온다.
  final box = context.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(Offset.zero) & box.size;
  final card = await library.open(info.id);
  if (card == null) throw const FormatException('Unreadable card');
  final assets = CardAssets();
  final List<XFile> pictures;
  try {
    await assets.load(card, library.files);
    if (assets[card.photo] == null) {
      throw const FormatException('Photo not loaded');
    }
    pictures = [
      for (final side in CardSide.values)
        // 뒷면에 아무것도 없으면 앞면만 보낸다.
        if (side == CardSide.front || card.back.isNotEmpty)
          await _picture(card, side, assets),
    ];
  } finally {
    assets.dispose();
  }
  if (!context.mounted) return false;
  final link = await links.create(card);
  // 그만두고 나간 사람에게 공유 창을 띄우지 않는다. 링크는 다음에 쓴다.
  if (!context.mounted) {
    links.keep(card, link);
    return false;
  }
  final result = await SharePlus.instance.share(
    ShareParams(
      files: pictures,
      fileNameOverrides: [
        for (var i = 1; i <= pictures.length; i++) 'MEMORY_$i.jpg',
      ],
      text: l.linkShare('${link.on(server)}'),
      sharePositionOrigin: origin,
    ),
  );
  if (result.status != ShareResultStatus.dismissed) return true;
  links.keep(card, link);
  return false;
}

Future<XFile> _picture(PhotoCard card, CardSide side, CardAssets assets) async {
  final image = snapshotSide(card, side, assets, 3);
  try {
    return XFile.fromData(await encodeJpeg(image, 90), mimeType: 'image/jpeg');
  } finally {
    image.dispose();
  }
}

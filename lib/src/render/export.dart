import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/photo_card.dart';
import 'card_assets.dart';
import 'side_painter.dart';

/// 카드 한 면을 1179×2556 PNG로 굳힌다. 화면에 보이는 그림과 같은 방법으로 그린다.
/// 사진첩에 저장하거나 다른 앱으로 보낼 때 쓴다. 부르자마자 다 그려 두므로
/// 그 뒤에는 [assets]를 비워도 된다.
Future<Uint8List> exportSide(
  PhotoCard card,
  CardSide side,
  CardAssets assets,
) async {
  final image = snapshotSide(card, side, assets, 3);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('Unreadable image');
    return data.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import '../data/file_store.dart';
import '../models/photo_card.dart';

/// 카드를 그릴 때 필요한 사진들. 만든 쪽이 다 쓰면 [dispose]한다.
class CardAssets {
  final Map<String, ui.Image> _images = {};
  bool _disposed = false;

  ui.Image? operator [](String file) => _images[file];

  /// 아직 없는 사진만 읽는다. [width]를 주면 그 크기로 줄여 읽는다(목록의 작은 사진).
  /// 읽지 못한 사진은 비워 두고 나머지는 그린다.
  Future<void> load(PhotoCard card, FileStore files, {int? width}) async {
    final names = {
      card.photo,
      for (final i in [
        ...card.front,
        ...card.back,
        for (final items in card.under.values) ...items,
      ])
        if (i is StickerItem) i.file,
    };
    await Future.wait([
      for (final name in names)
        if (!_images.containsKey(name)) _loadOne(name, files, width),
    ]);
  }

  Future<void> _loadOne(String name, FileStore files, int? width) async {
    try {
      final image = await decodeImage(
        await files.file(name).readAsBytes(),
        width: width,
      );
      if (_disposed || _images.containsKey(name)) {
        image.dispose();
      } else {
        _images[name] = image;
      }
    } on Exception {
      // 파일이 없거나 깨졌다. 그 자리는 비워 둔다.
    }
  }

  void dispose() {
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }
}

/// 사진을 바르게 세워서 읽는다. [width]나 [longSide]보다 크면 줄여 읽는다.
Future<ui.Image> decodeImage(
  Uint8List bytes, {
  int? width,
  int? longSide,
}) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) {
      if (width != null && width < w) return ui.TargetImageSize(width: width);
      if (longSide != null && (w > longSide || h > longSide)) {
        return w >= h
            ? ui.TargetImageSize(width: longSide)
            : ui.TargetImageSize(height: longSide);
      }
      return const ui.TargetImageSize();
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

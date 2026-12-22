import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../data/file_store.dart';
import '../models/photo_card.dart';

/// 카드를 그릴 때 필요한 사진들. 만든 쪽이 다 쓰면 [dispose]한다.
///
/// 펼친 그림은 파일보다 훨씬 크다. 반응이 쌓여 붙인 사진이 많아져도 휴대폰의 메모리를
/// 다 쓰지 않게, 화면에 보이는 크기로 줄여 읽고 모두 합해 [most]를 넘지 않는다.
class CardAssets {
  /// [pixelRatio]는 카드 좌표 한 칸을 몇 점으로 그리는지. 3이면 1179×2556이다.
  CardAssets({this.pixelRatio = 3});

  final double pixelRatio;

  /// 펼친 그림의 점을 모두 합한 수. [pixelRatio]가 3일 때 64MB다.
  int get most => (_most * _area).round();
  static const _most = 16 << 20;
  double get _area => pixelRatio * pixelRatio / 9;

  final Map<String, ui.Image> _images = {};

  /// 자리가 모자라 줄여 읽은 것. 자리가 나면 다시 읽는다.
  final _reduced = <String>{};
  bool _disposed = false;
  int _run = 0;

  ui.Image? operator [](String file) => _images[file];

  /// 지금 펼쳐 둔 점의 수.
  int get pixels => _images.values.fold(0, (sum, i) => sum + _size(i));
  static int _size(ui.Image i) => i.width * i.height;

  /// [card]를 그리는 데 필요한 사진을 읽고, 쓰지 않는 것은 자리가 모자라면 치운다.
  /// 꾸미는 중([editing])이면 붙인 사진을 키워도 또렷하게 넉넉히 읽는다.
  /// 읽지 못한 사진은 비워 두고 나머지는 그린다.
  /// 그사이 다시 불러서 이번 것이 필요 없어졌으면 false.
  Future<bool> load(
    PhotoCard card,
    FileStore files, {
    bool editing = false,
  }) async {
    final run = ++_run;
    final full = canvasSize.width * canvasSize.height * pixelRatio * pixelRatio;
    // 사진은 화면을 꽉 채우고 남는 쪽이 잘린다. 잘리는 만큼 넉넉히 둔다.
    final wanted = {card.photo: full * 2};
    void want(CardItem item, {bool whole = false}) {
      if (item is! StickerItem) return;
      final shown = item.scale * pixelRatio;
      final size = whole
          ? full
          : math.min(full, item.size.width * item.size.height * shown * shown);
      wanted[item.file] = math.max(wanted[item.file] ?? 1, size);
    }

    for (final item in [...card.front, ...card.back]) {
      want(item, whole: editing);
    }
    card.under.values.expand((items) => items).forEach(want);

    final sum = wanted.values.fold(0.0, (a, b) => a + b);
    final part = math.min(1.0, most / sum);
    var others = 0;
    for (final MapEntry(key: name, value: image) in _images.entries) {
      if (!wanted.containsKey(name)) others += _size(image);
    }
    if (others + sum * part > most) {
      _images.removeWhere((name, image) {
        if (wanted.containsKey(name)) return false;
        image.dispose();
        return true;
      });
    }
    // 파일과 펼치기 전의 그림도 자리를 쓰므로 하나씩 읽는다.
    for (final MapEntry(key: name, value: size) in wanted.entries) {
      final room = math.max(1, (size * part).floor());
      final old = _images[name];
      if (old != null &&
          _size(old) <= room &&
          !(_reduced.contains(name) && room > _size(old) * 1.1)) {
        continue;
      }
      final image = await _read(name, files, room);
      if (_disposed || run != _run) {
        image?.dispose();
        return false;
      }
      if (image == null) continue;
      old?.dispose();
      _images[name] = image;
      // 파일이 이보다 작으면 [room]에 한참 못 미친다.
      _size(image) > room * .9 ? _reduced.add(name) : _reduced.remove(name);
    }
    return !_disposed;
  }

  static Future<ui.Image?> _read(String name, FileStore files, int room) async {
    try {
      return await decodeImage(
        await files.file(name).readAsBytes(),
        pixels: room,
      );
    } on Exception {
      // 파일이 없거나 깨졌다. 그 자리는 비워 둔다.
      return null;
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

/// 사진을 바르게 세워서 읽는다. 긴 쪽이 [longSide]보다, 또는 점의 수가 [pixels]보다
/// 많으면 줄여 읽는다.
Future<ui.Image> decodeImage(
  Uint8List bytes, {
  int? longSide,
  int? pixels,
}) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) {
      if (pixels != null && w * h > pixels) {
        final scale = math.sqrt(pixels / (w * h));
        return ui.TargetImageSize(
          width: math.max(1, (w * scale).floor()),
          height: math.max(1, (h * scale).floor()),
        );
      }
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

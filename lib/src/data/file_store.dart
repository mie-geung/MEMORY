import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/photo_card.dart';
import '../render/card_assets.dart' show decodeImage;

/// 사진과 오린 사진 파일을 두는 폴더. 밖에서는 파일 이름만 다룬다.
class FileStore {
  FileStore(this.root);

  final Directory root;

  static Future<FileStore> open() async {
    final docs = await getApplicationDocumentsDirectory();
    return FileStore(
      await Directory(p.join(docs.path, 'images')).create(recursive: true),
    );
  }

  /// 받은 기록에 ../ 같은 이름이 있어도 이 폴더 밖은 건드리지 않는다.
  File file(String name) =>
      p.basename(name) == name && !const {'', '.', '..'}.contains(name)
      ? File(p.join(root.path, name))
      : throw FormatException('Not a file name', name);

  /// 고른 사진을 줄여서 새 JPEG로 저장한다. 원본 파일은 옮기지 않으므로
  /// 촬영 위치 같은 숨은 정보가 남지 않는다.
  Future<String> importPhoto(String path, String id) async {
    final name = 'photo_$id.jpg';
    final image = await decodeImage(
      await File(path).readAsBytes(),
      longSide: photoLongSide,
    );
    try {
      await _writeJpeg(name, image, 85);
    } finally {
      image.dispose();
    }
    return name;
  }

  static const photoLongSide = 2048;

  /// 홈에 쓰는 미리보기. 같은 카드의 옛 미리보기는 지운다.
  Future<void> writePreview(CardInfo card, ui.Image image) async {
    await _writeJpeg(card.previewFile, image, 82);
    await removePreviews(card, except: card.previewFile);
  }

  Future<void> removePreviews(CardInfo card, {String? except}) async {
    await for (final entry in root.list()) {
      final name = p.basename(entry.path);
      if (name.startsWith(card.previewPrefix) && name != except) {
        await entry.delete();
      }
    }
  }

  Future<void> _writeJpeg(String name, ui.Image image, int quality) async {
    await write(name, await encodeJpeg(image, quality));
  }

  Future<Uint8List?> readIfExists(String name) async {
    final f = file(name);
    return await f.exists() ? f.readAsBytes() : null;
  }

  /// 다 쓴 뒤에 이름을 붙인다. 도중에 꺼져도 반쪽짜리 파일이 남지 않는다.
  Future<void> write(String name, Uint8List bytes) async {
    final temp = file('$name.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file(name).path);
  }

  Future<String> writeCutout(Uint8List png, String id) async {
    final name = 'cutout_$id.png';
    await write(name, png);
    return name;
  }

  /// 기록 파일이 깨져 운영체제가 지웠을 때, 남은 사진으로 만든 카드들.
  /// 꾸민 내용은 없지만 사진은 정리되지 않고 남는다.
  Future<List<PhotoCard>> leftoverCards() async => [
    await for (final entry in root.list())
      if (RegExp(r'^photo_(r?\d{16})\.jpg$').firstMatch(p.basename(entry.path))
          case final match?)
        // id는 만들거나 받은 시각이다.
        if (DateTime.fromMicrosecondsSinceEpoch(
              int.parse(match[1]!.replaceFirst('r', '')),
            )
            case final made)
          PhotoCard(
            id: match[1]!,
            photo: match[0]!,
            createdAt: made,
            updatedAt: made,
          ),
  ];

  /// 받은 사진에 붙이는 이름. 0번은 사진, 나머지는 오려 붙인 사진이다.
  static String receivedName(String id, int number) =>
      number == 0 ? 'photo_$id.jpg' : 'got_${id}_$number.png';

  /// 받은 반응에 붙인 사진의 이름. 카드와 함께 지워지게 카드의 이름을 앞에 둔다.
  static String reactionName(String cardId, String id, int number) =>
      'got_${cardId}x${id}_$number.png';

  /// 어떤 카드도 쓰지 않는 사진과 미리보기, 다 보낸 꾸러미를 지운다.
  /// 앱을 켤 때만 부른다. [outgoing]은 아직 보내야 하는 꾸러미.
  Future<void> removeUnused(
    List<CardInfo> cards, {
    Set<String> outgoing = const {},
    Future<bool> Function(String cutout)? usesCutout,
  }) async {
    final ids = {for (final c in cards) c.id};
    final used = {
      for (final c in cards) ...[c.photo, c.previewFile],
      ...outgoing,
    };
    bool unused(String name) => switch (name.split('_')) {
      ['got', final id, _] => !ids.contains(id.split('x').first),
      ['photo' || 'preview' || 'send', ...] => !used.contains(name),
      _ => false,
    };
    await for (final entry in root.list()) {
      final name = p.basename(entry.path);
      if (entry is! File) continue;
      final cutout = name.startsWith('cutout_') && usesCutout != null;
      if (unused(name) ||
          name.endsWith('.tmp') ||
          cutout && !await usesCutout(name)) {
        await entry.delete();
      }
    }
  }
}

/// 백업에 넣고 꺼낼 수 있는 파일 이름. 미리보기와 보낼 꾸러미는 다시 만들 수 있다.
final backupFileName = RegExp(r'^(photo|got|cutout)_[\w]+\.(jpg|png)$');

/// 점의 색만 담은 새 JPEG. 촬영 위치 같은 숨은 정보가 없다.
Future<Uint8List> encodeJpeg(ui.Image image, int quality) async {
  final pixels = await image.toByteData();
  if (pixels == null) throw const FormatException('Unreadable image');
  return compute(_encodeJpeg, (
    pixels: pixels.buffer.asUint8List(),
    width: image.width,
    height: image.height,
    quality: quality,
  ));
}

Uint8List _encodeJpeg(
  ({Uint8List pixels, int width, int height, int quality}) a,
) => img.encodeJpg(
  img.Image.fromBytes(
    width: a.width,
    height: a.height,
    bytes: a.pixels.buffer,
    numChannels: 4,
  ),
  quality: a.quality,
);

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageDescriptor, ImmutableBuffer, Offset;

import 'package:characters/characters.dart';
import 'package:sodium/sodium.dart';

import '../models/photo_card.dart';
import 'envelope.dart';

/// 꾸러미가 정해 둔 크기를 넘는다. 보내기 전에 알려 준다.
class TooBig implements Exception {
  const TooBig();
}

/// 한 친구와 한 카드에 쌓인 반응이 한도에 닿았다. 이번 것만 줄여서는 보낼 수 없다.
class ReactionsFull implements Exception {
  const ReactionsFull();
}

/// 카드 한 장을 보낼 수 있게 묶은 것. 압축 파일은 쓰지 않는다.
///
/// 목록 길이(4바이트) + 목록(JSON) + 파일들. 파일은 이름 없이 순서로만 가리키고,
/// 이름은 받는 쪽이 새로 짓는다. 0번이 사진이고 나머지는 오려 붙인 사진이다.
/// 반응에는 사진이 없어서 1번부터 있다.
abstract final class CardPackage {
  static const formatVersion = 1;

  /// 잠근 뒤의 크기. 서버가 받는 크기와 같다.
  static const maxSealed = 12 << 20;
  static const _maxList = 4 << 20;
  static const _maxDepth = 32;
  static const _maxSide = 4096;
  static const maxPixels = 40000000;
  static const _maxItems = 500;
  static const _maxPoints = 20000;
  static const _maxLetters = 1000;

  /// 여는 데 드는 힘을 그림의 점으로 바꿔 센 [weightOf]의 한도. 쌓인 반응을 모두
  /// 합해서도 이만큼이다.
  static const mostWeight = 100000000;

  static const _chunk = 64 * 1024;

  /// [read]는 파일 이름으로 내용을 읽는다. 없는 오린 사진은 빼고 보낸다.
  static Future<Uint8List> pack(
    PhotoCard card,
    Future<Uint8List?> Function(String file) read, {
    bool withPhoto = true,
  }) async {
    _checkItems(card);
    final files = <Uint8List>[];
    if (withPhoto) {
      files.add(
        await read(card.photo) ?? (throw const FormatException('No photo')),
      );
    }
    final first = withPhoto ? 0 : 1;
    final numbers = <String, int?>{};
    for (final item in [...card.front, ...card.back]) {
      if (item is! StickerItem || numbers.containsKey(item.file)) continue;
      final bytes = await read(item.file);
      numbers[item.file] = bytes == null ? null : files.length + first;
      if (bytes != null) files.add(bytes);
    }
    await _checkImages(files);

    Object? side(List<CardItem> items, Map<String, Object?> meta) {
      final json =
          jsonDecode(PhotoCard.encodeSide(items, meta)) as Map<String, dynamic>;
      json['items'] = [
        for (final (i, item) in items.indexed)
          if (item is! StickerItem) ...[
            // 읽지 못한 스티커는 파일이 어느 것인지 알 수 없어서 빼고 보낸다.
            if ((json['items'] as List)[i] case final other
                when other is! Map || other['type'] != 'sticker')
              other,
          ] else if (numbers[item.file] case final number?)
            {
              ...(json['items'] as List)[i] as Map<String, dynamic>,
              'file': number,
            },
      ];
      return json;
    }

    final list = utf8.encode(
      jsonEncode({
        'v': formatVersion,
        'front': side(card.front, card.frontMeta),
        'back': side(card.back, card.backMeta),
        'files': [for (final f in files) f.length],
      }),
    );
    if (list.length > _maxList) throw const TooBig();
    final out = BytesBuilder(copy: false)
      ..add((ByteData(4)..setUint32(0, list.length)).buffer.asUint8List())
      ..add(list);
    files.forEach(out.add);
    if (out.length > maxSealed) throw const TooBig();
    return out.takeBytes();
  }

  /// 받은 꾸러미를 푼다. 조금이라도 이상하면 [FormatException],
  /// 더 새 버전의 꾸러미면 [NewerEnvelope].
  /// [nameOf]는 파일 번호에 붙일 새 이름을 준다. 답에는 쓰인 파일만 있다.
  static Future<({PhotoCard card, Map<String, Uint8List> files})> unpack(
    Uint8List bytes, {
    required String id,
    required DateTime at,
    required String from,
    required String mid,
    required String Function(int number) nameOf,
    bool withPhoto = true,
  }) async {
    if (bytes.length < 4) throw const FormatException('Too short');
    final length = ByteData.sublistView(bytes).getUint32(0);
    if (length > _maxList || length > bytes.length - 4) {
      throw const FormatException('Bad list size');
    }
    final list = Uint8List.sublistView(bytes, 4, 4 + length);
    checkDepth(list);
    final json = jsonDecode(utf8.decode(list));
    if (json case {'v': final int v} when v > formatVersion) {
      throw const NewerEnvelope();
    }
    if (json is! Map<String, dynamic> || json['v'] != formatVersion) {
      throw const FormatException('Unknown package');
    }
    final sizes = json['files'];
    if (sizes is! List ||
        withPhoto && sizes.isEmpty ||
        sizes.length > _maxItems * 2 + 1) {
      throw const FormatException('Bad files');
    }
    final files = <Uint8List>[];
    var start = 4 + length;
    for (final size in sizes) {
      if (size is! int || size <= 0 || size > bytes.length - start) {
        throw const FormatException('Bad file size');
      }
      files.add(Uint8List.sublistView(bytes, start, start += size));
    }
    if (start != bytes.length) throw const FormatException('Extra bytes');
    if (withPhoto) {
      if (files.first case [0xFF, 0xD8, ...]) {
      } else {
        throw const FormatException('Photo is not a JPEG');
      }
    }
    await _checkImages(files, broken: const FormatException('Bad images'));

    final first = withPhoto ? 0 : 1;
    final used = {if (withPhoto) nameOf(0): files.first};
    (List<CardItem>, Map<String, Object?>) side(Object? side) {
      if (side case {'items': final List<dynamic> items}) {
        for (final item in items) {
          if (item is! Map || item['type'] != 'sticker') continue;
          final number = item['file'];
          if (number is! int || number < 1 || number >= files.length + first) {
            throw const FormatException('Bad sticker file');
          }
          used[item['file'] = nameOf(number)] = files[number - first];
        }
        return PhotoCard.readSide(side);
      }
      throw const FormatException('Bad side');
    }

    final (front, frontMeta) = side(json['front']);
    final (back, backMeta) = side(json['back']);
    final card = PhotoCard(
      id: id,
      photo: nameOf(0),
      createdAt: at,
      updatedAt: at,
      isDraft: false,
      from: from,
      mid: mid,
      front: front,
      back: back,
      frontMeta: frontMeta,
      backMeta: backMeta,
    );
    _checkItems(card, broken: const FormatException('Too much'));
    return (card: card, files: used);
  }

  /// 새 무작위 열쇠로 잠근다. 열쇠를 먼저 정해야 하면 [key]로 준다.
  static Future<({Uint8List key, Uint8List sealed})> seal(
    Sodium sodium,
    Uint8List package, {
    Uint8List? key,
  }) async {
    final stream = sodium.crypto.secretStream;
    final secret = key == null ? stream.keygen() : sodium.secureCopy(key);
    try {
      final sealed = await _collect(
        stream.pushChunked(
          messageStream: Stream.value(package),
          key: secret,
          chunkSize: _chunk,
        ),
      );
      if (sealed.length > maxSealed) throw const TooBig();
      return (key: secret.extractBytes(), sealed: sealed);
    } finally {
      secret.dispose();
    }
  }

  /// 한 바이트라도 바뀌었거나 뒤가 잘렸으면 [FormatException].
  static Future<Uint8List> open(
    Sodium sodium,
    Uint8List sealed,
    Uint8List key,
  ) async {
    // 빈 내용은 오류 없이 빈 것으로 열린다.
    if (sealed.isEmpty) throw const FormatException('Empty');
    final secret = sodium.secureCopy(key);
    try {
      return await _collect(
        sodium.crypto.secretStream.pullChunked(
          cipherStream: Stream.value(sealed),
          key: secret,
          chunkSize: _chunk,
        ),
      );
    } on SodiumException {
      throw const FormatException('Does not open');
    } on StreamClosedEarlyException {
      throw const FormatException('Cut short');
    } on InvalidHeaderException {
      throw const FormatException('Too short');
    } finally {
      secret.dispose();
    }
  }

  static Future<Uint8List> _collect(Stream<List<int>> stream) async {
    final out = BytesBuilder(copy: false);
    await stream.forEach(out.add);
    return out.takeBytes();
  }

  /// 너무 깊은 JSON은 풀다가 앱이 꺼진다. 풀기 전에 괄호 깊이를 센다.
  static void checkDepth(Uint8List json) {
    var depth = 0;
    var inText = false;
    for (var i = 0; i < json.length; i++) {
      switch (json[i]) {
        case 0x5C when inText: // \
          i++;
        case 0x22: // "
          inText = !inText;
        case 0x5B || 0x7B when !inText: // [ {
          if (++depth > _maxDepth) throw const FormatException('Too deep');
        case 0x5D || 0x7D when !inText: // ] }
          depth--;
      }
    }
  }

  static void _checkItems(PhotoCard card, {Exception broken = const TooBig()}) {
    var points = 0;
    bool near(Offset o) => o.dx.abs() <= 10000 && o.dy.abs() <= 10000;
    bool placed(PlacedItem i) =>
        near(i.center) &&
        i.scale > 0 &&
        i.scale <= 20 &&
        i.rotation.abs() <= 10000;
    for (final items in [card.front, card.back]) {
      if (items.length > _maxItems) throw broken;
      for (final item in items) {
        final fine = switch (item) {
          StrokeItem() =>
            (points += item.points.length) <= _maxPoints &&
                item.width > 0 &&
                item.width <= 100 &&
                item.points.every((p) => near(p.offset)),
          TextItem() =>
            item.text.length <= _maxLetters * 8 &&
                item.text.characters.length <= _maxLetters &&
                placed(item),
          StickerItem() =>
            item.size.width > 0 &&
                item.size.height > 0 &&
                item.size.width <= 2000 &&
                item.size.height <= 2000 &&
                placed(item),
          UnknownItem() => true,
        };
        if (!fine) throw broken;
      }
    }
    if (_drawnWeight(card) > mostWeight) throw broken;
  }

  /// 붙인 그림의 점을 뺀 나머지. 물건 2,000개, 글자 2만 자, 기록(JSON) 400만 자, 카드를
  /// 300번 덮는 넓이 가운데 하나만으로도 한도가 찬다. 획의 점과 이 버전이 모르는 것은
  /// 기록의 길이로 센다.
  static int _drawnWeight(PhotoCard card) {
    int length(Object? json) => jsonEncode(json).length * 25;
    var weight = length(card.frontMeta) + length(card.backMeta);
    for (final item in [...card.front, ...card.back]) {
      weight += 50000 + length(item.toJson()) + _areaOf(item);
      if (item is TextItem) weight += item.text.length * 5000;
      // 파일 이름은 휴대폰마다 다르다.
      if (item is StickerItem) weight -= item.file.length * 25;
    }
    return weight;
  }

  /// 그릴 때 칠하는 넓이. 카드는 393×852다. 카드 밖은 그리지 않는다.
  static int _areaOf(CardItem item) {
    double placed(PlacedItem item, double area) => math.min(
      area * item.scale * item.scale,
      canvasSize.width * canvasSize.height,
    );
    return switch (item) {
      // 겹쳐 그어도 그때마다 칠한다.
      StrokeItem(:final points, :final width) => [
        for (var i = 1; i < points.length; i++)
          (points[i].offset - points[i - 1].offset).distance * width,
      ].fold(0.0, (all, area) => all + area),
      TextItem() => placed(item, item.text.length * 32 * 42),
      StickerItem(:final size) => placed(item, size.width * size.height),
      UnknownItem() => 0,
    }.round();
  }

  /// 반응 하나를 여는 데 드는 힘. 그림의 점 하나를 1로 센다. 두 휴대폰이 똑같이
  /// 셀 수 있게 내용만 본다. 읽을 수 없는 그림은 세지 않는다.
  static Future<int> weightOf(
    PhotoCard drawing,
    Future<Uint8List?> Function(String file) read,
  ) async {
    var weight = _drawnWeight(drawing);
    for (final name in {
      for (final item in [...drawing.front, ...drawing.back])
        if (item is StickerItem) item.file,
    }) {
      if (await read(name) case final bytes?) {
        final (w, h) = imageSize(bytes);
        weight += w * h;
      }
    }
    return weight;
  }

  static Future<void> _checkImages(
    List<Uint8List> files, {
    Exception broken = const TooBig(),
  }) async {
    var pixels = 0;
    for (final file in files) {
      final (w, h) = await _decodedSize(file);
      pixels += w * h;
      if (w < 1 || h < 1 || w > _maxSide || h > _maxSide) throw broken;
      if (pixels > maxPixels) throw broken;
    }
  }

  /// 화면에 그릴 때 쓰는 해독기가 보는 크기. 그림을 펼치지는 않는다.
  /// 우리가 머리글에서 읽은 크기와 다르면 속이려고 만든 파일이다.
  static Future<(int, int)> _decodedSize(Uint8List file) async {
    final (w, h) = imageSize(file);
    final buffer = await ImmutableBuffer.fromUint8List(file);
    try {
      final image = await ImageDescriptor.encoded(buffer);
      final size = (image.width, image.height);
      image.dispose();
      // 눕혀 찍은 사진은 해독기가 세워서 알려 준다.
      if (size == (w, h) || size == (h, w)) return size;
    } on Exception {
      // 해독기가 읽지 못한다. 아래에서 거절한다.
    } finally {
      buffer.dispose();
    }
    throw const FormatException('Bad image');
  }
}

/// 그림을 풀지 않고 머리글에서 크기만 읽는다. JPEG와 PNG가 아니면 [FormatException].
(int, int) imageSize(Uint8List b) {
  final data = ByteData.sublistView(b);
  if (b.length >= 24 &&
      data.getUint64(0) == 0x89504E470D0A1A0A &&
      data.getUint32(12) == 0x49484452) {
    return (data.getUint32(16), data.getUint32(20));
  }
  if (b case [0xFF, 0xD8, ...]) {
    var i = 2;
    while (i + 9 < b.length && b[i] == 0xFF) {
      final marker = b[i + 1];
      if (marker == 0xFF) {
        i++;
        continue;
      }
      // 크기는 SOF0~15에 있다. 그 사이의 C4, C8, CC는 다른 표다.
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          !const {0xC4, 0xC8, 0xCC}.contains(marker)) {
        return (data.getUint16(i + 7), data.getUint16(i + 5));
      }
      // 길이가 없는 표시(01, D0~D9)는 크기 앞에 올 까닭이 없다. 길이를 잘못 세면
      // 해독기와 다른 크기를 읽게 되므로 받지 않는다.
      if (marker <= 0x01 || (marker >= 0xD0 && marker <= 0xDA)) break;
      final length = data.getUint16(i + 2);
      if (length < 2) break;
      i += 2 + length;
    }
  }
  throw const FormatException('Not a JPEG or PNG');
}

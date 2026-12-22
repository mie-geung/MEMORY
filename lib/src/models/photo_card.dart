import 'dart:convert';
import 'dart:ui';

/// 카드 안의 좌표는 모두 이 크기를 기준으로 적는다. 휴대폰 크기가 달라도
/// 같은 자리에 같은 모양으로 보인다(Figma 화면 크기와 같음).
const canvasSize = Size(393, 852);

enum CardSide { front, back }

/// 카드 한쪽 면에 놓인 것 하나. 바꿀 때는 새로 만든다(실행 취소가 쉬워진다).
/// 목록의 순서가 곧 그린 순서다.
sealed class CardItem {
  const CardItem(this.id);

  final int id;

  Object? toJson();

  /// 모르는 종류나 깨진 것은 [UnknownItem]으로 남긴다. 하나 때문에 카드가 안 열리지 않고,
  /// 다시 저장해도 사라지지 않는다.
  static CardItem fromJson(Object? json) {
    try {
      final j = (json as Map).cast<String, Object?>();
      return switch (j['type']) {
        'stroke' => StrokeItem._fromJson(j),
        'text' => TextItem._fromJson(j),
        'sticker' => StickerItem._fromJson(j),
        _ => UnknownItem(json),
      };
    } on FormatException {
      // 무한대는 다시 저장할 수 없어서 그 숫자만 비운다.
      return UnknownItem(
        jsonDecode(jsonEncode(json, toEncodable: (_) => null)),
      );
      // 저장된 값의 모양이 다르면 TypeError가 난다.
      // ignore: avoid_catching_errors
    } on TypeError {
      return UnknownItem(json);
    }
  }
}

/// 이 버전의 앱이 읽지 못하는 것. 그리지는 않고 그대로 보관한다.
class UnknownItem extends CardItem {
  const UnknownItem(this.raw) : super(0);

  final Object? raw;

  @override
  Object? toJson() => raw;
}

/// [ms]는 획을 시작한 뒤 지난 시간. 나중에 '다시 그려지기'에 쓴다.
class StrokePoint {
  const StrokePoint(this.offset, this.ms);

  final Offset offset;
  final int ms;
}

class StrokeItem extends CardItem {
  const StrokeItem(
    super.id, {
    required this.points,
    required this.color,
    required this.width,
  });

  final List<StrokePoint> points;
  final Color color;
  final double width;

  @override
  Map<String, Object?> toJson() => {
    'type': 'stroke',
    'id': id,
    'color': color.toARGB32(),
    'width': _round(width),
    // 점이 많아서 [x, y, ms, x, y, ms, ...]로 납작하게 적는다.
    'points': [
      for (final p in points) ...[
        _round(p.offset.dx),
        _round(p.offset.dy),
        p.ms,
      ],
    ],
  };

  static StrokeItem _fromJson(Map<String, Object?> j) {
    final flat = [for (final v in j['points'] as List) _number(v)];
    return StrokeItem(
      j['id'] as int,
      color: Color(j['color'] as int),
      width: _number(j['width']),
      points: [
        for (var i = 0; i + 2 < flat.length; i += 3)
          StrokePoint(Offset(flat[i], flat[i + 1]), flat[i + 2].toInt()),
      ],
    );
  }
}

/// 옮기고, 돌리고, 키울 수 있는 것(글자, 붙인 사진).
sealed class PlacedItem extends CardItem {
  const PlacedItem(
    super.id, {
    required this.center,
    this.scale = 1,
    this.rotation = 0,
  });

  final Offset center;
  final double scale;
  final double rotation;

  PlacedItem place({Offset? center, double? scale, double? rotation});

  Map<String, Object?> _placeJson() => {
    'id': id,
    'x': _round(center.dx),
    'y': _round(center.dy),
    'scale': _round(scale, 1000),
    'rotation': _round(rotation, 10000),
  };
}

class TextItem extends PlacedItem {
  const TextItem(
    super.id, {
    required this.text,
    required this.color,
    required super.center,
    super.scale,
    super.rotation,
  });

  final String text;
  final Color color;

  TextItem edit({String? text, Color? color}) => TextItem(
    id,
    text: text ?? this.text,
    color: color ?? this.color,
    center: center,
    scale: scale,
    rotation: rotation,
  );

  @override
  TextItem place({Offset? center, double? scale, double? rotation}) => TextItem(
    id,
    text: text,
    color: color,
    center: center ?? this.center,
    scale: scale ?? this.scale,
    rotation: rotation ?? this.rotation,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'text',
    ..._placeJson(),
    'text': text,
    'color': color.toARGB32(),
  };

  static TextItem _fromJson(Map<String, Object?> j) => TextItem(
    j['id'] as int,
    text: j['text'] as String,
    color: Color(j['color'] as int),
    center: _center(j),
    scale: _number(j['scale']),
    rotation: _number(j['rotation']),
  );
}

class StickerItem extends PlacedItem {
  const StickerItem(
    super.id, {
    required this.file,
    required this.size,
    required super.center,
    super.scale,
    super.rotation,
  });

  /// 파일 이름만 적는다. 앱을 업데이트하면 폴더 위치가 바뀌기 때문이다.
  final String file;
  final Size size;

  @override
  StickerItem place({Offset? center, double? scale, double? rotation}) =>
      StickerItem(
        id,
        file: file,
        size: size,
        center: center ?? this.center,
        scale: scale ?? this.scale,
        rotation: rotation ?? this.rotation,
      );

  @override
  Map<String, Object?> toJson() => {
    'type': 'sticker',
    ..._placeJson(),
    'file': file,
    'w': _round(size.width),
    'h': _round(size.height),
  };

  static StickerItem _fromJson(Map<String, Object?> j) => StickerItem(
    j['id'] as int,
    file: j['file'] as String,
    size: Size(_number(j['w']), _number(j['h'])),
    center: _center(j),
    scale: _number(j['scale']),
    rotation: _number(j['rotation']),
  );
}

/// 1e999처럼 무한대로 읽히는 숫자는 그릴 수도 다시 저장할 수도 없다.
double _number(Object? v) {
  final n = (v as num).toDouble();
  return n.isFinite ? n : throw const FormatException('Not a finite number');
}

Offset _center(Map<String, Object?> j) =>
    Offset(_number(j['x']), _number(j['y']));

double _round(double v, [int unit = 10]) => (v * unit).round() / unit;

/// 목록에 필요한 가벼운 정보. 그림 기록은 카드를 열 때만 읽는다.
class CardInfo {
  const CardInfo({
    required this.id,
    required this.photo,
    required this.createdAt,
    required this.updatedAt,
    this.isDraft = true,
  });

  final String id;

  /// 원본 사진의 파일 이름.
  final String photo;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 아직 '완료'를 누르지 않은 카드.
  final bool isDraft;

  /// 홈에 쓰는 앞면 미리보기. 카드가 바뀌면 이름도 바뀌어 옛 그림을 쓰지 않는다.
  String get previewFile =>
      '$previewPrefix${updatedAt.millisecondsSinceEpoch}.jpg';
  String get previewPrefix => 'preview_${id}_';

  static CardInfo fromRow(Map<String, Object?> r) => CardInfo(
    id: r['id'] as String,
    photo: r['photo'] as String,
    createdAt: _time(r['created_at']),
    updatedAt: _time(r['updated_at']),
    isDraft: r['is_draft'] == 1,
  );
}

DateTime _time(Object? ms) => DateTime.fromMillisecondsSinceEpoch(ms as int);

/// 사진 한 장: 원본 사진 + 앞면 기록 + 뒷면 기록.
class PhotoCard extends CardInfo {
  const PhotoCard({
    required super.id,
    required super.photo,
    required super.createdAt,
    required super.updatedAt,
    super.isDraft,
    this.front = const [],
    this.back = const [],
  });

  final List<CardItem> front;
  final List<CardItem> back;

  List<CardItem> items(CardSide side) => side == CardSide.front ? front : back;

  CardInfo get info => CardInfo(
    id: id,
    photo: photo,
    createdAt: createdAt,
    updatedAt: updatedAt,
    isDraft: isDraft,
  );

  PhotoCard copyWith({
    bool? isDraft,
    DateTime? updatedAt,
    List<CardItem>? front,
    List<CardItem>? back,
  }) => PhotoCard(
    id: id,
    photo: photo,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isDraft: isDraft ?? this.isDraft,
    front: front ?? this.front,
    back: back ?? this.back,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'photo': photo,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
    'is_draft': isDraft ? 1 : 0,
    'front': _encode(front),
    'back': _encode(back),
  };

  static PhotoCard fromRow(Map<String, Object?> r) => PhotoCard(
    id: r['id'] as String,
    photo: r['photo'] as String,
    createdAt: _time(r['created_at']),
    updatedAt: _time(r['updated_at']),
    isDraft: r['is_draft'] == 1,
    front: _decode(r['front'] as String),
    back: _decode(r['back'] as String),
  );

  /// 카드 기록의 형식 버전. 버전이 다른 앱끼리 주고받을 때 쓴다.
  static const formatVersion = 1;

  static String _encode(List<CardItem> items) => jsonEncode({
    'v': formatVersion,
    'items': [for (final i in items) i.toJson()],
  });

  /// 전체가 깨졌으면 [FormatException]을 던진다.
  static List<CardItem> _decode(String json) => switch (jsonDecode(json)) {
    {'items': final List<Object?> items} => [
      for (final i in items) CardItem.fromJson(i),
    ],
    _ => throw const FormatException('Card side has no items'),
  };
}

/// 오려 둔 사진. 스티커 칸에 모여서 다음에도 쓴다.
class Cutout {
  const Cutout({required this.file, required this.size, required this.addedAt});

  final String file;
  final Size size;
  final DateTime addedAt;
}

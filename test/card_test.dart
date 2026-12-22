import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/render/cutout.dart';
import 'package:memory/src/render/side_painter.dart';
import 'package:memory/src/state/editor_controller.dart';

import 'package:memory/src/widgets/photo_source.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support.dart';

final _card = PhotoCard(
  id: 'a',
  photo: 'photo_a.jpg',
  createdAt: DateTime(2026, 12, 22),
  updatedAt: DateTime(2026, 12, 22),
);

const _text = TextItem(
  1,
  text: '고마워,\n"내일"도',
  color: Color(0xFF111111),
  center: Offset(100, 200),
  scale: 1.5,
  rotation: -0.1,
);
const _sticker = StickerItem(
  2,
  file: 'cutout_1.png',
  size: Size(120, 90),
  center: Offset(200, 400),
);
const _stroke = StrokeItem(
  3,
  color: Color(0xFF2F6FE4),
  width: 4,
  points: [StrokePoint(Offset(1, 2), 0), StrokePoint(Offset(30.5, 40), 16)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('memory'));
  tearDown(() => dir.delete(recursive: true));

  test('저장했다 읽어도 앞뒤 기록과 그린 순서·시간이 그대로다', () async {
    final library = await testLibrary(dir);
    final card = _card.copyWith(front: [_stroke], back: [_text, _sticker]);
    await library.save(card);
    await library.load();

    final read = (await library.open('a'))!;
    expect(read.toRow(), card.toRow());
    expect((read.front.single as StrokeItem).points.last.ms, 16);
    expect(read.back.map((i) => i.id), [1, 2]);
  });

  test('목록은 그림 기록 없이 읽고, 기록에는 형식 버전이 있다', () async {
    final library = await testLibrary(dir);
    await library.save(_card.copyWith(front: [_stroke]));
    expect(library.cards.single, isNot(isA<PhotoCard>()));
    await library.load();
    expect(library.cards.single, isNot(isA<PhotoCard>()));
    final row = _card.copyWith(front: [_stroke]).toRow();
    expect(jsonDecode(row['front']! as String), containsPair('v', 1));
  });

  test('모르는 종류와 깨진 것이 있어도 카드가 열리고, 다시 저장해도 남는다', () {
    final row = _card.toRow()
      ..['front'] = jsonEncode({
        'v': 9,
        'items': [
          {'type': 'hologram', 'id': 7, 'power': 3},
          {'type': 'text', 'id': 'not a number'},
          'junk',
          _stroke.toJson(),
        ],
      });
    final card = PhotoCard.fromRow(row);
    expect(card.front.whereType<UnknownItem>(), hasLength(3));
    expect(card.front.whereType<StrokeItem>(), hasLength(1));
    final again = jsonDecode(card.toRow()['front']! as String) as Map;
    expect((again['items'] as List).first, containsPair('power', 3));
  });

  test('무한대 숫자가 든 것만 건너뛰고, 카드는 열리고 다시 저장된다', () {
    final row = _card.toRow()
      ..['front'] =
          '{"v":1,"items":[{"type":"text","id":1,"x":1e999,"y":0,"scale":1,'
          '"rotation":0,"text":"a","color":0},'
          '{"type":"stroke","id":2,"color":0,"width":4,"points":[1,2,1e999]},'
          '${jsonEncode(_text.toJson())}]}';
    final card = PhotoCard.fromRow(row);
    expect(card.front.whereType<UnknownItem>(), hasLength(2));
    expect(card.front.last, isA<TextItem>());
    expect(PhotoCard.fromRow(card.toRow()).front, hasLength(3));
  });

  test('모르는 종류나 깨진 것 속의 무한대와 아주 큰 숫자도 다시 저장된다', () {
    final row = _card.toRow()
      ..['front'] =
          '{"v":1,"big":1e999,"items":['
          '{"type":"hologram","deep":[{"x":1e999,"y":1e308}]},'
          '{"type":"text","id":"no","x":1e999},'
          '{"type":"text","id":1,"x":1e308,"y":0,"scale":1,"rotation":0,'
          '"text":"a","color":0},'
          '{"type":"text","id":9223372036854775807,"x":0,"y":0,"scale":1,'
          '"rotation":0,"text":"a","color":0},'
          '{"type":"stroke","id":2,"color":0,"width":1e308,"points":[]},'
          '{"type":"stroke","id":3,"color":0,"width":4,"points":[],'
          '"glow":1e999},1e999]}';
    final card = PhotoCard.fromRow(row);
    expect(card.front.whereType<UnknownItem>(), hasLength(6));
    expect(card.front.whereType<StrokeItem>(), hasLength(1));
    final again = jsonDecode(card.toRow()['front']! as String) as Map;
    expect((again['items'] as List).first, {
      'type': 'hologram',
      'deep': [
        {'x': null, 'y': 1e308},
      ],
    });
  });

  test('더 새 버전이 만든 카드를 고쳐서 저장해도 버전과 모르는 내용이 남는다', () {
    Map<String, Object?> side(CardItem item) => {
      'v': 9,
      'paper': 'grid',
      'items': [
        {...item.toJson()! as Map<String, Object?>, 'glow': 3},
      ],
    };
    final row = _card.toRow()
      ..['front'] = jsonEncode(side(_text))
      ..['back'] = jsonEncode(side(_sticker));
    final c = EditorController(PhotoCard.fromRow(row));
    c.replace(
      (c.items.single as TextItem)
          .edit(text: '바꿈')
          .place(center: const Offset(9, 9)),
    );
    c
      ..flip()
      ..transform((c.items.single as StickerItem).place(scale: 2))
      ..add(_stroke)
      ..finish();
    final saved = c.card.toRow();
    for (final name in ['front', 'back']) {
      final json = jsonDecode(saved[name]! as String) as Map;
      expect(json, containsPair('v', 9));
      expect(json, containsPair('paper', 'grid'));
      expect((json['items'] as List).first, containsPair('glow', 3));
    }
    expect(PhotoCard.fromRow(saved).toRow(), saved);
  });

  test('폴더 밖을 가리키는 파일 이름은 받지 않는다', () {
    final store = FileStore(Directory.systemTemp);
    for (final name in [
      '../a.png',
      'x/../../a.png',
      '/etc/a',
      'x/a.png',
      '..',
      '.',
      '',
    ]) {
      expect(() => store.file(name), throwsFormatException, reason: name);
    }
  });

  test('켤 때 파일 정리에 실패해도 카드는 보인다', () async {
    final dir = await Directory.systemTemp.createTemp('gone');
    final library = await testLibrary(dir);
    await library.save(_card);
    await dir.delete();
    await library.load();
    expect(library.cards, hasLength(1));
  });

  test('읽을 수 없는 카드 하나가 목록이나 다른 카드를 막지 않는다', () async {
    final path = '${dir.path}/memory.db';
    final repo = await emptyRepository(path);
    await repo.save(_card);
    final db = await databaseFactoryFfiNoIsolate.openDatabase(path);
    await db.insert('cards', {..._card.toRow(), 'id': 'b', 'front': '{oops'});
    expect(await repo.cards(), hasLength(2));
    expect(await repo.card('b'), isNull);
    expect(await repo.card('a'), isNotNull);
    expect(await repo.cards(), hasLength(2), reason: '깨진 기록도 지우지 않는다');
  });

  testWidgets('가져온 사진에는 촬영 위치가 없고, 크기를 줄이고 바르게 세운다', (tester) async {
    await tester.runAsync(() async {
      final photo = img.Image(width: 3000, height: 1000);
      photo.exif.imageIfd.orientation = 6;
      photo.exif.imageIfd['Make'] = img.IfdValueAscii('SecretCam');
      photo.exif.gpsIfd['GPSLatitudeRef'] = img.IfdValueAscii('N');
      photo.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(37, 1);
      final source = img.encodeJpg(photo);
      expect(img.decodeJpgExif(source)!.gpsIfd.isEmpty, isFalse);
      final picked = File('${dir.path}/IMG_1.JPG');
      await picked.writeAsBytes(source);

      final files = FileStore(dir);
      final name = await files.importPhoto(picked.path, 'x');
      final saved = await files.file(name).readAsBytes();
      final exif = img.decodeJpgExif(saved);
      expect(exif == null || exif.isEmpty, isTrue);
      expect(String.fromCharCodes(saved), isNot(contains('SecretCam')));
      final decoded = img.decodeJpg(saved)!;
      expect(decoded.height, 2048);
      expect(decoded.width, closeTo(683, 1));
      expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    });
  });

  test('고르다 꺼져서 남은 사본만 켤 때 지운다', () async {
    final dir = await Directory.systemTemp.createTemp('leftover');
    addTearDown(() => dir.delete(recursive: true));
    const uuid = '3F2504E0-4F89-11D3-9A0C-0305E82C3301';
    await File('${dir.path}/image_picker_$uuid.jpg').create();
    await File('${dir.path}/$uuid/a.jpg').create(recursive: true);
    await File('${dir.path}/other.txt').create();
    await discardLeftovers([dir, Directory('${dir.path}/none')]);
    expect(
      [for (final e in dir.listSync()) e.path.split('/').last],
      ['other.txt'],
    );
  });

  test('옮기거나 고쳐도 놓은 순서는 그대로다', () {
    final c = EditorController(
      _card.copyWith(front: [_text, _stroke, _sticker]),
    );
    c
      ..beginTransform(1)
      ..transform(_text.place(center: const Offset(5, 5)))
      ..endTransform()
      ..replace(_text.edit(text: '바꿈'))
      ..undo()
      ..redo();
    expect(c.items.map((i) => i.id), [1, 3, 2]);
  });

  test('지운 카드는 다시 저장하면 돌아오고, 안 쓰는 사진만 정리한다', () async {
    final library = await testLibrary(dir);
    for (final name in ['photo_a.jpg', 'photo_old.jpg', 'cutout_1.png']) {
      await File('${dir.path}/$name').writeAsBytes([1]);
    }
    await library.save(_card);
    await library.delete(_card);
    expect(library.cards, isEmpty);
    await library.save(_card);
    await library.load();
    expect(library.cards, hasLength(1));
    expect(dir.listSync().map((f) => f.uri.pathSegments.last).toSet(), {
      'photo_a.jpg',
      'cutout_1.png',
    });
  });

  test('실행 취소는 면마다 따로고, 옮기기 한 번은 한 단계다', () {
    final c = EditorController(_card)..add(_stroke);
    c.flip();
    expect(c.canUndo, isFalse);
    c
      ..add(_text)
      ..beginTransform(1)
      ..transform(_text.place(center: const Offset(10, 10)))
      ..transform(_text.place(center: const Offset(20, 20)))
      ..endTransform();
    c.undo();
    expect((c.items.single as TextItem).center, _text.center);
    c.redo();
    expect((c.items.single as TextItem).center, const Offset(20, 20));
    c
      ..undo()
      ..undo();
    expect(c.items, isEmpty);
    expect(c.card.front, hasLength(1));
  });

  test('휴지통에 버린 것은 되돌리면 옮기기 전 자리로 돌아온다', () {
    final c = EditorController(_card.copyWith(front: [_text]))
      ..beginTransform(1)
      ..transform(_text.place(center: const Offset(196, 774)))
      ..removeTransformed(1);
    expect(c.items, isEmpty);
    c.undo();
    expect((c.items.single as TextItem).center, _text.center);
  });

  test('돌리고 키운 것도 보이는 자리를 눌러야 잡힌다', () {
    final item = _sticker.place(rotation: 1.2, scale: 2);
    const inside = Offset(50, 40);
    expect(hitTest([item], toCanvas(item, inside)), item);
    expect(hitTest([item], toCanvas(item, const Offset(90, 0))), isNull);
    expect(
      (toLocal(item, toCanvas(item, inside)) - inside).distance < .01,
      true,
    );
  });

  testWidgets('오린 사진은 모양 바깥이 투명하다', (tester) async {
    await tester.runAsync(() async {
      final photo = await solidImage(300, 400, const Color(0xFFFF0000));
      final result = await renderCutout(
        photo,
        const Size(300, 400),
        Path()..addOval(const Rect.fromLTWH(50, 50, 200, 200)),
      );
      final codec = await instantiateImageCodec(result.png);
      final image = (await codec.getNextFrame()).image;
      final pixels = (await image.toByteData())!;
      int alpha(int x, int y) => pixels.getUint8((y * image.width + x) * 4 + 3);
      expect(alpha(2, 2), 0);
      expect(alpha(image.width ~/ 2, image.height ~/ 2), 255);
    });
  });
}

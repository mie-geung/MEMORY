import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory/src/app.dart';
import 'package:memory/src/l10n/app_localizations.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/render/card_assets.dart';
import 'package:memory/src/render/cutout.dart';
import 'package:memory/src/render/export.dart';
import 'package:memory/src/render/replay.dart';
import 'package:memory/src/render/side_painter.dart';
import 'package:memory/src/screens/cutout_page.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/widgets/film_strip.dart';

import 'support.dart';

StrokeItem _scribble(int id, int points, {int msPerPoint = 8}) => StrokeItem(
  id,
  color: const Color(0xFF111111),
  width: 5,
  points: [
    for (var i = 0; i < points; i++)
      StrokePoint(
        Offset(
          196 + 150 * math.sin(i * 0.07 + id),
          426 + 300 * math.cos(i * 0.031 + id),
        ),
        i * msPerPoint,
      ),
  ],
);

const _text = TextItem(
  500,
  text: '고마워,\n내일도 👨‍👩‍👧 같이',
  color: Color(0xFF2F6FE4),
  center: Offset(196, 300),
  rotation: -0.2,
);

PhotoCard _card(List<CardItem> items, {String id = 'a'}) => PhotoCard(
  id: id,
  photo: 'photo_$id.jpg',
  createdAt: DateTime(2026, 12, 22),
  updatedAt: DateTime(2026, 12, 22),
  isDraft: false,
  front: items,
  back: items,
);

Future<Uint8List> _pixels(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(393, 852);
  return (await image.toByteData())!.buffer.asUint8List();
}

Future<Uint8List> _replayAt(PhotoCard card, CardAssets assets, double t) =>
    _pixels(
      (c) => ReplayPainter(
        card,
        CardSide.back,
        assets,
        ReplayPlan(card.back),
        AlwaysStoppedAnimation(t),
      ).paint(c, canvasSize),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('시간표', () {
    test('점 20,000개도 5초 안에 끝나고, 적으면 1.2초보다 짧지 않다', () {
      final heavy = ReplayPlan([
        for (var i = 0; i < 200; i++) _scribble(i, 100),
      ]);
      expect(heavy.duration, const Duration(seconds: 5));
      expect(
        ReplayPlan([_scribble(1, 3)]).duration,
        const Duration(milliseconds: 1200),
      );
      expect(ReplayPlan(const []).duration, Duration.zero);
      expect(ReplayPlan(const [UnknownItem(null)]).duration, Duration.zero);
    });

    test('그린 순서대로 나오고, 나온 것은 줄어들지 않고, 끝에는 모두 나온다', () {
      final items = [_scribble(1, 50), _text, _scribble(2, 1)];
      final plan = ReplayPlan(items);
      final last = List.filled(items.length, 0.0);
      for (var ms = 0; ms <= plan.duration.inMilliseconds; ms += 10) {
        for (var i = 0; i < items.length; i++) {
          final p = plan.progress(i, ms.toDouble());
          expect(p, inInclusiveRange(last[i], 1));
          if (i > 0 && p > 0) expect(last[i - 1], 1);
          last[i] = p;
        }
      }
      final end = plan.duration.inMilliseconds.toDouble();
      expect([
        for (var i = 0; i < items.length; i++) plan.progress(i, end),
      ], everyElement(1));
    });

    test('멈춘 시간은 건너뛰고, 시각이 뒤죽박죽이어도 괜찮다', () {
      StrokeItem stroke(List<int> ms) => StrokeItem(
        1,
        color: const Color(0xFF111111),
        width: 4,
        points: [
          for (final (i, t) in ms.indexed) StrokePoint(Offset(i * 9, 9), t),
        ],
      );
      final paused = ReplayPlan([
        stroke([0, 1000, 60000, 61000]),
      ]);
      expect(paused.duration, const Duration(milliseconds: 1200));
      final odd = ReplayPlan([
        stroke([500, 100, -5, 90]),
      ]);
      expect(odd.progress(0, 600), inInclusiveRange(0, 1));
      expect(ReplayPlan([stroke([])]).progress(0, 9999), 1);
    });
  });

  test('끝 모습은 원래 카드와 똑같은 그림이고, 처음은 빈 종이다', () async {
    final assets = CardAssets();
    final card = _card([
      for (var i = 0; i < 200; i++) _scribble(i, 100),
      _text,
    ]);
    final whole = await _pixels(
      (c) => paintSide(c, card, CardSide.back, assets),
    );
    final empty = await _pixels(
      (c) => paintSide(c, _card(const []), CardSide.back, assets),
    );
    expect(await _replayAt(card, assets, 1), whole);
    expect(await _replayAt(card, assets, 0), empty);
    final middle = await _replayAt(card, assets, 0.5);
    expect(middle, isNot(whole));
    expect(middle, isNot(empty));
  });

  test('사진첩에 저장하는 그림은 1179×2556이고 화면과 같은 그림이다', () async {
    final assets = CardAssets();
    final card = _card([_scribble(1, 400), _text]);
    final png = await exportSide(card, CardSide.back, assets);
    final codec = await ui.instantiateImageCodec(png);
    final saved = (await codec.getNextFrame()).image;
    expect((saved.width, saved.height), (1179, 2556));

    final recorder = ui.PictureRecorder();
    SidePainter(
      card,
      CardSide.back,
      assets,
    ).paint(Canvas(recorder), const Size(1179, 2556));
    final screen = await recorder.endRecording().toImage(1179, 2556);
    expect(
      (await saved.toByteData())!.buffer.asUint8List(),
      (await screen.toByteData())!.buffer.asUint8List(),
    );
  });

  test('물건만 오리면 물건 둘레에만 흰 테두리가 생긴다', () async {
    const view = Size(300, 400);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawCircle(
      const Offset(300, 400),
      100,
      Paint()..color = const Color(0xFFFF0000),
    );
    final object = await recorder.endRecording().toImage(600, 800);
    final area = (await opaqueArea(object, view))!;
    expect(area.center, within(distance: 1, from: const Offset(150, 200)));
    expect(area.width, moreOrLessEquals(100, epsilon: 1));

    final cut = await renderObject(object, view, area);
    final codec = await ui.instantiateImageCodec(cut.png);
    final image = (await codec.getNextFrame()).image;
    final data = (await image.toByteData())!;
    Color at(double x, double y) {
      final i =
          ((y * image.height).round() * image.width +
              (x * image.width).round()) *
          4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }

    expect(at(.5, .5), const Color(0xFFFF0000));
    // 물건 바로 바깥 2만큼은 테두리, 모서리는 투명하다.
    expect(at((16 - 2) / cut.size.width, .5), const Color(0xFFFFFFFF));
    expect(at(.02, .02).a, 0);

    final nothing = await solidImage(60, 80, const Color(0x00000000));
    expect(await opaqueArea(nothing, view), isNull);
  });

  test('사진 가장자리에 닿은 물건도 그림자가 사방으로 부드럽게 사라진다', () async {
    const view = Size(300, 400);
    final object = await solidImage(600, 800, const Color(0xFFFF0000));
    final cut = await renderObject(object, view, Offset.zero & view);
    final codec = await ui.instantiateImageCodec(cut.png);
    final image = (await codec.getNextFrame()).image;
    final data = (await image.toByteData())!;
    int alpha(double x, double y) =>
        data.getUint8((y.round() * image.width + x.round()) * 4 + 3);
    final w = image.width - 1.0, h = image.height - 1.0;
    // 물건에서 6만큼 떨어진 곳은 그림자가 있고, 15만큼 떨어진 곳은 거의 없다.
    for (final (name, near, far) in [
      ('왼쪽', alpha(30, h / 2), alpha(3, h / 2)),
      ('오른쪽', alpha(w - 30, h / 2), alpha(w - 3, h / 2)),
      ('아래', alpha(w / 2, h - 30), alpha(w / 2, h - 3)),
    ]) {
      expect(near, greaterThan(1), reason: name);
      expect(far, lessThanOrEqualTo(1), reason: name);
      expect(near, lessThan(30), reason: name);
    }
    expect(alpha(w / 2, 3), 0);
  });

  test('한 획이 20,000점이어도 한 장면을 빨리 준비한다', () async {
    final assets = CardAssets();
    final card = _card([_scribble(1, 20000)]);
    final plan = ReplayPlan(card.back);
    expect(plan.duration, const Duration(seconds: 5));
    final times = <int>[];
    for (var i = 0; i <= 300; i++) {
      final watch = Stopwatch()..start();
      final recorder = ui.PictureRecorder();
      ReplayPainter(
        card,
        CardSide.back,
        assets,
        plan,
        AlwaysStoppedAnimation(i / 300),
      ).paint(Canvas(recorder), canvasSize);
      recorder.endRecording().dispose();
      times.add(watch.elapsedMicroseconds);
    }
    final sorted = [...times]..sort();
    debugPrint(
      '준비 시간(us): 가운데 ${sorted[150]}, 95% ${sorted[285]}, 최대 ${sorted.last}',
    );
    expect(sorted[150], lessThan(8000), reason: '한 장면은 16ms 안에 끝나야 한다');
  });

  group('화면', () {
    late Directory dir;
    late TestLibrary library;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('memory');
      library = await testLibrary(dir);
    });
    tearDown(() => dir.delete(recursive: true));

    Future<void> settle(WidgetTester tester, [int times = 4]) async {
      for (var i = 0; i < times; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    /// 진짜 시간이 걸리는 일(그림 읽기와 만들기)이 끝나 [finder]가 보일 때까지.
    Future<void> until(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(finder, findsOneWidget);
    }

    void phone(WidgetTester tester) {
      tester.view
        ..physicalSize = const Size(1179, 2556)
        ..devicePixelRatio = 3
        ..padding = const FakeViewPadding(top: 177, bottom: 102);
      tester.platformDispatcher.localesTestValue = [const Locale('ko')];
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    }

    /// 카드 하나를 크게 연다. 앞뒤 모두 5초짜리다.
    Future<void> open(WidgetTester tester) async {
      phone(tester);
      await tester.runAsync(() async {
        final png = await solidPng(30, 60, const Color(0xFF336699));
        await File('${dir.path}/photo_a.jpg').writeAsBytes(png);
        await library.save(
          _card([for (var i = 0; i < 20; i++) _scribble(i, 100)]),
        );
      });
      await tester.pumpWidget(
        MemoryApp(
          library: library,
          friends: library.friends,
          mail: library.mail,
        ),
      );
      await tester.pump();
      await tester.tapAt(const Offset(196, 400));
      await settle(tester);
    }

    final playing = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is ReplayPainter,
    );

    testWidgets('열면 다시 그려지고, 5초 뒤에는 끝난다', (tester) async {
      await open(tester);
      await until(tester, playing);
      await tester.pump(); // 재생 시계는 첫 화면부터 간다
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 16));
      expect(playing, findsNothing);
      await tester.tap(find.text('다시 보기'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(playing, findsOneWidget);
      await tester.tapAt(const Offset(196, 400));
      await tester.pump();
      expect(playing, findsNothing, reason: '누르면 바로 끝 모습');
    });

    testWidgets('재생 중에 뒤집으면 뒷면이 그려지고, 돌아온 앞면은 끝 모습이다', (tester) async {
      await open(tester);
      await until(tester, playing);
      await tester.tap(find.text('뒷면'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(playing, findsNothing, reason: '넘어가는 중');
      await settle(tester);
      expect(find.text('앞면'), findsOneWidget);
      expect(playing, findsOneWidget);
      await tester.tap(find.text('앞면'));
      await settle(tester);
      expect(playing, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('재생 중에 나가거나 전화가 와도 이상이 없다', (tester) async {
      await open(tester);
      await until(tester, playing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(playing, findsNothing);
      await tester.tap(find.text('다시 보기'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('닫기'));
      await settle(tester);
      expect(find.text('내 사진'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('동작 줄이기가 켜져 있으면 바로 끝 모습이고, 누르면 하나씩 나타난다', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      expect(playing, findsNothing);
      await tester.tap(find.text('뒷면'));
      await settle(tester);
      expect(playing, findsNothing);
      // 직접 누르면 움직이지 않고 하나씩 나타난다.
      await tester.tap(find.text('다시 보기'));
      await tester.pump();
      expect(playing, findsOneWidget);
      await tester.pumpAndSettle();
      expect(playing, findsNothing);
    });

    testWidgets('저장하면 앞뒤 두 장이 사진첩으로 가고, 거절하면 설정을 안내한다', (tester) async {
      const channel = MethodChannel('gal');
      var denied = false;
      final saved = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (denied) throw PlatformException(code: 'PERMISSION_DENIED');
        if (call.method == 'putImageBytes') saved.add(call.arguments);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await open(tester);
      await until(tester, playing);
      await tester.tap(find.text('저장'));
      await until(tester, find.text('앞면과 뒷면을 사진첩에 저장했어요'));
      expect(saved, hasLength(2));
      denied = true;
      await tester.tap(find.text('저장'));
      await until(tester, find.textContaining('사진첩에 저장할 수 없어요'));
    });

    testWidgets('저장 도중에 닫아도 오려 붙인 사진이 빠지지 않는다', (tester) async {
      const channel = MethodChannel('gal');
      const red = Color(0xFFFF0000);
      final saved = <Uint8List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        // 사진첩에 넣는 데 시간이 걸린다.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (call.method == 'putImageBytes') {
          saved.add((call.arguments as Map)['bytes'] as Uint8List);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      phone(tester);
      await tester.runAsync(() async {
        await File('${dir.path}/photo_a.jpg')
            .writeAsBytes(await solidPng(30, 60, const Color(0xFF336699)));
        await File('${dir.path}/cutout_1.png')
            .writeAsBytes(await solidPng(100, 100, red));
        await library.save(
          _card(const [
            StickerItem(
              1,
              file: 'cutout_1.png',
              size: Size(100, 100),
              center: Offset(196, 426),
            ),
          ]),
        );
      });
      await tester.pumpWidget(
        MemoryApp(
          library: library,
          friends: library.friends,
          mail: library.mail,
        ),
      );
      await tester.pump();
      await tester.tapAt(const Offset(196, 400));
      await settle(tester);
      await until(tester, playing);
      await tester.tap(find.text('저장'));
      await tester.pump();
      await tester.tap(find.text('닫기'));
      await settle(tester);
      expect(find.text('닫기'), findsNothing);
      for (var i = 0; i < 100 && saved.length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(saved, hasLength(2));
      await tester.runAsync(() async {
        for (final png in saved) {
          final codec = await ui.instantiateImageCodec(png);
          final image = (await codec.getNextFrame()).image;
          final data = (await image.toByteData())!;
          final middle = (1278 * image.width + 588) * 4;
          expect(data.buffer.asUint8List(middle, 4), [255, 0, 0, 255]);
        }
      });
      expect(tester.takeException(), isNull);
    });

    testWidgets("'다시 보기'를 누른 채 뒤집고 떼어도 오류가 없다", (tester) async {
      phone(tester);
      await tester.runAsync(() async {
        await File('${dir.path}/photo_a.jpg')
            .writeAsBytes(await solidPng(30, 60, const Color(0xFF336699)));
        await library.save(
          _card([_scribble(1, 100)])
              .copyWith(back: [for (var i = 0; i < 9; i++) _scribble(i, 100)]),
        );
      });
      await tester.pumpWidget(
        MemoryApp(
          library: library,
          friends: library.friends,
          mail: library.mail,
        ),
      );
      await tester.pump();
      await tester.tapAt(const Offset(196, 400));
      await settle(tester);
      await until(tester, playing);
      final hold = await tester.startGesture(
        tester.getCenter(find.text('다시 보기')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('뒷면'), pointer: 7);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await hold.up();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      expect(find.text('앞면'), findsOneWidget);
    });

    for (final supported in [true, false]) {
      testWidgets("'물건만'은 되는 휴대폰에서만 보인다($supported)", (tester) async {
        const channel = MethodChannel('memory/object_cutter');
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isSupported') return supported;
          return null; // 물건이 없는 사진
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        phone(tester);
        final photo = File('${dir.path}/picked.png');
        await tester.runAsync(
          () async => photo.writeAsBytes(
            await solidPng(30, 60, const Color(0xFF336699)),
          ),
        );
        await tester.pumpWidget(
          LibraryScope(
            library: library,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              locale: const Locale('ko'),
              supportedLocales: const [Locale('ko')],
              home: CutoutPage(photoPath: photo.path),
            ),
          ),
        );
        await settle(tester, 15);
        if (!supported) return expect(find.text('물건만'), findsNothing);
        await tester.tap(find.text('물건만'));
        await until(tester, find.textContaining('물건을 찾지 못했어요'));
      });
    }

    for (final (name, size, padding, scale) in const [
      (
        '보통 iPhone',
        Size(393, 852),
        FakeViewPadding(top: 177, bottom: 102),
        1.0,
      ),
      ('작은 iPhone', Size(375, 667), FakeViewPadding(top: 60), 1.0),
      ('아주 작은 화면', Size(320, 568), FakeViewPadding(top: 60), 1.0),
      ('큰 글씨', Size(393, 852), FakeViewPadding(top: 177, bottom: 102), 1.3),
    ]) {
      testWidgets("첫 화면에서 '최근' 줄과 날짜가 + 단추에 가리지 않는다($name)", (tester) async {
        phone(tester);
        tester.view
          ..physicalSize = size * 3
          ..padding = padding
          ..viewPadding = padding;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.runAsync(() async {
          for (final id in ['a', 'b', 'c']) {
            await library.save(_card(const [], id: id));
          }
        });
        await tester.pumpWidget(
          MemoryApp(
            library: library,
            friends: library.friends,
            mail: library.mail,
          ),
        );
        await settle(tester);
        final strip = tester.getRect(find.byType(FilmStrip));
        final button = tester.getRect(find.byIcon(Icons.add));
        expect(strip.bottom, lessThanOrEqualTo(button.top));
        expect(strip.bottom, greaterThan(button.top - 40), reason: '빈자리도 없다');
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          for (final card in [...library.cards]) {
            await library.delete(card);
          }
        });
      });
    }

    testWidgets('최근 줄은 손을 떼면 한 장이 가운데에 멈춘다', (tester) async {
      phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FilmStrip(
              count: 30,
              itemBuilder: (_, i) =>
                  ColoredBox(key: ValueKey(i), color: const Color(0xFF336699)),
              labelOf: (i) => '$i번',
            ),
          ),
        ),
      );
      expect(find.text('0번'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(find.text('1번'), findsOneWidget);
      expect(
        tester.getCenter(find.byKey(const ValueKey(1))).dx,
        moreOrLessEquals(196.5, epsilon: 1),
      );
      await tester.fling(find.byType(PageView), const Offset(-200, 0), 3000);
      await tester.pumpAndSettle();
      final page = tester
          .widget<PageView>(find.byType(PageView))
          .controller!
          .page!;
      expect(page, greaterThan(3), reason: '세게 넘기면 여러 장을 지나간다');
      expect(page, moreOrLessEquals(page.roundToDouble(), epsilon: .01));
    });

    test('읽을 수 없는 카드를 지워도 되돌릴 수 있다', () async {
      final repository = await emptyRepository();
      final broken = _card(const []).toRow()..['front'] = '깨진 기록';
      await repository.restore({
        'cards': [broken],
      });
      final broke = Library(repository, library.files);
      await File('${dir.path}/photo_a.jpg').writeAsBytes([1]);
      await broke.load();
      final undo = await broke.delete(broke.cards.single);
      expect(broke.cards, isEmpty);
      await undo();
      expect(broke.cards.single.id, 'a');
      expect((await repository.delete('a'))['cards'], [
        {...broken, 'receipt': null},
      ]);
    });

    test('기록 파일이 없어져도 남은 사진은 정리하지 않고 카드로 돌아온다', () async {
      final photo = File('${dir.path}/photo_1797913295798696.jpg');
      await photo.writeAsBytes([1]);
      final db = await Directory.systemTemp.createTemp('memory_db');
      addTearDown(() => db.delete(recursive: true));
      final repository = await emptyRepository(
        '${db.path}/memory.db',
        library.files.leftoverCards,
      );
      final fresh = Library(repository, library.files);
      await fresh.load();
      expect(fresh.cards.single.photo, 'photo_1797913295798696.jpg');
      expect(photo.existsSync(), isTrue);

      // 이미 있던 기록이면 지운 카드의 사진은 되살리지 않는다.
      await fresh.delete(fresh.cards.single);
      final again = Library(
        await emptyRepository(
          '${db.path}/memory.db',
          library.files.leftoverCards,
        ),
        library.files,
      );
      await again.load();
      expect(again.cards, isEmpty);
      expect(photo.existsSync(), isFalse);
    });

    test('되살리다 멈추면 사진을 지우지 않고, 다음에 모두 되살린다', () async {
      final db = await Directory.systemTemp.createTemp('memory_db');
      addTearDown(() => db.delete(recursive: true));
      final path = '${db.path}/memory.db';
      final photos = [
        for (var i = 0; i < 5; i++)
          File('${dir.path}/photo_179791329579869$i.jpg'),
      ];
      for (final photo in photos) {
        await photo.writeAsBytes([1]);
      }
      // 파일을 읽지 못한 경우와, 카드를 넣다가 멈춘 경우.
      await expectLater(
        emptyRepository(path, () => throw const FileSystemException('EIO')),
        throwsA(anything),
      );
      await expectLater(
        emptyRepository(path, () async {
          final cards = await library.files.leftoverCards();
          return [...cards.take(2), cards.first];
        }),
        throwsA(anything),
      );
      expect(photos.every((f) => f.existsSync()), isTrue);

      final again = Library(
        await emptyRepository(path, library.files.leftoverCards),
        library.files,
      );
      await again.load();
      expect(again.cards, hasLength(5));
      expect(photos.every((f) => f.existsSync()), isTrue);
    });
  });
}

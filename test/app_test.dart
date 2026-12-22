import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory/src/app.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/render/side_painter.dart';
import 'package:memory/src/screens/viewer_page.dart';
import 'package:memory/src/theme/memory_colors.dart';
import 'package:memory/src/widgets/card_thumb.dart';
import 'package:memory/src/widgets/common.dart';
import 'package:memory/src/widgets/editor_canvas.dart';

import 'support.dart';

void main() {
  late Directory dir;
  late TestLibrary library;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('memory');
    library = await testLibrary(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> start(
    WidgetTester tester, {
    bool draft = true,
    Size size = const Size(1179, 2556),
    FakeViewPadding padding = const FakeViewPadding(top: 177, bottom: 102),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 3
      ..padding = padding;
    tester.platformDispatcher.localesTestValue = [const Locale('ko')];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.runAsync(() async {
      final png = await solidPng(30, 60, const Color(0xFF336699));
      await File('${dir.path}/photo_a.jpg').writeAsBytes(png);
      await library.save(
        PhotoCard(
          id: 'a',
          photo: 'photo_a.jpg',
          createdAt: DateTime(2026, 12, 20),
          updatedAt: DateTime(2026, 12, 20),
          isDraft: draft,
        ),
      );
    });
    await tester.pumpWidget(
      MemoryApp(library: library, friends: library.friends, mail: library.mail),
    );
    await tester.pump();
  }

  /// 파일과 DB는 진짜 시간으로 움직여서 잠깐 기다려 준다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<PhotoCard> saved(WidgetTester tester) async =>
      (await tester.runAsync(() => library.open('a')))!;

  testWidgets('사진이 없으면 사진 고르기와 아래 메뉴만 보인다', (tester) async {
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      MemoryApp(library: library, friends: library.friends, mail: library.mail),
    );
    expect(find.text('Pick a photo'), findsOneWidget);
    expect(find.text('Friends'), findsOneWidget);
    expect(find.text('Recent'), findsNothing);
  });

  testWidgets('그리고, 뒤집어서 쓰고, 완료하면 저장된다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);

    final canvas = find.byType(EditorCanvas);
    await tester.timedDragFrom(
      const Offset(80, 400),
      const Offset(200, 60),
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    expect((await saved(tester)).front, hasLength(1), reason: '저절로 저장된다');

    await tester.tap(find.bySemanticsLabel('뒤집기'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('글자'));
    await tester.pump();
    await tester.tapAt(tester.getCenter(canvas));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '고마워,');
    await tester.tap(find.text('완료').last);
    await settle(tester);
    await tester.tap(find.text('완료'));
    await settle(tester);

    final card = await saved(tester);
    expect(card.isDraft, isFalse);
    expect(card.front.single, isA<StrokeItem>());
    expect((card.back.single as TextItem).text, '고마워,');
    expect(find.byType(EditorCanvas), findsNothing);
  });

  testWidgets('길게 누르면 색 고리가 나오고, 밀어서 고른 색으로 그려진다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);

    final hold = await tester.startGesture(const Offset(200, 420));
    await tester.pump(const Duration(milliseconds: 600));
    // -113도에서 45도씩: 네 번째(빨강)는 오른쪽 위.
    await hold.moveTo(const Offset(260, 440));
    await hold.up();
    await tester.timedDragFrom(
      const Offset(80, 300),
      const Offset(120, 0),
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    final stroke = (await saved(tester)).front.single as StrokeItem;
    expect(stroke.color, const Color(0xFFFF383C));
  });

  testWidgets('선을 긋다 멈칫해도 고리가 열리지 않고 한 선으로 이어진다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    final pen = await tester.startGesture(const Offset(80, 300));
    await pen.moveTo(const Offset(120, 300));
    await tester.pump(const Duration(milliseconds: 900));
    await pen.moveTo(const Offset(200, 360));
    await tester.pump(const Duration(milliseconds: 900));
    await pen.moveTo(const Offset(260, 420));
    await pen.up();
    await settle(tester);
    final stroke = (await saved(tester)).front.single as StrokeItem;
    expect(stroke.points, hasLength(4));
    expect(stroke.color, MemoryColors.card);
  });

  testWidgets('크게 보기의 빈 곳을 누르거나 덜 넘기면 진동하지 않고, 면이 바뀌면 한 번 한다', (tester) async {
    await start(tester, draft: false);
    await tester.tapAt(const Offset(200, 420));
    await settle(tester);
    var haptics = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tapAt(const Offset(200, 420));
    await settle(tester);
    await tester.timedDragFrom(
      const Offset(200, 500),
      const Offset(0, -60),
      const Duration(milliseconds: 300),
    );
    await settle(tester);
    expect(haptics, 0);
    await tester.timedDragFrom(
      const Offset(200, 420),
      const Offset(-60, 0),
      const Duration(seconds: 1),
    );
    await settle(tester);
    expect(find.text('뒷면'), findsOneWidget);
    expect(haptics, 0);
    await tester.tap(find.text('뒷면'));
    await settle(tester);
    expect(find.text('앞면'), findsOneWidget);
    expect(haptics, 1);
  });

  /// [at]을 길게 눌러 고리를 띄우고 [path]를 따라 민 뒤, 그은 선을 돌려준다.
  Future<StrokeItem> drawAfterRing(
    WidgetTester tester,
    Offset at,
    List<Offset> path,
  ) async {
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    final hold = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 600));
    for (final p in path) {
      await hold.moveTo(p);
    }
    await hold.up();
    await tester.timedDragFrom(
      const Offset(80, 300),
      const Offset(120, 0),
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    return (await saved(tester)).front.single as StrokeItem;
  }

  testWidgets('화면 끝에서 고리가 옮겨져도 보이는 자리의 색이 골라진다', (tester) async {
    await start(tester);
    // 왼쪽 끝 40에서 누르면 고리 가운데는 90이다. 일곱 번째(파랑)는 127도.
    final blue =
        const Offset(90, 420) + Offset.fromDirection(127 * math.pi / 180, 68);
    final stroke = await drawAfterRing(tester, const Offset(40, 420), [
      const Offset(60, 440),
      blue,
    ]);
    expect(stroke.color, MemoryColors.pens[6]);
    expect(stroke.width, 4);
  });

  testWidgets('고리 밖에서 위아래로 밀면 색은 그대로고 굵기만 바뀐다', (tester) async {
    await start(tester);
    final stroke = await drawAfterRing(tester, const Offset(200, 420), [
      const Offset(270, 420),
      const Offset(320, 420),
      const Offset(320, 340),
    ]);
    expect(stroke.color, MemoryColors.card);
    expect(stroke.width, moreOrLessEquals(4 + 80 * 0.15));
  });

  testWidgets('고리 가운데로 돌아와 떼면 아무것도 바뀌지 않는다', (tester) async {
    await start(tester);
    final stroke = await drawAfterRing(tester, const Offset(200, 420), [
      const Offset(260, 440),
      const Offset(205, 420),
    ]);
    expect(stroke.color, MemoryColors.card);
    expect(stroke.width, 4);
  });

  /// 글자 [text]를 화면 [at]에 쓴다. 도구는 글자로 남는다.
  Future<void> write(WidgetTester tester, Offset at, String text) async {
    await tester.tap(find.bySemanticsLabel('글자'));
    await tester.pump();
    await tester.tapAt(at);
    await settle(tester);
    await tester.enterText(find.byType(TextField), text);
  }

  Future<void> finishWriting(WidgetTester tester) async {
    await tester.tap(find.text('완료').last);
    await settle(tester);
  }

  /// 두 손가락으로 [at]을 집어 [to]까지 끌고 놓는다.
  Future<void> pinch(WidgetTester tester, Offset at, Offset to) async {
    const gap = Offset(30, 0);
    final a = await tester.startGesture(at - gap, pointer: 11);
    final b = await tester.startGesture(at + gap, pointer: 12);
    for (final t in [0.3, 0.7, 1.0]) {
      await a.moveTo(Offset.lerp(at, to, t)! - gap);
      await b.moveTo(Offset.lerp(at, to, t)! + gap);
    }
    await a.up();
    await b.up();
    await settle(tester);
  }

  testWidgets('글자를 쓰는 도중 꺼져도 쓰던 글자가 남고, 다시 열면 이어 쓴다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await write(tester, const Offset(196, 400), '고마');
    await settle(tester);
    expect(((await saved(tester)).front.single as TextItem).text, '고마');

    // 잠깐 기다리지 않고 바로 앱을 내려도 마지막 글자까지 남는다.
    await tester.enterText(find.byType(TextField), '고마워');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(((await saved(tester)).front.single as TextItem).text, '고마워');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // 여기서 꺼졌다 켜진 것처럼 앱을 새로 띄운다.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MemoryApp(library: library, friends: library.friends, mail: library.mail),
    );
    await tester.pump();
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('글자'));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(const Offset(196, 400));
      await settle(tester);
    }
    expect(find.widgetWithText(TextField, '고마워'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '고마워요');
    await finishWriting(tester);
    expect(((await saved(tester)).front.single as TextItem).text, '고마워요');
  });

  testWidgets('지운 사진을 되돌리지 못하면 알리고 다시 되돌릴 수 있다', (tester) async {
    await start(tester, draft: false);
    await tester.longPress(find.byType(CardThumb));
    await tester.pumpAndSettle();
    await tester.tap(find.text('지우기'));
    await settle(tester);
    expect(library.cards, isEmpty);

    // 저장 공간이 없는 것처럼 기록을 막는다.
    await tester.runAsync(
      () => library.db.execute(
        'CREATE TRIGGER full BEFORE INSERT ON cards '
        "BEGIN SELECT RAISE(ABORT, 'full'); END",
      ),
    );
    await tester.tap(find.text('되돌리기'));
    await settle(tester);
    expect(find.textContaining('되돌리지 못했어요'), findsOneWidget);
    expect(library.cards, isEmpty);

    await tester.runAsync(() => library.db.execute('DROP TRIGGER full'));
    await tester.tap(find.text('되돌리기'));
    await settle(tester);
    expect(library.cards.single.id, 'a');
    expect(find.byType(CardThumb), findsOneWidget);
    expect(find.textContaining('되돌리지 못했어요'), findsNothing);
  });

  testWidgets('쓰다가 모두 지우면 글자가 남지 않고, 되돌리기는 한 번에 된다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await write(tester, const Offset(196, 400), '고마');
    await settle(tester);
    await tester.enterText(find.byType(TextField), '');
    await finishWriting(tester);
    expect((await saved(tester)).front, isEmpty);

    await tester.tapAt(const Offset(196, 400));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '하나');
    await settle(tester);
    await tester.enterText(find.byType(TextField), '하나 둘');
    await finishWriting(tester);
    await tester.tap(find.bySemanticsLabel('되돌리기'));
    await settle(tester);
    expect((await saved(tester)).front, isEmpty);
  });

  testWidgets('두 손가락으로 옮기다 휴지통 자리에서 놓아도 지워지지 않는다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await write(tester, const Offset(196, 400), '고마워');
    await finishWriting(tester);
    await pinch(tester, const Offset(196, 400), const Offset(196, 774));
    expect((await saved(tester)).front, hasLength(1));

    // 한 손가락으로 끌면 지워진다.
    await tester.tap(find.bySemanticsLabel('되돌리기'));
    await settle(tester);
    await tester.timedDragFrom(
      const Offset(196, 400),
      const Offset(0, 374),
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    expect((await saved(tester)).front, isEmpty);
  });

  testWidgets('모서리 점으로 키우다 휴지통 자리에서 놓아도 지워지지 않는다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await write(tester, const Offset(196, 400), '고마워');
    await finishWriting(tester);
    final item = (await saved(tester)).front.single as TextItem;
    final corner = toCanvas(item, frameOf(item).bottomRight);
    await tester.timedDragFrom(
      corner,
      const Offset(196, 774) - corner,
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    final after = (await saved(tester)).front.single as TextItem;
    expect(after.scale, greaterThan(1.5));
  });

  testWidgets('펜으로 그리다 집은 글자는 고리에서 색을 골라도 그대로다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    await write(tester, const Offset(196, 300), '고마워');
    await finishWriting(tester);
    await tester.tap(find.bySemanticsLabel('펜'));
    await settle(tester);
    await pinch(tester, const Offset(196, 300), const Offset(196, 330));
    final hold = await tester.startGesture(const Offset(200, 520));
    await tester.pump(const Duration(milliseconds: 600));
    await hold.moveTo(const Offset(260, 540));
    await hold.up();
    await settle(tester);
    final text = (await saved(tester)).front.single as TextItem;
    expect(text.color, MemoryColors.card);
  });

  testWidgets("저장이 느릴 때 '완료'를 두 번 눌러도 홈에서 멈춘다", (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    library.delay = const Duration(milliseconds: 400);
    await tester.tap(find.text('완료'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('완료'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
    }
    expect(find.byType(EditorCanvas), findsNothing);
    await tester.tap(find.text('나중에 보내기'));
    await settle(tester);
    expect(find.text('내 사진'), findsOneWidget);
  });

  testWidgets('저장할 수 없으면 물어보고 나갈 수 있다', (tester) async {
    await start(tester);
    await tester.tap(find.text('꾸미는 중'));
    await settle(tester);
    library.full = true;
    await tester.timedDragFrom(
      const Offset(80, 400),
      const Offset(200, 60),
      const Duration(milliseconds: 200),
    );
    await settle(tester);
    await tester.tap(find.text('닫기'));
    await settle(tester);
    await tester.tap(find.text('계속 꾸미기'));
    await settle(tester);
    expect(find.byType(EditorCanvas), findsOneWidget);

    await tester.tap(find.text('닫기'));
    await settle(tester);
    await tester.tap(find.text('나가기'));
    await settle(tester);
    expect(find.byType(EditorCanvas), findsNothing);
    expect(find.text('내 사진'), findsOneWidget);
  });

  testWidgets('카드를 읽지 못하면 안내와 다시 하기가 나온다', (tester) async {
    tester.platformDispatcher.localesTestValue = [const Locale('ko')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    var retried = 0;
    await tester.pumpWidget(StartFailedApp(onRetry: () => retried++));
    await tester.tap(find.text('다시 하기'));
    expect(retried, 1);
  });

  testWidgets('크게 보기에서 옆으로 밀면 뒷면이 나온다', (tester) async {
    await start(tester, draft: false);
    await tester.tapAt(const Offset(196, 400));
    await settle(tester);
    expect(find.text('뒷면'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-250, 0), 1200);
    await settle(tester);
    expect(find.text('앞면'), findsOneWidget);
  });

  testWidgets('화면이 짧은 휴대폰에서도 카드가 잘리지 않고 다 보인다', (tester) async {
    await start(
      tester,
      draft: false,
      size: const Size(1125, 2001),
      padding: const FakeViewPadding(top: 60),
    );
    await tester.tapAt(const Offset(180, 400));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final card = tester.getRect(
      find
          .descendant(
            of: find.byType(CardFit),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    expect(card.top, moreOrLessEquals(20), reason: '시계 아래에서 시작한다');
    expect(card.bottom, moreOrLessEquals(667));
    expect(card.center.dx, moreOrLessEquals(187.5));
    expect(
      card.width / card.height,
      moreOrLessEquals(393 / 852, epsilon: .001),
    );
    for (final text in ['닫기', '1 / 1', '뒷면', '꾸미기']) {
      final box = tester.getRect(find.text(text));
      expect(card.contains(box.topLeft), isTrue, reason: '$text은 카드 안에 있다');
      expect(card.contains(box.bottomRight), isTrue);
    }
    for (final shade in find.byType(PhotoShade).evaluate()) {
      expect(tester.getRect(find.byWidget(shade.widget)), card);
    }
  });

  testWidgets('글자를 크게 키워도 화면 끝에 붙지 않는다', (tester) async {
    tester.view
      ..physicalSize = const Size(375, 667)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MemoryApp(library: library, friends: library.friends, mail: library.mail),
    );
    for (final text in find.byType(Text).evaluate()) {
      final box = tester.getRect(find.byWidget(text.widget));
      expect(box.left, greaterThanOrEqualTo(24));
      expect(box.right, lessThanOrEqualTo(375 - 24));
    }
    expect(tester.takeException(), isNull);
  });

  for (final locale in ['ko', 'en']) {
    testWidgets('좁은 화면에서 글씨가 두 배여도 꾸미기가 넘치지 않는다 ($locale)', (tester) async {
      await start(tester, size: const Size(960, 1704));
      tester.platformDispatcher
        ..localesTestValue = [Locale(locale)]
        ..textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(tester);
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
      expect(find.byType(EditorCanvas), findsOneWidget);
      final (color, text, black, done) = locale == 'ko'
          ? ('색', '글자', '검정', '완료')
          : ('Color', 'Text', 'Black', 'Done');
      await tester.tap(find.bySemanticsLabel(RegExp('^$color, ')));
      await settle(tester);
      expect(find.bySemanticsLabel(black), findsOneWidget);
      await tester.tapAt(const Offset(160, 100));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel(text));
      await settle(tester);
      await tester.tap(find.text(done).last);
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  }
}

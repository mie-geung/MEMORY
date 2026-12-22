import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory/src/app.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/widgets/common.dart';
import 'package:memory/src/widgets/editor_canvas.dart';

import 'support.dart';

void main() {
  late Directory dir;
  late Library library;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('memory');
    library = await testLibrary(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<void> start(
    WidgetTester tester, {
    bool draft = true,
    Size size = const Size(1179, 2556),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 177, bottom: 102);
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
    await tester.pumpWidget(MemoryApp(library: library));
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

  testWidgets('사진이 없으면 사진 고르기만 보인다', (tester) async {
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(MemoryApp(library: library));
    expect(find.text('Pick a photo'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsNothing);
  });

  testWidgets('그리고, 뒤집어서 쓰고, 완료하면 저장된다', (tester) async {
    await start(tester);
    await tester.tap(find.text('쓰는 중'));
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
    await tester.tap(find.text('쓰는 중'));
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
    await start(tester, draft: false, size: const Size(1125, 2001));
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
    expect(card.height, moreOrLessEquals(667));
    expect(card.center.dx, moreOrLessEquals(187.5));
    expect(
      card.width / card.height,
      moreOrLessEquals(393 / 852, epsilon: .001),
    );
  });

  testWidgets('글자를 크게 키워도 화면 끝에 붙지 않는다', (tester) async {
    tester.view
      ..physicalSize = const Size(375, 667)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MemoryApp(library: library));
    for (final text in find.byType(Text).evaluate()) {
      final box = tester.getRect(find.byWidget(text.widget));
      expect(box.left, greaterThanOrEqualTo(24));
      expect(box.right, lessThanOrEqualTo(375 - 24));
    }
    expect(tester.takeException(), isNull);
  });
}

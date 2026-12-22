import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory/src/app.dart';

void main() {
  testWidgets('휴대폰 언어에 맞춰 한국어와 영어로 보인다', (tester) async {
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    tester.platformDispatcher.localesTestValue = [const Locale('ko')];
    await tester.pumpWidget(const MemoryApp());
    expect(find.text('사진 뒤에 한마디 적어 보세요'), findsOneWidget);

    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    await tester.pumpWidget(MemoryApp(key: UniqueKey()));
    await tester.pump();
    expect(find.text('Write on the back of a photo'), findsOneWidget);
  });

  testWidgets('글자를 크게 키워도 화면 끝에 붙지 않는다', (tester) async {
    tester.view
      ..physicalSize = const Size(375, 667)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const MemoryApp());
    final box = tester.getRect(find.byType(Text));
    expect(box.left, greaterThanOrEqualTo(24));
    expect(box.right, lessThanOrEqualTo(375 - 24));
    expect(tester.takeException(), isNull);
  });
}

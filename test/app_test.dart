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
}

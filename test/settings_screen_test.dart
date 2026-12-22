import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:memory/src/app.dart';
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/l10n/app_localizations.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/screens/backup_page.dart';
import 'package:memory/src/screens/home_page.dart';
import 'package:memory/src/screens/moved_page.dart';
import 'package:memory/src/screens/report_page.dart';
import 'package:memory/src/screens/settings_page.dart';
import 'package:memory/src/screens/start_page.dart';
import 'package:memory/src/screens/viewer_page.dart';
import 'package:memory/src/version.dart';
import 'package:memory/src/widgets/card_thumb.dart';
import 'package:memory/src/widgets/face.dart';
import 'package:memory/src/widgets/veil.dart';

import 'phones.dart';

/// 진짜 서버와 주고받을 수 있게 한다.
class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

final _photo = img.encodeJpg(img.Image(width: 300, height: 400));
const _push = MethodChannel('memory/push');
const _share = MethodChannel('dev.fluttercommunity.plus/share');

extension on Phone {
  String get uid => friends.office.me.uid;

  Future<CardInfo> throwTo(Phone to) async {
    final id = library.newId();
    await files.write('photo_$id.jpg', _photo);
    final now = DateTime.now();
    final card = PhotoCard(
      id: id,
      photo: 'photo_$id.jpg',
      createdAt: now,
      updatedAt: now,
      isDraft: false,
    );
    await library.save(card);
    await mail.send(card.info, [friends.find(to.uid)!]);
    await mail.flush();
    return card.info;
  }
}

void main() {
  _Binding();
  useServer();

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> shows(
    WidgetTester tester,
    Finder finder, {
    bool many = false,
  }) async {
    for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      finder,
      many ? findsWidgets : findsOneWidget,
      reason:
          '${[for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText()]}',
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await shows(tester, find.text(text), many: true);
    await tester.ensureVisible(find.text(text).last);
    await tester.pump();
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  Future<void> show(
    WidgetTester tester,
    Phone phone, {
    Locale locale = const Locale('ko'),
    Size size = const Size(1179, 2556),
    double ratio = 3,
    double textScale = 1,
    Stream<Uri> links = const Stream.empty(),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = ratio;
    tester.platformDispatcher
      ..localesTestValue = [locale]
      ..textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    Widget app() => MemoryApp(
      key: UniqueKey(),
      library: phone.library,
      friends: phone.friends,
      mail: phone.mail,
      keeper: phone.keeper,
      links: links,
    );
    phone.onRestart = () => runApp(app());
    await tester.pumpWidget(app());
    await settle(tester);
  }

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(
      find.descendant(of: find.byType(HomePage), matching: find.byType(Face)),
    );
    await settle(tester);
    await shows(tester, find.byType(SettingsPage));
  }

  Future<T> real<T>(WidgetTester tester, Future<T> Function() work) async =>
      (await tester.runAsync(work)) as T;

  /// 서로 친구인 두 사람. 앞사람의 화면을 시험한다.
  Future<(Phone, Phone)> pair(WidgetTester tester) => real(tester, () async {
    final a = await newPhone('하늘'), b = await newPhone('민지');
    await befriend(a, b);
    await b.friends.sync();
    return (a, b);
  });

  void answer(MethodChannel channel, Object? Function(MethodCall) answer) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => answer(call));
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
  }

  test('설정에 보이는 버전은 pubspec과 같다', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $appVersion+'),
    );
  });

  testWidgets('이름을 바꾸면 친구에게도 바뀐 이름이 보인다', (tester) async {
    final (me, minji) = await pair(tester);
    await show(tester, me);
    await openSettings(tester);
    await tap(tester, '이름과 사진 바꾸기');
    await tester.enterText(find.byType(TextField), '씨발');
    await tester.pump();
    await tap(tester, '완료');
    await shows(tester, find.text('이 이름은 쓸 수 없어요'));
    expect(me.friends.me!.name, '하늘');
    await tester.enterText(find.byType(TextField), ' 바다 ');
    await tester.pump();
    await tap(tester, '완료');
    await shows(tester, find.byType(SettingsPage));
    await shows(tester, find.text('바다'));
    await real(tester, () async {
      for (var i = 0; i < 50 && minji.names.single != '바다'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await minji.mail.sync();
      }
    });
    expect(minji.names, ['바다']);
  });

  testWidgets('알림은 아직 묻지 않았으면 묻고, 거절했으면 휴대폰 설정을 연다', (tester) async {
    final (me, _) = await pair(tester);
    final calls = <String>[];
    var asked = false;
    answer(_push, (call) {
      calls.add(call.method);
      switch (call.method) {
        case 'start':
          return {
            'canAsk': false,
            'opened': false,
            'on': false,
            'asked': asked,
          };
        case 'ask':
          asked = true;
          return false;
      }
      return null;
    });
    final opened = <Object?>[];
    answer(const MethodChannel('plugins.flutter.io/url_launcher'), (call) {
      opened.add((call.arguments as Map)['url']);
      return true;
    });
    await show(tester, me);
    await openSettings(tester);
    await shows(tester, find.text('꺼짐'));
    await tap(tester, '알림');
    expect(calls, contains('ask'));
    expect(opened, isEmpty);
    calls.clear();
    await tap(tester, '알림');
    expect(calls, isNot(contains('ask')));
    expect(opened, ['app-settings:']);
  });

  testWidgets("'열어 봤어요'를 켠 친구가 열면 보낸 사진에 보인다", (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () async {
      await minji.mail.setTellSeen(true);
      await me.throwTo(minji);
      await minji.mail.sync();
      await minji.library.markSeen(minji.library.received.single);
      await minji.mail.tell();
      await me.mail.sync();
    });
    await show(tester, me);
    await tap(tester, '내 사진');
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await shows(tester, find.textContaining('열어 봤어요: 민지'));
    await tap(tester, '닫기');
    await openSettings(tester);
    expect(me.friends.tellSeen, isFalse);
    await tester.tap(find.byType(CupertinoSwitch));
    await settle(tester);
    expect(me.friends.tellSeen, isTrue);
  });

  testWidgets('차단한 사람을 보고 푼다', (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () => me.friends.block(me.friends.friends.single));
    await show(tester, me);
    await openSettings(tester);
    await shows(tester, find.text('1명'));
    await tap(tester, '차단한 사람');
    await shows(tester, find.text('민지'));
    await tap(tester, '차단 풀기');
    await shows(tester, find.text('차단한 사람이 없어요'));
    expect(me.friends.blocked, isEmpty);
    expect(minji.uid, isNotEmpty);
  });

  testWidgets('첫 사진은 흐리게 도착하고, 눌러야 열린다', (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () => minji.throwTo(me));
    await show(tester, me);
    await shows(tester, find.text('첫 사진이 도착했어요'));
    expect(tester.widget<CardThumb>(find.byType(CardThumb).last).blurred, true);
    await tap(tester, '나중에');
    expect(me.library.received.single.isNew, isTrue);
    expect(tester.widget<CardThumb>(find.byType(CardThumb).last).blurred, true);
    await tester.tap(find.byType(CardThumb).last);
    await settle(tester);
    // 흐린 사진을 직접 골라 눌렀으므로 다시 묻지 않는다.
    expect(find.byType(Veil), findsNothing);
    expect(me.library.received.single.isNew, isFalse);
    await tap(tester, '닫기');
    expect(
      tester.widget<CardThumb>(find.byType(CardThumb).last).blurred,
      isFalse,
    );
  });

  testWidgets('민감할 수 있는 사진은 열어 보겠다고 할 때까지 가린다', (tester) async {
    final (me, minji) = await pair(tester);
    me.sensitive = true;
    await real(tester, () => minji.throwTo(me));
    await show(tester, me);
    await tap(tester, '열어 보기');
    await shows(tester, find.text('민감할 수 있는 사진이에요'));
    expect(find.text('반응'), findsNothing);
    expect(find.bySemanticsLabel('더 보기'), findsNothing);
    // 가린 채로는 뒤집히지 않고, 본 것으로 적지도 않는다.
    await tester.drag(find.byType(Veil), const Offset(-250, 0));
    await settle(tester);
    expect(me.library.received.single.isNew, isTrue);
    await tap(tester, '사진 보기');
    expect(find.byType(Veil), findsNothing);
    await shows(tester, find.text('반응'));
    expect(me.library.received.single.isNew, isFalse);
  });

  group('신고', () {
    testWidgets('열쇠가 없는 빌드에서는 보낼 수 없다고 하고 지우지 않는다', (tester) async {
      final (me, minji) = await pair(tester);
      await real(tester, () => minji.throwTo(me));
      await show(tester, me);
      await tap(tester, '열어 보기');
      await tester.tap(find.bySemanticsLabel('더 보기'));
      await settle(tester);
      await tap(tester, '신고하기');
      await shows(tester, find.text('무엇이 문제인가요'));
      // 고르고 동의하기 전에는 보낼 수 없다.
      await tap(tester, '신고하기');
      await tap(tester, '광고나 사기예요');
      await tap(tester, '이 사진을 운영자에게 보내요');
      await tap(tester, '신고하기');
      await shows(tester, find.text('지금은 신고를 보낼 수 없어요'));
      expect(me.library.received, hasLength(1));
    });

    testWidgets('보내면 사진을 지우고 차단할지 묻는다', (tester) async {
      final (me, minji) = await pair(tester);
      await real(tester, () => minji.throwTo(me));
      await show(tester, me);
      await tap(tester, '나중에');
      final info = me.library.received.single;
      final card = await real(tester, () => me.library.open(info.id));
      final key = encodeId(minji.friends.office.me.boxPublic);
      unawaited(
        Navigator.push(
          tester.element(find.byType(HomePage)),
          MaterialPageRoute<void>(
            builder: (_) => ReportPage(
              card: card!,
              original: info,
              from: minji.uid,
              name: '민지',
              reportKey: key,
            ),
          ),
        ),
      );
      await settle(tester);
      await tap(tester, '성적인 내용이에요');
      await tap(tester, '이 사진을 운영자에게 보내요');
      await tap(tester, '신고하기');
      await shows(tester, find.text('신고했어요'));
      expect(me.wire.sent, contains('POST /v1/reports'));
      expect(me.library.received, isEmpty);
      await tap(tester, '차단하기');
      await shows(tester, find.byType(HomePage));
      expect(me.friends.blocked.single.shownName, '민지');
    });
  });

  testWidgets('사진에서 바로 차단한다', (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () => minji.throwTo(me));
    await show(tester, me);
    await tap(tester, '열어 보기');
    await tester.tap(find.bySemanticsLabel('더 보기'));
    await settle(tester);
    await tap(tester, '차단하기');
    await shows(tester, find.text('민지님을 차단할까요?'));
    await tap(tester, '차단하기');
    await shows(tester, find.byType(ViewerPage));
    expect(me.friends.blocked, hasLength(1));
    // 내가 만든 사진에는 신고도 차단도 없다.
    expect(me.library.received, hasLength(1));
  });

  testWidgets('백업 파일을 만들어 다른 휴대폰에서 가져오고, 옛 휴대폰은 멈춘다', (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () => minji.throwTo(me));
    File? kept;
    answer(_share, (call) {
      final paths = (call.arguments as Map)['paths'] as List;
      kept = File(paths.single as String).copySync('${world.path}/kept.memory');
      return 'com.apple.CloudDocsUI.MobileDocumentsFileProvider';
    });
    await show(tester, me);
    await tap(tester, '나중에');
    await openSettings(tester);
    await tap(tester, '백업 만들기');
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, 'secret-12');
    await tester.enterText(fields.last, 'secret-13');
    await tester.pump();
    await tap(tester, '백업 파일 만들기');
    await shows(tester, find.text('두 비밀번호가 달라요'));
    expect(kept, isNull);
    await tester.enterText(fields.last, 'secret-12');
    await tester.pump();
    await tap(tester, '백업 파일 만들기');
    await shows(tester, find.text('백업 파일을 만들었어요. 비밀번호를 꼭 기억해 주세요.'));

    final next = await real(tester, () async {
      final phone = Phone('새 휴대폰');
      await phone.open();
      addTearDown(phone.close);
      return phone;
    });
    await show(tester, next);
    await shows(tester, find.byType(StartPage));
    await shows(tester, find.text('백업에서 가져오기'));
    unawaited(
      Navigator.push(
        tester.element(find.byType(StartPage)),
        MaterialPageRoute<void>(builder: (_) => RestorePage(file: kept!)),
      ),
    );
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'secret-99');
    await tester.pump();
    await tap(tester, '가져오기');
    await shows(tester, find.text('비밀번호가 맞지 않아요'));
    await tester.enterText(find.byType(TextField), 'secret-12');
    await tester.pump();
    await tap(tester, '가져오기');
    await shows(tester, find.byType(HomePage));
    expect(next.library.received, hasLength(1));
    expect(next.names, ['민지']);
    await real(tester, () => minji.throwTo(next));
    unawaited(next.mail.sync());
    await settle(tester);
    expect(next.library.received, hasLength(2));

    await show(tester, me);
    await shows(tester, find.byType(MovedPage));
    await tap(tester, '사진 보기');
    await shows(tester, find.byType(HomePage));
    expect(me.library.received, hasLength(1));
  });

  testWidgets('모두 지우면 처음 화면으로 돌아간다. 서버에 닿지 않으면 지우지 않는다', (tester) async {
    final (me, minji) = await pair(tester);
    await real(tester, () => minji.throwTo(me));
    await show(tester, me);
    await tap(tester, '나중에');
    await openSettings(tester);
    me.wire.offline = true;
    await tap(tester, '모두 지우기');
    await tap(tester, '모두 지우기');
    await shows(tester, find.byType(SettingsPage));
    expect(me.library.received, hasLength(1));
    me.wire.offline = false;
    ScaffoldMessenger.of(tester.element(find.byType(SettingsPage)))
        .removeCurrentSnackBar();
    await tap(tester, '모두 지우기');
    await tap(tester, '모두 지우기');
    await shows(tester, find.byType(StartPage));
    expect(me.library.cards, isEmpty);
    expect(me.wire.sent, contains('DELETE /v1/me'));
  });

  for (final (name, locale) in [
    ('한국어', const Locale('ko')),
    ('영어', const Locale('en')),
  ]) {
    testWidgets('작은 화면과 큰 글씨에서도 넘치지 않는다 ($name)', (tester) async {
      final (me, minji) = await pair(tester);
      me.sensitive = true;
      await real(tester, () => minji.throwTo(me));
      await show(
        tester,
        me,
        locale: locale,
        size: const Size(640, 1136),
        ratio: 2,
        textScale: 1.4,
      );
      final ko = locale.languageCode == 'ko';
      await tap(tester, ko ? '나중에' : 'Not now');
      await openSettings(tester);
      final context = tester.element(find.byType(SettingsPage));
      final info = me.library.received.single;
      final card = await real(tester, () => me.library.open(info.id));
      for (final page in [
        const ProfilePage(),
        const BlockedPage(),
        const CutoutsPage(),
        const BackupPage(),
        RestorePage(file: File('none')),
        MovedPage(onLook: () {}),
        ReportPage(card: card!, original: info, from: minji.uid, name: '민지'),
        ViewerPage(cardId: info.id),
      ]) {
        final route = MaterialPageRoute<void>(builder: (_) => page);
        unawaited(Navigator.push(context, route));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '${page.runtimeType}');
        Navigator.removeRoute(context, route);
        await settle(tester);
      }
    });
  }

  testWidgets('처음 이름에도 심한 욕설은 쓸 수 없다', (tester) async {
    final phone = await real(tester, () async {
      final phone = Phone('새 사람');
      await phone.open();
      addTearDown(phone.close);
      return phone;
    });
    await show(tester, phone);
    await tester.enterText(find.byType(TextField), '씨발');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await shows(tester, find.text('이 이름은 쓸 수 없어요'));
    await shows(tester, find.byType(TextField));
  });

  testWidgets('시작하면 동의하는 글은 주소가 있을 때만 나오고, 누르면 열린다', (tester) async {
    final opened = <String>[];
    answer(const MethodChannel('plugins.flutter.io/url_launcher'), (call) {
      opened.add((call.arguments as Map)['url'] as String);
      return true;
    });
    Future<void> put(TermsLine line) => tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: line),
      ),
    );
    await put(const TermsLine());
    expect(find.byType(Text), findsNothing);
    await put(
      const TermsLine(
        terms: 'https://memory.example/terms',
        privacy: 'https://memory.example/privacy',
      ),
    );
    await tester.tap(find.text('이용 약관'));
    await tester.tap(find.text('개인정보 처리방침'));
    await tester.pump();
    expect(opened, [
      'https://memory.example/terms',
      'https://memory.example/privacy',
    ]);
  });
}

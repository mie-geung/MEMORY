import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:memory/src/app.dart';
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/crypto/intro.dart';
import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/state/friends.dart';
import 'package:memory/src/state/library.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sodium/sodium.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:memory/src/data/mail_repository.dart';
import 'package:memory/src/state/mail.dart';

import 'support.dart';

void main() {
  late Sodium sodium;
  late Directory dir;
  late Database db;
  late MemoryKeyStore keys;
  late Friends friends;
  late Library library;
  late StreamController<Uri> links;
  late Identity minji;

  /// 서버의 답. 오류 이름을 적으면 거절한다.
  late Map<String, Object> answers;
  final secret = Uint8List(32);
  final link = InviteLink(encodeId(Uint8List(16)), secret);

  http.Response respond(http.Request r) {
    final answer = answers['${r.method} ${r.url.path}'];
    return switch (answer) {
      PostError.offline => throw http.ClientException('offline'),
      final String code => http.Response(jsonEncode({'error': code}), 409),
      final Map<String, Object?> json => http.Response(jsonEncode(json), 200),
      _ => http.Response('', 204),
    };
  }

  String intro(Identity me, String name, String use) => base64.encode(
    Intro(
      name: name,
      signPublic: me.signPublic,
      boxPublic: me.boxPublic,
    ).seal(me, secret, use),
  );

  Future<void> open() async {
    friends = await testFriends(
      db: db,
      keys: keys,
      client: MockClient((r) async => respond(r)),
    );
  }

  setUp(() async {
    sodium = await SodiumInit.init();
    dir = await Directory.systemTemp.createTemp('screens');
    db = await testDatabase('${dir.path}/memory.db');
    library = Library(CardRepository(db), FileStore(dir));
    links = StreamController();
    keys = MemoryKeyStore();
    minji = Identity.create(sodium);
    answers = {
      'GET /v1/inbox': {'items': <Object>[], 'more': false},
      'GET /v1/invites/${link.id}': {
        'owner': minji.uid,
        'sealed': intro(minji, '민지', Intro.forInvite),
      },
    };
    await open();
  });

  tearDown(() async {
    await links.close();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> show(
    WidgetTester tester, {
    Locale locale = const Locale('ko'),
  }) async {
    tester.platformDispatcher.localesTestValue = [locale];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      MemoryApp(
        library: library,
        friends: friends,
        mail: Mail(library, friends, MailRepository(db)),
        links: links.stream,
      ),
    );
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  Future<void> started(WidgetTester tester) =>
      tester.runAsync(() => friends.start(const Me(name: '하늘')));

  Future<void> withMinji(WidgetTester tester) async {
    await started(tester);
    await tester.runAsync(() async => friends.accept(await friends.read(link)));
  }

  testWidgets('이름만 정하면 시작한다', (tester) async {
    await show(tester);
    expect(find.text('이름을 알려 주세요'), findsOneWidget);
    await tap(tester, '다음');
    expect(find.text('이름을 알려 주세요'), findsOneWidget, reason: '빈 이름은 안 된다');
    await tester.enterText(find.byType(TextField), ' 하늘 ');
    await tester.pump();
    await tap(tester, '다음');
    expect(find.text('얼굴을 넣을까요?'), findsOneWidget);
    await tap(tester, '건너뛰기');
    expect(find.text('사진 뒤에 한마디 적어 보세요'), findsOneWidget);
    expect(friends.me?.name, '하늘');
    expect(keys.value, isNotNull);
    await tap(tester, '친구');
    expect(find.text('아직 친구가 없어요'), findsOneWidget);
  });

  testWidgets('초대 링크로 처음 열면 이름을 정한 뒤 이어진다', (tester) async {
    await show(tester);
    links.add(link.on(friends.server));
    await settle(tester);
    expect(find.textContaining('초대 링크를 넣었어요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '하늘');
    await tester.pump();
    await tap(tester, '다음');
    await tap(tester, '건너뛰기');
    expect(find.text('민지님과\n친구가 될까요?'), findsOneWidget);
    // 같은 링크를 또 눌러도 화면이 겹치지 않는다.
    links.add(Uri.parse('memory://i/${link.id}#${encodeId(secret)}'));
    await settle(tester);
    await tap(tester, '친구 되기');
    expect(find.text('민지님과 친구가 됐어요'), findsOneWidget);
    await tap(tester, '친구');
    expect(find.text('민지'), findsOneWidget);
    expect(find.text('아직 주고받은 사진이 없어요'), findsOneWidget);
  });

  testWidgets('복사한 링크는 누를 때만 읽는다', (tester) async {
    var reads = 0;
    var text = '안녕';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.getData') return null;
        reads++;
        return {'text': text};
      },
    );
    await show(tester);
    expect(reads, 0);
    await tap(tester, '받은 링크 붙여넣기');
    expect(find.text('MEMORY 초대 링크가 아니에요.'), findsOneWidget);
    text = '친구가 되어 주세요\n${link.on(friends.server)}';
    await tap(tester, '받은 링크 붙여넣기');
    expect(find.textContaining('초대 링크를 넣었어요'), findsOneWidget);
    expect(reads, 2);
  });

  for (final (code, title) in [
    ('ended', '끝난 초대예요'),
    ('own_invite', '내가 만든 초대예요'),
    ('already_friends', '이미 친구예요'),
    ('bad_request', '열 수 없는 초대예요'),
    (PostError.offline, '연결되지 않아요'),
  ]) {
    testWidgets('초대를 열 수 없을 때: $title', (tester) async {
      await started(tester);
      answers['GET /v1/invites/${link.id}'] = code;
      await show(tester);
      links.add(link.on(friends.server));
      await settle(tester);
      expect(find.text(title), findsOneWidget);
      if (code == PostError.offline) {
        answers['GET /v1/invites/${link.id}'] = {
          'owner': minji.uid,
          'sealed': intro(minji, '민지', Intro.forInvite),
        };
        await tap(tester, '다시 하기');
        expect(find.text('민지님과\n친구가 될까요?'), findsOneWidget);
        await tap(tester, '나중에');
      } else {
        await tap(tester, '닫기');
      }
      expect(find.text('사진 뒤에 한마디 적어 보세요'), findsOneWidget);
      expect(friends.friends, isEmpty);
    });
  }

  testWidgets('누른 뒤 연결이 끊기면 나중에 이어진다고 알린다', (tester) async {
    await started(tester);
    answers['POST /v1/invites/${link.id}/accept'] = PostError.offline;
    await show(tester);
    links.add(link.on(friends.server));
    await settle(tester);
    await tap(tester, '친구 되기');
    expect(find.textContaining('연결되면 이어서 친구가 될게요'), findsOneWidget);
    await tap(tester, '닫기');
    answers.remove('POST /v1/invites/${link.id}/accept');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(friends.friends.single.name, '민지');
  });

  testWidgets('차단한 사람의 초대는 차단을 풀 수 있다', (tester) async {
    await withMinji(tester);
    await tester.runAsync(() => friends.block(friends.friends.single));
    answers['POST /v1/invites/${link.id}/accept'] = 'already_friends';
    await show(tester);
    links.add(link.on(friends.server));
    await settle(tester);
    expect(find.text('차단한 사람의 초대예요'), findsOneWidget);
    await tap(tester, '차단 풀기');
    expect(find.text('이미 친구예요'), findsOneWidget);
    expect(friends.friends, hasLength(1));
  });

  testWidgets('이름 바꿔 부르기, 끊기는 확인한 뒤에', (tester) async {
    await withMinji(tester);
    await show(tester);
    await tap(tester, '친구');
    await tester.longPress(find.text('민지'));
    await settle(tester);
    await tap(tester, '이름 바꿔 부르기');
    await tester.enterText(find.byType(EditableText), '우리 민지');
    await tap(tester, '완료');
    expect(find.text('우리 민지'), findsOneWidget);

    await tap(tester, '우리 민지');
    await tap(tester, '친구 끊기');
    await tap(tester, '취소');
    expect(friends.friends, hasLength(1));

    answers['DELETE /v1/friends/${minji.uid}'] = PostError.offline;
    await tap(tester, '우리 민지');
    await tap(tester, '친구 끊기');
    await tap(tester, '친구 끊기');
    expect(find.textContaining('연결되지 않아요'), findsOneWidget);
    expect(friends.friends, hasLength(1));

    answers.remove('DELETE /v1/friends/${minji.uid}');
    await tap(tester, '우리 민지');
    await tap(tester, '친구 끊기');
    await tap(tester, '친구 끊기');
    expect(find.text('아직 친구가 없어요'), findsOneWidget);
  });

  testWidgets('QR을 보여 주는 동안 친구가 찍으면 알려 주고 닫힌다', (tester) async {
    await started(tester);
    answers['POST /v1/invites'] = PostError.offline;
    await show(tester);
    await tap(tester, '친구');
    await tap(tester, '친구 초대');
    expect(find.textContaining('연결되지 않아요'), findsOneWidget);
    answers['POST /v1/invites'] = {
      'id': link.id,
      'expires_at':
          DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch ~/
          1000,
    };
    await tap(tester, '다시 하기');
    expect(find.byType(QrImageView), findsOneWidget);

    final invite = (await tester.runAsync(friends.invite))!;
    answers['GET /v1/inbox'] = {
      'items': [
        {
          'id': '1',
          'kind': 'accept',
          'mid': link.id,
          'from': minji.uid,
          'sealed': base64.encode(
            Intro(
              name: '민지',
              signPublic: minji.signPublic,
              boxPublic: minji.boxPublic,
            ).seal(minji, invite.link.secret, Intro.forAccept(link.id)),
          ),
        },
      ],
      'more': false,
    };
    // 서버가 느려 확인이 여러 번 겹친다.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('민지님과 친구가 됐어요'), findsOneWidget);
    expect(find.text('민지'), findsOneWidget);
    expect(find.bySemanticsLabel('초대'), findsOneWidget);
  });

  testWidgets('열쇠가 없으면 사진은 그대로라고 알리고 새로 시작한다', (tester) async {
    await withMinji(tester);
    keys.value = null;
    await tester.runAsync(open);
    await show(tester);
    expect(find.text('친구와 다시 이어야 해요'), findsOneWidget);
    await tap(tester, '새로 시작하기');
    expect(find.text('사진 뒤에 한마디 적어 보세요'), findsOneWidget);
    expect(friends.friends, isEmpty);
  });

  for (final locale in const [Locale('ko'), Locale('en')]) {
    testWidgets('작은 휴대폰에서 글씨가 두 배여도 넘치지 않는다 ($locale)', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final ko = locale.languageCode == 'ko';
      await show(tester, locale: locale);
      await tester.enterText(find.byType(TextField), '가' * 20);
      await tester.pump();
      await tester.ensureVisible(find.text(ko ? '다음' : 'Next'));
      await tester.pump();
      await tap(tester, ko ? '다음' : 'Next');
      await tester.ensureVisible(find.text(ko ? '건너뛰기' : 'Skip'));
      await tester.pump();
      await tap(tester, ko ? '건너뛰기' : 'Skip');
      links.add(link.on(friends.server));
      await settle(tester);
      final accept = find.text(ko ? '친구 되기' : 'Become friends');
      await tester.ensureVisible(accept);
      await tester.pump();
      await tester.tap(accept);
      await settle(tester);
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
          .removeCurrentSnackBar();
      await settle(tester);
      await tap(tester, ko ? '친구' : 'Friends');
      expect(find.text('민지'), findsOneWidget);
      answers['POST /v1/invites'] = {
        'id': encodeId(Uint8List(16)..[0] = 1),
        'expires_at': 4102444800,
      };
      await tap(tester, ko ? '초대' : 'Invite');
      expect(find.byType(QrImageView), findsOneWidget);
      await tap(tester, ko ? '닫기' : 'Close');
    });
  }
}

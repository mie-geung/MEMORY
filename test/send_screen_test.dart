import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/widgets.dart' show UniqueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:memory/src/app.dart';
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/crypto/intro.dart';
import 'package:memory/src/data/card_repository.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/data/friend_repository.dart';
import 'package:memory/src/data/mail_repository.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/screens/send_page.dart';
import 'package:memory/src/screens/viewer_page.dart';
import 'package:memory/src/state/friends.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/state/mail.dart';
import 'package:memory/src/widgets/card_thumb.dart';
import 'package:memory/src/widgets/editor_canvas.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support.dart';

/// 휴대폰 안의 우체국. 진짜 서버와 주고받는 것은 mail_test.dart가 본다.
class _Post {
  final _blobs = <String, Uint8List>{};
  final _inbox = <String, List<Map<String, Object?>>>{};
  final sent = <String>[];
  bool offline = false;

  /// 새 꾸러미를 이 오류로 거절한다.
  String? full;

  /// 이 사람들에게는 보내지지 않는다. 나를 끊은 친구다.
  final refused = <String>{};
  int _count = 0;

  http.Client get client => MockClient((r) async {
    if (offline) throw http.ClientException('offline');
    final me = r.headers['Memory-Uid']!;
    final [_, _, kind, ...rest] = r.url.path.split('/');
    if (r.method != 'GET') sent.add('${r.method} $kind');
    http.Response json(Object? o) => http.Response(jsonEncode(o), 200);
    switch ((r.method, kind)) {
      case ('POST', 'blobs') when full != null:
        return http.Response(jsonEncode({'error': full}), 507);
      case ('POST', 'blobs'):
        return json({'id': encodeId(Uint8List(16)..[0] = ++_count)});
      case ('PUT', 'blobs'):
        _blobs[rest.single] = r.bodyBytes;
      case ('GET', 'blobs'):
        return http.Response.bytes(_blobs[rest.single]!, 200);
      case ('POST', 'messages'):
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        final blob = body['blob'] as String;
        final results = <String, String>{};
        for (final e in body['envelopes'] as List) {
          final {'to': String to, 'sealed': String sealed} =
              e as Map<String, dynamic>;
          results[to] = refused.contains(to) ? 'undelivered' : 'sent';
          if (refused.contains(to)) continue;
          (_inbox[to] ??= []).add({
            'id': '${++_count}',
            'kind': 'envelope',
            'mid': body['mid'],
            'from': me,
            'sealed': sealed,
            'at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            'blob': {
              'id': blob,
              'size': _blobs[blob]!.length,
              'sha256': base64.encode(sha256.convert(_blobs[blob]!).bytes),
            },
          });
        }
        return json({'results': results});
      case ('GET', 'inbox'):
        return json({'items': _inbox[me] ?? const [], 'more': false});
      case ('POST', 'inbox'):
        _inbox[me]!.removeWhere((i) => i['id'] == rest.first);
    }
    return http.Response('', 204);
  });
}

/// 시험이 건너뛴 시간. 가짜 타이머만 돌리면 시각은 그대로여서 함께 옮긴다.
Duration _skew = Duration.zero;

class _Phone {
  _Phone(this.dir, this.db, this.library, this.friends)
    : mail = Mail(
        library,
        friends,
        MailRepository(db),
        clock: () => DateTime.now().add(_skew),
      );

  final Directory dir;
  final Database db;
  final Library library;
  final Friends friends;
  final Mail mail;

  String get uid => friends.office.me.uid;

  Future<CardInfo> card({bool draft = false}) async {
    final id = library.newId();
    await File('${dir.path}/photo_$id.jpg')
        .writeAsBytes(img.encodeJpg(img.Image(width: 30, height: 60)));
    final now = DateTime.now();
    final card = PhotoCard(
      id: id,
      photo: 'photo_$id.jpg',
      createdAt: now,
      updatedAt: now,
      isDraft: draft,
    );
    await library.save(card);
    return card.info;
  }

  Future<void> knows(_Phone other, String name) async {
    final me = other.friends.office.me;
    await FriendRepository(db).addFriend(
      other.uid,
      Intro(name: name, signPublic: me.signPublic, boxPublic: me.boxPublic),
      '',
    );
    await friends.refresh();
  }

  Future<void> throwTo(_Phone other) async {
    await mail.send(await card(), [friends.find(other.uid)!]);
    await mail.flush();
  }
}

void main() {
  late Directory root;
  late _Post post;
  late _Phone me, minji, junho;

  Future<_Phone> phone(String name) async {
    final dir = await Directory('${root.path}/$name').create();
    final db = await testDatabase('${dir.path}/memory.db');
    final friends = await testFriends(db: db, client: post.client);
    await friends.start(Me(name: name));
    final library = Library(CardRepository(db), FileStore(dir));
    await library.load();
    return _Phone(dir, db, library, friends);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('send');
    post = _Post();
    _skew = Duration.zero;
    me = await phone('me');
    minji = await phone('minji');
    junho = await phone('junho');
    await me.knows(minji, '민지');
    for (final friend in [minji, junho]) {
      await friend.knows(me, '하늘');
    }
  });
  tearDown(() async {
    for (final p in [me, minji, junho]) {
      p.mail.dispose();
      await p.db.close();
    }
    await root.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// 되돌리기나 다시 보내기를 기다리는 시간을 건너뛴다.
  Future<void> skip(WidgetTester tester, int seconds) async {
    final time = Duration(seconds: seconds);
    _skew += time;
    await tester.pump(time);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  Future<void> show(
    WidgetTester tester, {
    Locale locale = const Locale('ko'),
    Size size = const Size(1179, 2556),
    double ratio = 3,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = ratio;
    tester.platformDispatcher.localesTestValue = [locale];
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(
      MemoryApp(
        key: UniqueKey(),
        library: me.library,
        friends: me.friends,
        mail: me.mail,
      ),
    );
    await settle(tester);
  }

  final photo = find.descendant(
    of: find.byType(SendPage),
    matching: find.byType(CardThumb),
  );

  Future<void> swipeUp(WidgetTester tester) async {
    await tester.fling(photo, const Offset(0, -300), 1500);
    await settle(tester);
  }

  testWidgets('다 꾸미면 이어서 위로 밀어 보낸다. 5초 뒤에 떠난다', (tester) async {
    await tester.runAsync(() => me.card(draft: true));
    await show(tester);
    await tap(tester, '꾸미는 중');
    expect(find.byType(EditorCanvas), findsOneWidget);
    await tap(tester, '완료');
    expect(find.text('누구에게 보낼까요'), findsOneWidget);
    expect(find.text('민지 · 1명'), findsOneWidget, reason: '한 명뿐이면 골라 둔다');

    await swipeUp(tester);
    expect(find.byType(SendPage), findsNothing);
    expect(find.text('사진을 보냈어요'), findsOneWidget);
    expect(find.text('보내는 중'), findsOneWidget);
    expect(post.sent, isEmpty, reason: '되돌릴 수 있는 동안은 서버에 보내지 않는다');

    await skip(tester, 5);
    await settle(tester);
    expect(post.sent, ['POST blobs', 'PUT blobs', 'POST messages']);
    expect(find.text('민지에게'), findsOneWidget);
    await tester.runAsync(minji.mail.sync);
    expect(minji.library.received, hasLength(1));
  });

  testWidgets('되돌리면 보내지 않고, 다시 보낼 수 있다', (tester) async {
    final card = (await tester.runAsync(me.card))!;
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    await swipeUp(tester);
    await tap(tester, '되돌리기');
    await skip(tester, 6);
    await settle(tester);
    expect(post.sent, isEmpty);
    expect(me.library.deliveriesOf(card.id), isEmpty);
    expect(find.text('보내기'), findsOneWidget);
    expect(find.text('꾸미기'), findsOneWidget);
  });

  testWidgets('받을 사람이 없으면 밀어도 보내지 않는다', (tester) async {
    await tester.runAsync(() async {
      await me.knows(junho, '준호');
      await me.card();
    });
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    expect(find.text('보낼 친구를 골라 주세요'), findsOneWidget);
    await swipeUp(tester);
    expect(find.byType(SendPage), findsOneWidget);

    await tap(tester, '준호');
    await tap(tester, '민지');
    expect(find.textContaining('2명'), findsOneWidget);
    await tap(tester, '준호');
    expect(find.text('민지 · 1명'), findsOneWidget);
    await tap(tester, '나중에 보내기');
    expect(find.byType(ViewerPage), findsOneWidget);
    expect(post.sent, isEmpty);
  });

  testWidgets('인터넷이 없으면 기다린다고 알리고, 이어지면 보낸다', (tester) async {
    final card = (await tester.runAsync(me.card))!;
    post.offline = true;
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    await swipeUp(tester);
    await skip(tester, 5);
    await settle(tester);
    await tap(tester, '닫기');
    expect(find.text('연결되면 보내요'), findsOneWidget);

    post.offline = false;
    await skip(tester, 6);
    await settle(tester);
    expect(me.library.deliveriesOf(card.id).single.state, DeliveryState.sent);
    expect(find.text('민지에게'), findsOneWidget);
  });

  testWidgets('자리가 없으면 까닭을 알려 주고, 카드는 남는다', (tester) async {
    post.full = Mail.storageFull;
    await tester.runAsync(() => me.throwTo(minji));
    await show(tester);
    expect(find.text('자리가 나면 보내요'), findsOneWidget);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    expect(find.textContaining('친구가 받으면 이어서 보낼게요'), findsOneWidget);
    post.full = null;
    await skip(tester, 31);
    await settle(tester);
    expect(find.textContaining('민지에게 · '), findsOneWidget);
  });

  testWidgets('보내지 못한 사진은 작게 알리고, 다시 보낼 수 있다', (tester) async {
    post.refused.add(minji.uid);
    await tester.runAsync(() => me.throwTo(minji));
    await show(tester);
    expect(find.text('보내지 못함'), findsOneWidget);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    expect(find.text('민지에게 보내지 못했어요'), findsOneWidget);
    expect(find.text('꾸미기'), findsNothing, reason: '보낸 사진은 고치지 않는다');
    post.refused.clear();
    await tap(tester, '다시 보내기');
    await settle(tester);
    expect(find.textContaining('민지에게 · '), findsOneWidget);
  });

  testWidgets('사진이 오면 알리고, 열어 보면 새 사진 표시가 없어진다', (tester) async {
    await tester.runAsync(() async {
      await minji.throwTo(me);
      await minji.throwTo(me);
    });
    await show(tester);
    await settle(tester);
    expect(find.text('민지에게서'), findsOneWidget);
    await tap(tester, '열어 보기');
    expect(find.byType(ViewerPage), findsOneWidget);
    expect(find.textContaining('민지 · '), findsOneWidget);
    expect(find.text('보내기'), findsNothing);
    expect(find.text('꾸미기'), findsNothing);
    expect(me.library.received.first.isNew, isFalse);
    expect(me.library.received.last.isNew, isTrue);
    await tap(tester, '닫기');
    expect(find.text('민지 · 방금'), findsOneWidget);
    await tap(tester, '내 사진');
    expect(find.bySemanticsLabel('받은 사진, 새 사진'), findsOneWidget);
    // 끊은 친구가 보낸 사진에도 이름은 남는다.
    await tester.runAsync(() => me.friends.unfriend(me.friends.friends.single));
    await tap(tester, '받은 사진');
    expect(find.text('민지 · 방금'), findsOneWidget);
  });

  testWidgets('꾸미는 중에 사진이 와도 방해하지 않고, 홈에서 점으로 알린다', (tester) async {
    await tester.runAsync(() => me.card(draft: true));
    await show(tester);
    await tap(tester, '꾸미는 중');
    await tester.runAsync(() async {
      await minji.throwTo(me);
      await me.mail.sync();
    });
    await settle(tester);
    expect(find.byType(EditorCanvas), findsOneWidget);
    expect(find.text('사진이 도착했어요'), findsNothing);
    await tap(tester, '닫기');
    expect(find.bySemanticsLabel('받은 사진, 새 사진'), findsOneWidget);
  });

  testWidgets('친구가 없으면 초대하게 하고, 사진은 남는다', (tester) async {
    await tester.runAsync(() async {
      await me.friends.unfriend(me.friends.friends.single);
      await me.card();
    });
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    expect(find.text('아직 친구가 없어요'), findsOneWidget);
    await tap(tester, '나중에 보내기');
    expect(me.library.mine, hasLength(1));
  });

  for (final locale in const [Locale('ko'), Locale('en')]) {
    testWidgets('작은 휴대폰에서 글씨가 두 배여도 넘치지 않는다 ($locale)', (tester) async {
      final ko = locale.languageCode == 'ko';
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() async {
        await me.knows(junho, '가' * 20);
        await junho.throwTo(me);
        await minji.throwTo(me);
        await me.throwTo(minji);
        await me.card();
      });
      await show(tester, locale: locale, size: const Size(320, 568), ratio: 1);
      expect(find.textContaining(ko ? '2장' : '2 photos'), findsOneWidget);
      await tap(tester, ko ? '나중에' : 'Not now');
      await tap(tester, ko ? '내 사진' : 'Mine');
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
      await tap(tester, ko ? '보내기' : 'Send');
      await tester.tap(find.text('민지'));
      await settle(tester);
      expect(photo, findsOneWidget);
      expect(tester.getSize(photo).height, greaterThan(100));
      expect(tester.takeException(), isNull);
    });
  }
}

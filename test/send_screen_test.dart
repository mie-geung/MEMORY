import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:memory/src/models/reaction.dart';
import 'package:memory/src/screens/arrived_page.dart';
import 'package:memory/src/screens/editor_page.dart';
import 'package:memory/src/screens/send_page.dart';
import 'package:memory/src/screens/viewer_page.dart';
import 'package:memory/src/state/friends.dart';
import 'package:memory/src/state/library.dart';
import 'package:memory/src/state/mail.dart';
import 'package:memory/src/widgets/card_thumb.dart';
import 'package:memory/src/widgets/common.dart';
import 'package:memory/src/widgets/editor_canvas.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support.dart';

/// 휴대폰 안의 우체국. 진짜 서버와 주고받는 것은 mail_test.dart가 본다.
class _Post {
  final _blobs = <String, Uint8List>{};
  final _inbox = <String, List<Map<String, Object?>>>{};
  final sent = <String>[];
  final links = <String, String>{};
  bool offline = false;

  /// 끝날 때까지 링크를 만드는 요청에 답하지 않는다.
  Completer<void>? gate;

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
      case ('POST', 'links'):
        await gate?.future;
        final id = encodeId(Uint8List(16)..[0] = ++_count);
        links[id] = (jsonDecode(r.body) as Map)['blob'] as String;
        final end = DateTime.now().add(const Duration(days: 7));
        return json({
          'id': id,
          'expires_at': end.millisecondsSinceEpoch ~/ 1000,
        });
      case ('DELETE', 'links'):
        links.remove(rest.single);
      case ('GET', 'links'):
        final blob = links[rest.first];
        return blob == null
            ? http.Response(jsonEncode({'error': 'ended'}), 410)
            : http.Response.bytes(_blobs[blob]!, 200);
      case ('POST', 'invites'):
        final end = DateTime.now().add(const Duration(days: 7));
        return json({
          'id': encodeId(Uint8List(16)..[0] = ++_count),
          'expires_at': end.millisecondsSinceEpoch ~/ 1000,
        });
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

  /// 화면 밖에서 일어나는 일을 기다린다.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      // 되돌리는 5초가 지나가 버리지 않게 화면의 시간은 조금만 보낸다.
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// 닫힐 때까지 기다린다.
  Future<void> closes(WidgetTester tester, Finder page) async {
    await until(tester, () => page.evaluate().isEmpty);
    expect(page, findsNothing);
  }

  /// 느린 컴퓨터에서는 [settle]이 끝나도 서버와의 일이 남아 있을 수 있다. 화면에
  /// 나올 때까지 기다리고, 끝내 나오지 않으면 그때의 화면과 받은 것을 남긴다.
  Future<void> shows(
    WidgetTester tester,
    Finder finder, {
    String? reason,
    bool many = false,
  }) async {
    await until(tester, () => finder.evaluate().isNotEmpty);
    expect(
      finder,
      many ? findsWidgets : findsOneWidget,
      reason: [
        ?reason,
        '화면의 글: ${[for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText()]}',
        '받은 사진 ${me.library.received.length}장, 서버에 남은 것 ${post._inbox[me.uid]?.length ?? 0}개',
      ].join('\n'),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await shows(tester, find.text(text), many: true);
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  Future<void> show(
    WidgetTester tester, {
    Locale locale = const Locale('ko'),
    Size size = const Size(1179, 2556),
    double ratio = 3,
    Stream<Uri> links = const Stream.empty(),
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
        links: links,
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
    // 날아가고 '보냈어요'가 보이는 시간.
    await settle(tester);
  }

  testWidgets('다 꾸미면 이어서 위로 밀어 보낸다. 5초 뒤에 떠난다', (tester) async {
    await tester.runAsync(() => me.card(draft: true));
    await show(tester);
    await tap(tester, '꾸미는 중');
    await shows(tester, find.byType(EditorCanvas));
    await tap(tester, '완료');
    await shows(tester, find.text('누구에게 보낼까요'));
    await shows(tester, find.text('민지 · 1명'), reason: '한 명뿐이면 골라 둔다');

    await swipeUp(tester);
    await closes(tester, find.byType(SendPage));
    await shows(tester, find.text('사진을 보냈어요'));
    await shows(tester, find.text('보내는 중'));
    expect(post.sent, isEmpty, reason: '되돌릴 수 있는 동안은 서버에 보내지 않는다');

    await skip(tester, 7);
    await settle(tester);
    await until(tester, () => post.sent.length == 3);
    expect(post.sent, ['POST blobs', 'PUT blobs', 'POST messages']);
    await shows(tester, find.text('민지에게'));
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
    await skip(tester, 8);
    await settle(tester);
    expect(post.sent, isEmpty);
    expect(me.library.deliveriesOf(card.id), isEmpty);
    await shows(tester, find.text('보내기'));
    await shows(tester, find.text('꾸미기'));
  });

  testWidgets('저장된 사진을 꾸미다가 닫기, 완료, 뒤로 가기로 나온다', (tester) async {
    await tester.runAsync(me.card);
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    for (final leave in <Future<void> Function()>[
      () => tap(tester, '닫기'),
      () => tap(tester, '완료'),
      () async {
        await tester.binding.handlePopRoute();
        await settle(tester);
      },
    ]) {
      await tap(tester, '꾸미기');
      await shows(tester, find.byType(EditorCanvas));
      await tester.drag(find.byType(EditorCanvas), const Offset(60, 60));
      await settle(tester);
      await leave();
      expect(tester.takeException(), isNull);
      await closes(tester, find.byType(EditorCanvas));
      await shows(tester, find.byType(ViewerPage));
    }
    // 꾸미는 도중 도착 화면이 위에 열려도 자기 화면만 닫는다.
    await tap(tester, '꾸미기');
    final editor = tester.state(find.byType(EditorPage));
    unawaited(
      Navigator.push(
        editor.context,
        MaterialPageRoute<void>(builder: (_) => const Text('도착')),
      ),
    );
    await settle(tester);
    closePage(editor.context, false);
    await settle(tester);
    expect(tester.takeException(), isNull);
    await shows(tester, find.text('도착'));
    await closes(tester, find.byType(EditorPage, skipOffstage: false));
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
    await shows(tester, find.text('보낼 친구를 골라 주세요'));
    await swipeUp(tester);
    await shows(tester, find.byType(SendPage));

    await tap(tester, '준호');
    await tap(tester, '민지');
    await shows(tester, find.textContaining('2명'));
    await tap(tester, '준호');
    await shows(tester, find.text('민지 · 1명'));
    await tap(tester, '나중에 보내기');
    await shows(tester, find.byType(ViewerPage));
    expect(post.sent, isEmpty);
  });

  testWidgets('사진은 손을 따라 기울고, 고른 친구 얼굴로 나뉘어 들어간다', (tester) async {
    await tester.runAsync(() async {
      await me.knows(junho, '준호');
      await me.card();
    });
    final felt = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    await tap(tester, '준호');
    await tap(tester, '민지');
    felt.clear();

    final from = tester.getCenter(photo);
    final hand = await tester.startGesture(from);
    await hand.moveBy(const Offset(10, -60));
    await hand.moveBy(const Offset(30, -200));
    await tester.pump();
    final pulled = tester.getCenter(photo);
    expect(pulled.dy, lessThan(from.dy - 180));
    expect(pulled.dx, greaterThan(from.dx));
    final corner = tester.getTopLeft(photo) - pulled;
    expect(corner.dx.abs(), isNot(closeTo(tester.getSize(photo).width / 2, 1)));
    await hand.up();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final flight = find.byWidgetPredicate(
      (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_FlightPainter',
    );
    expect(flight, paints..drawImageRect());
    await tester.pump(const Duration(milliseconds: 300));
    // 나뉜 사진은 두 장이고, 진동은 아직이다.
    expect(
      flight,
      paints
        ..drawImageRect()
        ..drawImageRect(),
    );
    expect(felt, isEmpty);
    await settle(tester);
    await shows(tester, find.text('보냈어요'));
    await shows(tester, find.textContaining(RegExp(r'^(민지, 준호|준호, 민지)$')));
    await settle(tester);
    await closes(tester, find.byType(SendPage));
    expect(felt, ['HapticFeedbackType.mediumImpact']);
    await shows(tester, find.text('되돌리기'));
    await skip(tester, 8);
    await settle(tester);
    await shows(tester, find.textContaining('에게 · '));
  });

  testWidgets('끌다가 전화가 오거나, 아래로 내리면 보내지 않고 제자리로 온다', (tester) async {
    await tester.runAsync(me.card);
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    final home = tester.getCenter(photo);
    // 전화가 오거나 화면이 꺼지면 iPhone이 손가락을 거두어 간다.
    final hand = await tester.startGesture(home);
    await hand.moveBy(const Offset(0, -60));
    await hand.moveBy(const Offset(0, -300));
    await hand.cancel();
    await settle(tester);
    expect(tester.getCenter(photo), offsetMoreOrLessEquals(home));
    // 두 손가락이 닿았다가 하나씩 떨어진다.
    final one = await tester.startGesture(home);
    await one.moveBy(const Offset(0, -60));
    final two = await tester.startGesture(home + const Offset(60, 0));
    await two.moveBy(const Offset(0, 40));
    await one.moveBy(const Offset(0, 30));
    await one.up();
    await two.up();
    await settle(tester);
    expect(tester.getCenter(photo), offsetMoreOrLessEquals(home));
    await tester.fling(photo, const Offset(0, 300), 1500);
    await settle(tester);
    expect(tester.getCenter(photo), offsetMoreOrLessEquals(home));
    await shows(tester, find.byType(SendPage));
    await skip(tester, 8);
    await settle(tester);
    expect(post.sent, isEmpty);
  });

  testWidgets('던지는 도중 화면이 꺼져도 돌아오면 끝까지 간다', (tester) async {
    await tester.runAsync(me.card);
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    await tester.fling(photo, const Offset(0, -300), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    // Android의 뒤로 가기. 되돌릴 기회가 없어지지 않게 끝까지 간다.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    await shows(tester, find.byType(SendPage));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await settle(tester);
    }
    await settle(tester);
    await closes(tester, find.byType(SendPage));
    await shows(tester, find.textContaining('민지에게 · '));
    await shows(tester, find.text('되돌리기'));
  });

  testWidgets('너무 커서 못 보내면 보냈다고 하지 않고 사진이 돌아온다', (tester) async {
    await tester.runAsync(() async {
      final info = await me.card();
      final huge = File('${me.dir.path}/photo_${info.id}.jpg');
      await huge.writeAsBytes([
        ...await huge.readAsBytes(),
        ...Uint8List(13 << 20),
      ]);
    });
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    final home = tester.getCenter(photo);
    await swipeUp(tester);
    await shows(tester, find.textContaining('조금 지우고'));
    expect(find.text('보냈어요'), findsNothing);
    expect(tester.getCenter(photo), offsetMoreOrLessEquals(home));
    await shows(tester, find.byType(SendPage));
  });

  testWidgets("'동작 줄이기'에서는 날아가지 않고 서서히 바뀐다", (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.runAsync(() async {
      await minji.throwTo(me);
      await me.card();
    });
    await show(tester);
    await settle(tester);
    await shows(tester, find.text('첫 사진이 도착했어요'));
    await tap(tester, '나중에');
    await tap(tester, '내 사진');
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    final before = tester.getCenter(photo);
    await tester.fling(photo, const Offset(0, -70), 1500);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getCenter(photo).dy, closeTo(before.dy, 75));
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is CustomPaint && '${w.painter.runtimeType}' == '_FlightPainter',
      ),
      findsNothing,
    );
    await settle(tester);
    await settle(tester);
    await closes(tester, find.byType(SendPage));
    await skip(tester, 8);
    await settle(tester);
  });

  testWidgets('도착한 사진은 화면 위에서 내려와 제자리에 놓인다', (tester) async {
    await tester.runAsync(() => minji.throwTo(me));
    await show(tester);
    final card = find.descendant(
      of: find.byType(ArrivedPage),
      matching: find.byType(CardThumb),
    );
    // 다 놓인 자리를 먼저 본다.
    await settle(tester);
    await settle(tester);
    final rest = tester.getCenter(card);
    await tap(tester, '나중에');
    await tester.runAsync(() => minji.throwTo(me));
    await tester.runAsync(me.mail.sync);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(tester.getBottomRight(card).dy, lessThan(0), reason: '화면 밖에서 온다');
    await tester.pump(const Duration(milliseconds: 260));
    var last = tester.getCenter(card).dy;
    for (var ms = 0; ms < 700; ms += 20) {
      await tester.pump(const Duration(milliseconds: 20));
      final now = tester.getCenter(card).dy;
      expect(now, greaterThanOrEqualTo(last - .01), reason: '되돌아가지 않는다');
      last = now;
    }
    await settle(tester);
    expect(tester.getCenter(card), offsetMoreOrLessEquals(rest, epsilon: .5));
  });

  testWidgets('인터넷이 없으면 기다린다고 알리고, 이어지면 보낸다', (tester) async {
    final card = (await tester.runAsync(me.card))!;
    post.offline = true;
    await show(tester);
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await tap(tester, '보내기');
    await swipeUp(tester);
    await skip(tester, 7);
    await settle(tester);
    await tap(tester, '닫기');
    await shows(tester, find.text('연결되면 보내요'));

    post.offline = false;
    await skip(tester, 8);
    await settle(tester);
    DeliveryState state() => me.library.deliveriesOf(card.id).single.state;
    await until(tester, () => state() == DeliveryState.sent);
    expect(state(), DeliveryState.sent);
    await shows(tester, find.text('민지에게'));
  });

  testWidgets('자리가 없으면 까닭을 알려 주고, 카드는 남는다', (tester) async {
    post.full = Mail.storageFull;
    await tester.runAsync(() => me.throwTo(minji));
    await show(tester);
    await shows(tester, find.text('자리가 나면 보내요'));
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await shows(tester, find.textContaining('친구가 받으면 이어서 보낼게요'));
    post.full = null;
    await skip(tester, 31);
    await settle(tester);
    await shows(tester, find.textContaining('민지에게 · '));
  });

  testWidgets('보내지 못한 사진은 작게 알리고, 다시 보낼 수 있다', (tester) async {
    post.refused.add(minji.uid);
    await tester.runAsync(() => me.throwTo(minji));
    await show(tester);
    await shows(tester, find.text('보내지 못함'));
    await tester.tap(find.byType(CardThumb).first);
    await settle(tester);
    await shows(tester, find.text('민지에게 보내지 못했어요'));
    expect(find.text('꾸미기'), findsNothing, reason: '보낸 사진은 고치지 않는다');
    post.refused.clear();
    await tap(tester, '다시 보내기');
    await settle(tester);
    await shows(tester, find.textContaining('민지에게 · '));
  });

  testWidgets('사진이 오면 알리고, 열어 보면 새 사진 표시가 없어진다', (tester) async {
    await tester.runAsync(() async {
      await minji.throwTo(me);
      await minji.throwTo(me);
    });
    await show(tester);
    await settle(tester);
    await shows(tester, find.text('민지에게서'));
    await tap(tester, '열어 보기');
    await shows(tester, find.byType(ViewerPage));
    await shows(tester, find.textContaining('민지 · '));
    expect(find.text('보내기'), findsNothing);
    expect(find.text('꾸미기'), findsNothing);
    expect(me.library.received.first.isNew, isFalse);
    expect(me.library.received.last.isNew, isTrue);
    await tap(tester, '닫기');
    await shows(tester, find.text('민지 · 방금'));
    await tap(tester, '내 사진');
    await shows(tester, find.bySemanticsLabel('받은 사진, 새 사진'));
    // 끊은 친구가 보낸 사진에도 이름은 남는다.
    await tester.runAsync(() => me.friends.unfriend(me.friends.friends.single));
    await tap(tester, '받은 사진');
    await shows(tester, find.text('민지 · 방금'));
  });

  group('알림', () {
    const channel = MethodChannel('memory/push');
    final calls = <String>[];
    late Map<String, bool> start;

    /// iPhone이 앱에 말을 건다.
    Future<Object?> phoneSays(
      WidgetTester tester,
      String method, [
      Object? arguments,
    ]) async {
      Object? answer;
      await tester.runAsync(() async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, arguments)),
          (data) => answer = channel.codec.decodeEnvelope(data!),
        );
      });
      await settle(tester);
      return answer;
    }

    setUp(() {
      calls.clear();
      start = {'canAsk': true, 'opened': false};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'start' => start,
              'ask' => true,
              _ => null,
            };
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    testWidgets('친구가 생기면 한 번 묻고, 주소를 서버에 한 번 적는다', (tester) async {
      final friend = me.friends.friends.single;
      await tester.runAsync(() => me.friends.unfriend(friend));
      await show(tester);
      expect(find.text('알림 받기'), findsNothing, reason: '친구가 없으면 묻지 않는다');
      await tester.runAsync(() => me.knows(minji, '민지'));
      await settle(tester);
      await shows(tester, find.text('친구가 던진 사진이 도착했어요'));
      await tap(tester, '알림 받기');
      expect(find.text('알림 받기'), findsNothing);
      expect(calls, ['start', 'ask']);

      final address = {'platform': 'ios', 'token': 'ab' * 32};
      post.offline = true;
      await phoneSays(tester, 'token', address);
      post.offline = false;
      start = {'canAsk': false, 'opened': false};
      for (var i = 0; i < 2; i++) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await settle(tester);
      }
      expect(post.sent.where((s) => s == 'PUT push-token'), hasLength(1));
      expect(find.text('알림 받기'), findsNothing);
    });

    testWidgets('휴대폰 설정에서 알림을 끄면 서버의 주소를 지우고, 켜면 다시 적는다', (tester) async {
      Future<void> comeBack({required bool on}) async {
        start = {'canAsk': false, 'opened': false, 'asked': true, 'on': on};
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await settle(tester);
      }

      Iterable<String> sent() => post.sent.where((s) => s.contains('push'));

      start = {'canAsk': false, 'opened': false, 'asked': true, 'on': true};
      await show(tester);
      await phoneSays(tester, 'token', {'platform': 'ios', 'token': 'ab' * 32});
      expect(sent(), ['PUT push-token']);
      post.offline = true;
      await comeBack(on: false);
      post.offline = false;
      await comeBack(on: false);
      await comeBack(on: false);
      expect(sent(), ['PUT push-token', 'DELETE push-token']);
      await comeBack(on: true);
      expect(sent().last, 'PUT push-token');
      expect(sent(), hasLength(3));
    });

    testWidgets('나중에를 누르면 다시 묻지 않는다', (tester) async {
      await show(tester);
      await tap(tester, '나중에');
      expect(calls, ['start', 'later']);
      await tap(tester, '친구');
      await tap(tester, '홈');
      expect(find.text('알림 받기'), findsNothing);
    });

    testWidgets('쓰는 중에 알림이 오면 도착 움직임을 보여 준다', (tester) async {
      start = {'canAsk': false, 'opened': false};
      await show(tester);
      await tester.runAsync(() => minji.throwTo(me));
      await phoneSays(tester, 'arrived');
      await shows(tester, find.byType(ArrivedPage));
    });

    testWidgets('알림을 누르면 꾸미는 중이어도 도착 화면이 열린다', (tester) async {
      start = {'canAsk': false, 'opened': false};
      await tester.runAsync(() => me.card(draft: true));
      await show(tester);
      await tap(tester, '꾸미는 중');
      await tester.runAsync(() => minji.throwTo(me));
      expect(await phoneSays(tester, 'opened'), isTrue);
      await shows(tester, find.byType(ArrivedPage));
      await tap(tester, '나중에');
      await shows(tester, find.byType(EditorCanvas));
      // 다음에 온 것은 다시 방해하지 않는다.
      await tester.runAsync(() => minji.throwTo(me));
      await phoneSays(tester, 'arrived');
      await closes(tester, find.byType(ArrivedPage));
    });

    for (final (name, landed) in [('날아가는', false), ("'보냈어요'가 보이는", true)]) {
      testWidgets('$name 도중 도착 화면이 열려도 보내기 화면이 갇히지 않는다', (tester) async {
        start = {'canAsk': false, 'opened': false};
        await tester.runAsync(me.card);
        await show(tester);
        await tester.tap(find.byType(CardThumb).first);
        await settle(tester);
        await tap(tester, '보내기');
        await tester.runAsync(() => minji.throwTo(me));
        await tester.fling(photo, const Offset(0, -300), 1500);
        // '보냈어요'가 다 나타날 때까지, 또는 날기 시작할 때까지.
        final done = find.ancestor(
          of: find.text('보냈어요'),
          matching: find.byType(Opacity),
        );
        await tester.pump(const Duration(milliseconds: 100));
        while (landed && tester.widget<Opacity>(done).opacity < 1) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await shows(tester, find.byType(SendPage));
        await phoneSays(tester, 'opened');
        await settle(tester);
        await shows(tester, find.byType(ArrivedPage));
        if (landed) {
          // 다 날아간 뒤였으면 도착 화면 아래에서 스스로 닫히고, 되돌리기가 보인다.
          await closes(tester, find.byType(SendPage, skipOffstage: false));
          await tap(tester, '되돌리기');
        }
        // 열리는 중에는 눌리지 않는다.
        await settle(tester);
        await tap(tester, '나중에');
        await settle(tester);
        await closes(tester, find.byType(SendPage));
        await shows(tester, find.byType(ViewerPage));
        await skip(tester, 8);
        await settle(tester);
        expect(
          post.sent.where((s) => s == 'POST messages'),
          hasLength(landed ? 1 : 2),
        );
      });
    }

    testWidgets('꺼져 있을 때 알림을 눌러 켜도 도착 화면이 열린다', (tester) async {
      start = {'canAsk': false, 'opened': true};
      await tester.runAsync(() => minji.throwTo(me));
      await show(tester);
      await settle(tester);
      await shows(tester, find.byType(ArrivedPage));
    });
  });

  group('반응', () {
    /// 받은 사진을 크게 연다.
    Future<void> receive(WidgetTester tester) async {
      await tester.runAsync(() async {
        await minji.throwTo(me);
        await me.mail.sync();
      });
      me.mail.takeArrived();
      await show(tester);
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
    }

    Future<void> scribble(WidgetTester tester) async {
      await tester.drag(find.byType(EditorCanvas), const Offset(60, 60));
      await settle(tester);
    }

    /// 민지가 받은 반응 위에 다시 그려 던진다.
    Future<void> answer(WidgetTester tester) => tester.runAsync(() async {
      await minji.mail.sync();
      final card = minji.library.mine.single;
      final last = minji.library.reactionsOf(card.id).last;
      final r = minji.mail.newReaction(card, me.uid, last.ref);
      final drawn = await minji.library.drawnReactions(card.id);
      await minji.library.saveReaction(r, drawn.last.drawing);
      await minji.mail.sendReaction(r);
      await minji.mail.flush();
      await me.mail.sync();
    });

    testWidgets('받은 사진에 덧그려 그 친구에게만 던지고, 답이 오면 차례로 본다', (tester) async {
      await receive(tester);
      await tap(tester, '반응');
      await shows(tester, find.byType(EditorPage));
      await scribble(tester);
      await tap(tester, '완료');
      await shows(tester, find.text('민지에게 반응 보내기'));
      expect(find.text('다른 앱'), findsNothing);
      await swipeUp(tester);
      await shows(tester, find.text('반응을 보냈어요'));
      await shows(tester, find.byType(ViewerPage));
      await shows(tester, find.bySemanticsLabel('반응 1개 가운데 1번째'));

      await skip(tester, 7);
      await settle(tester);
      await shows(tester, find.textContaining('민지에게 보낸 반응'));
      await answer(tester);
      await settle(tester);
      // 보던 것은 그대로 두고 점만 는다.
      await shows(tester, find.bySemanticsLabel('반응 2개 가운데 1번째'));
      await tester.tap(find.bySemanticsLabel('반응 2개 가운데 1번째'));
      await settle(tester);
      await shows(tester, find.textContaining('민지의 반응'));
      await tester.tap(find.bySemanticsLabel('반응 2개 가운데 2번째'));
      await settle(tester);
      await shows(tester, find.bySemanticsLabel(RegExp('반응 2개. 누르면')));
      expect(
        me.library
            .reactionsOf(me.library.received.single.id)
            .any((r) => r.isNew),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('아무것도 그리지 않으면 보내지 않고, 닫으면 그리던 것이 남는다', (tester) async {
      await receive(tester);
      final id = me.library.received.single.id;
      await tap(tester, '반응');
      await tap(tester, '완료');
      await closes(tester, find.byType(SendPage));
      expect(me.library.reactionsOf(id), isEmpty);

      await tap(tester, '반응');
      await scribble(tester);
      await tap(tester, '닫기');
      expect(me.library.reactionsOf(id).single.isDraft, isTrue);
      await shows(tester, find.byType(ViewerPage));
      // 이어서 그린다.
      await tap(tester, '반응');
      await tap(tester, '완료');
      await shows(tester, find.text('민지에게 반응 보내기'));
      await tap(tester, '닫기');
      expect(me.library.reactionsOf(id).single.isDraft, isTrue);
    });

    testWidgets('되돌리면 보던 화면에서 사라지고 다시 던질 수 있다', (tester) async {
      await receive(tester);
      await tap(tester, '반응');
      await scribble(tester);
      await tap(tester, '완료');
      await swipeUp(tester);
      await tap(tester, '되돌리기');
      expect(find.bySemanticsLabel(RegExp('반응 1개')), findsNothing);
      await shows(tester, find.textContaining('민지 ·'));
      await tap(tester, '반응');
      await tap(tester, '완료');
      await shows(tester, find.text('민지에게 반응 보내기'));
    });

    testWidgets('내 사진에 온 반응은 도착 화면으로 알리고, 열면 새것부터 보인다', (tester) async {
      await receive(tester);
      await tap(tester, '반응');
      await scribble(tester);
      await tap(tester, '완료');
      await swipeUp(tester);
      await tap(tester, '닫기');
      await skip(tester, 7);
      await settle(tester);
      await answer(tester);
      await settle(tester);
      await shows(tester, find.text('반응이 도착했어요'));
      await tap(tester, '나중에');
      expect(find.bySemanticsLabel(RegExp('새 반응')), findsWidgets);
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
      await shows(tester, find.bySemanticsLabel('반응 2개 가운데 2번째'));
      await shows(tester, find.textContaining('민지의 반응'));
      await tap(tester, '닫기');
      expect(find.bySemanticsLabel(RegExp('새 반응')), findsNothing);
    });
  });

  group('앱 밖으로', () {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    late List<Map<Object?, Object?>> shared;
    late String result;

    setUp(() {
      shared = [];
      result = 'com.kakao.talk';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger
        ..setMockMethodCallHandler(channel, (call) async {
          shared.add(call.arguments as Map<Object?, Object?>);
          return result;
        })
        ..setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Future<void> openMine(WidgetTester tester) async {
      await tester.runAsync(me.card);
      await show(tester);
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
    }

    testWidgets('그림과 링크를 보내고, 사진에서 링크를 끝낸다', (tester) async {
      await openMine(tester);
      await tap(tester, '보내기');
      await tap(tester, '다른 앱');
      await settle(tester);
      await until(tester, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      expect(shared.single['paths'], hasLength(1), reason: '뒷면이 비어 있다');
      expect(shared.single['text'], contains('/l/${post.links.keys.single}#'));
      await closes(tester, find.byType(SendPage));
      await shows(tester, find.textContaining('7일 동안 열려요'));
      expect(find.text('꾸미기'), findsNothing, reason: '이미 보낸 사진이다');

      // 안내가 떠 있어도 버튼을 가리지 않는다.
      expect(find.byType(SnackBar), findsOneWidget);
      await tap(tester, '링크 끝내기');
      await shows(tester, find.text('링크를 끝낼까요?'));
      await tap(tester, '링크 끝내기');
      await until(tester, () => post.links.isEmpty);
      expect(post.links, isEmpty);
      await shows(tester, find.text('링크를 끝냈어요'));
      expect(find.text('링크 끝내기'), findsNothing);
    });

    testWidgets('인터넷이 없으면 알리고, 공유 창을 닫으면 그대로 남는다', (tester) async {
      await openMine(tester);
      await tap(tester, '보내기');
      post.offline = true;
      await tap(tester, '다른 앱');
      await settle(tester);
      expect(shared, isEmpty);
      await shows(tester, find.byType(SnackBar));
      post.offline = false;
      result = '';
      await tap(tester, '다른 앱');
      await settle(tester);
      await until(tester, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      await shows(tester, find.byType(SendPage));
      expect(tester.takeException(), isNull);
    });

    testWidgets('링크를 만드는 사이에 닫으면 공유 창이 뜨지 않는다', (tester) async {
      await openMine(tester);
      await tap(tester, '보내기');
      final gate = post.gate = Completer<void>();
      await tap(tester, '다른 앱');
      await until(tester, () => post.sent.contains('POST links'));
      await tap(tester, '나중에 보내기');
      await closes(tester, find.byType(SendPage));
      gate.complete();
      post.gate = null;
      await until(tester, () => post.links.isNotEmpty);
      await settle(tester);
      expect(post.links, hasLength(1));
      expect(shared, isEmpty);
      // 만든 링크는 다음에 쓴다.
      await tap(tester, '보내기');
      await tap(tester, '다른 앱');
      await until(tester, () => shared.isNotEmpty);
      await until(tester, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      expect(post.links, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('링크로 연 사진은 친구가 아니어도 넘겨 볼 수 있다', (tester) async {
      final link = (await tester.runAsync(() async {
        final card = (await junho.library.open((await junho.card()).id))!;
        return junho.mail.links.create(card);
      }))!;
      final links = StreamController<Uri>();
      addTearDown(links.close);
      await show(tester, links: links.stream);
      links.add(link.on(me.friends.server));
      await settle(tester);
      await shows(tester, find.text('링크로 받은 사진이에요'));
      expect(find.text('친구 되기'), findsNothing);
      await tap(tester, '열어 보기');
      await shows(tester, find.text('junho님이 보낸 사진'));
      await shows(tester, find.text('친구 되기'));
      expect(find.text('반응'), findsNothing);
      expect(find.text('꾸미기'), findsNothing);
      expect(find.text('보내기'), findsNothing);
      await tap(tester, '뒷면');
      expect(tester.takeException(), isNull);
      await tap(tester, '닫기');
      expect(me.library.cards, isEmpty);

      post.links.clear();
      links.add(link.on(me.friends.server));
      await settle(tester);
      await shows(tester, find.text('끝난 링크예요'));
      await tap(tester, '닫기');
      links.add(Uri.parse('memory://l/${link.id}#abc'));
      await settle(tester);
      await shows(tester, find.text('열 수 없는 링크예요'));
    });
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
    await shows(tester, find.byType(EditorCanvas));
    expect(find.text('사진이 도착했어요'), findsNothing);
    await tap(tester, '닫기');
    await shows(tester, find.bySemanticsLabel('받은 사진, 새 사진'));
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
    await shows(tester, find.text('아직 친구가 없어요'));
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
      await shows(tester, find.textContaining(ko ? '2장' : '2 photos'));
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

    testWidgets('작은 휴대폰에서 반응과 링크가 있어도 넘치지 않는다 ($locale)', (tester) async {
      final ko = locale.languageCode == 'ko';
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() async {
        await me.throwTo(minji);
        final info = me.library.mine.single;
        final card = (await me.library.open(info.id))!;
        final mid = (await me.db.query('deliveries')).single['mid']! as String;
        for (var i = 0; i < 50; i++) {
          await me.library.saveReaction(
            Reaction(
              id: 'r$i',
              cardId: info.id,
              peer: minji.uid,
              mine: false,
              ref: mid,
              at: DateTime.now().add(Duration(seconds: i)),
              seenAt: DateTime.now(),
            ),
            card.copyWith(
              front: const [
                TextItem(
                  1,
                  text: 'a',
                  color: Color(0xFF111111),
                  center: Offset(90, 90),
                ),
              ],
            ),
          );
        }
        await me.mail.links.create(card);
      });
      await show(tester, locale: locale, size: const Size(320, 568), ratio: 1);
      await tap(tester, ko ? '내 사진' : 'Mine');
      await tester.tap(find.byType(CardThumb).first);
      await settle(tester);
      await shows(tester, find.text(ko ? '링크 끝내기' : 'End link'));
      expect(tester.takeException(), isNull);
      await tap(tester, ko ? '반응' : 'React');
      expect(find.byType(EditorPage), findsNothing, reason: '50개를 다 썼다');
      expect(tester.takeException(), isNull);
    });
  }
}

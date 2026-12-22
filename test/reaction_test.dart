import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/crypto/package.dart';
import 'package:memory/src/data/file_store.dart';
import 'package:memory/src/models/card_link.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/models/reaction.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/render/card_assets.dart';
import 'package:memory/src/render/side_painter.dart';
import 'package:memory/src/state/links.dart';

import 'phones.dart';
import 'support.dart';

final _photo = img.encodeJpg(img.Image(width: 300, height: 400));
final _png = img.encodePng(img.Image(width: 30, height: 20, numChannels: 4));

TextItem _text(String text, [int id = 1]) => TextItem(
  id,
  text: text,
  color: const Color(0xFF111111),
  center: const Offset(9, 9),
);

extension on Phone {
  String get uid => friends.office.me.uid;
  Friend friend(Phone p) => friends.find(p.uid)!;
  List<CardInfo> get received => library.received;

  Future<PhotoCard> card(String text) async {
    final id = library.newId();
    await files.write('photo_$id.jpg', _photo);
    final now = DateTime.now();
    final card = PhotoCard(
      id: id,
      photo: 'photo_$id.jpg',
      createdAt: now,
      updatedAt: now,
      isDraft: false,
      front: [_text(text)],
    );
    await library.save(card);
    return card;
  }

  Future<CardInfo> throwTo(List<Phone> to, String text) async {
    final info = (await card(text)).info;
    await mail.send(info, [for (final p in to) friend(p)]);
    await mail.flush();
    return info;
  }

  /// [to]와 주고받은 [card]에 덧그려 적어 둔다. 아직 던지지 않는다.
  Future<Reaction> draw(
    CardInfo card,
    Phone to,
    List<CardItem> front, [
    List<CardItem> back = const [],
  ]) async {
    final last = library
        .reactionsOf(card.id)
        .where((r) => r.peer == to.uid && !r.isDraft)
        .lastOrNull;
    final r = mail.newReaction(card, to.uid, last?.ref ?? card.mid!);
    final base = (await library.open(card.id))!;
    await library.saveReaction(r, base.copyWith(front: front, back: back));
    return r;
  }

  Future<Reaction> react(CardInfo card, Phone to, String text) async {
    final r = await draw(card, to, [_text(text)]);
    await mail.sendReaction(r);
    await mail.flush();
    return r;
  }

  /// 화면에 보일 글. 반응마다 아래에 깔린 것부터 차례로.
  Future<List<List<String>>> layers(CardInfo info) async {
    final card = (await library.open(info.id))!;
    final all = await library.drawnReactions(info.id);
    return [
      for (var i = 0; i < all.length; i++)
        [
          for (final item in [
            ...stackAt(card, all, i).under[CardSide.front]!,
            ...stackAt(card, all, i).front,
          ])
            if (item is TextItem) item.text,
        ],
    ];
  }
}

Future<(Phone, Phone)> _pair() async {
  final a = await newPhone('민지');
  final b = await newPhone('준호');
  await befriend(a, b);
  return (a, b);
}

Future<void> main() async {
  useServer();

  group('반응', () {
    test('세 번 오가도 두 휴대폰에서 차례와 겹침이 같다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      b.mail.takeArrived();

      await b.react(got, a, '하나');
      await a.mail.sync();
      final arrival = a.mail.takeArrived().single;
      expect((arrival.card.id, arrival.reaction?.peer), (sent.id, b.uid));
      expect(a.library.hasNews(a.library.mine.single), isTrue);
      await a.react(sent, b, '둘');
      await b.mail.sync();
      await b.react(got, a, '셋');
      await a.mail.sync();

      const all = [
        ['원래', '하나'],
        ['원래', '하나', '둘'],
        ['원래', '하나', '둘', '셋'],
      ];
      expect(await a.layers(sent), all);
      expect(await b.layers(got), all);
      expect(
        [for (final r in a.library.reactionsOf(sent.id)) r.mine],
        [false, true, false],
      );
      // 원래 카드는 바뀌지 않는다.
      expect((await a.library.open(sent.id))!.front, hasLength(1));
      expect(a.library.mine, hasLength(1));
      expect(b.library.received, hasLength(1));

      // 껐다 켜도 같고, 본 것은 새것이 아니다.
      for (final r in a.library.reactionsOf(sent.id)) {
        await a.library.markReactionSeen(r);
      }
      await a.reopen();
      expect(await a.layers(sent), all);
      expect(a.library.hasNews(a.library.mine.single), isFalse);
      expect(Directory('${world.path}/server/blobs').listSync(), isEmpty);
    });

    test('시계가 서로 달라도 본 것보다 앞에 놓이지 않는다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      await b.react(got, a, '하나');
      await a.mail.sync();
      // 받은 반응의 시각이 앞서 있다.
      await a.db.rawUpdate('UPDATE reactions SET at = at + 240000');
      await a.library.refreshDeliveries();
      await a.react(sent, b, '둘');
      await b.mail.sync();
      expect((await a.layers(sent)).last, ['원래', '하나', '둘']);
      expect((await b.layers(got)).last, ['원래', '하나', '둘']);
    });

    test('여럿에게 보낸 사진의 반응은 그 친구와만 본다', () async {
      final (a, b) = await _pair();
      final c = await newPhone('서연');
      await befriend(a, c);
      final sent = await a.throwTo([b, c], '원래');
      await b.mail.sync();
      await c.mail.sync();
      await b.react(b.received.single, a, '준호가');
      await c.react(c.received.single, a, '서연이');
      await a.mail.sync();
      expect(await a.layers(sent), [
        ['원래', '준호가'],
        ['원래', '서연이'],
      ]);
      await a.react(sent, b, '답');
      await b.mail.sync();
      await c.mail.sync();
      expect((await b.layers(b.received.single)).last, ['원래', '준호가', '답']);
      expect(await c.layers(c.received.single), [
        ['원래', '서연이'],
      ]);
    });

    test('붙인 사진은 새 이름으로 오고, 카드를 지우면 함께 치워진다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      await b.files.write('cutout_9.png', _png);
      final r = await b.draw(got, a, const [
        StickerItem(
          1,
          file: 'cutout_9.png',
          size: Size(120, 90),
          center: Offset(200, 400),
        ),
      ]);
      await b.mail.sendReaction(r);
      await b.mail.flush();
      await a.mail.sync();
      final drawn = (await a.library.drawnReactions(sent.id)).single.drawing;
      final file = (drawn.front.single as StickerItem).file;
      expect(await a.files.file(file).readAsBytes(), _png);
      await a.reopen();
      expect(a.files.file(file).existsSync(), isTrue);
      await a.library.delete(a.library.mine.single);
      await a.reopen();
      expect(a.files.file(file).existsSync(), isFalse);
      expect(await a.db.query('reactions'), isEmpty);
    });

    test('원래 사진을 지웠으면 내려받지 않고 조용히 버린다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      await a.library.delete(sent);
      await b.react(b.received.single, a, '하나');
      a.wire.sent.clear();
      await a.mail.sync();
      expect(a.mail.takeArrived(), isEmpty);
      expect(a.wire.sent.where((s) => s.startsWith('GET /v1/blobs')), isEmpty);
      expect(a.wire.sent.where((s) => s.endsWith('/ack')), hasLength(1));
      expect(await a.db.query('reactions'), isEmpty);
    });

    test('주고받지 않은 사진의 번호로는 반응을 남길 수 없다', () async {
      final (a, b) = await _pair();
      final c = await newPhone('서연');
      await befriend(a, c);
      final sent = await a.throwTo([c], '서연에게만');
      await a.throwTo([b], '준호에게');
      await b.mail.sync();
      final ref = a.library.deliveriesOf(sent.id).single;
      expect(ref.uid, c.uid);
      final mid =
          (await a.db.query(
                'deliveries',
                where: 'card_id = ?',
                whereArgs: [sent.id],
              )).single['mid']!
              as String;
      final got = b.received.single;
      final r = b.mail.newReaction(got, a.uid, mid);
      await b.library.saveReaction(
        r,
        (await b.library.open(got.id))!.copyWith(front: [_text('몰래')]),
      );
      await b.mail.sendReaction(r);
      await b.mail.flush();
      await a.mail.sync();
      expect(await a.db.query('reactions'), isEmpty);
    });

    test('${Reaction.most}개가 넘으면 더 받지 않는다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      await b.react(got, a, '0');
      await a.mail.sync();
      for (var i = 1; i < Reaction.most; i++) {
        await a.db.rawInsert(
          'INSERT INTO reactions '
          'SELECT ?, card_id, peer, mine, ref, at + ?, seen_at, state, '
          'front, back, weight, sensitive FROM reactions LIMIT 1',
          ['x$i', i],
        );
      }
      await b.react(got, a, '넘침');
      await a.mail.sync();
      expect(await a.db.query('reactions'), hasLength(Reaction.most));
      expect(await a.layers(sent), hasLength(Reaction.most));
    });

    test('붙인 사진이 모두 합해 너무 많으면 보내지도 받지도 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      final big = await solidPng(3000, 3000, const Color(0xFF336699));
      await b.files.write('cutout_9.png', big);
      Future<Reaction> draw() => b.draw(got, a, const [
        StickerItem(
          1,
          file: 'cutout_9.png',
          size: Size(120, 120),
          center: Offset(200, 400),
        ),
      ]);
      await b.mail.sendReaction(await draw());
      await b.mail.flush();
      await a.mail.sync();
      final weight = (await b.db.query('reactions')).single['weight']! as int;
      expect(weight, inInclusiveRange(9050000, 9080000));
      expect((await a.db.query('reactions')).single['weight'], weight);
      await b.db.update('reactions', {
        'weight': CardPackage.mostWeight - 9000000,
      });
      final heavy = await draw();
      await expectLater(
        b.mail.sendReaction(heavy),
        throwsA(isA<ReactionsFull>()),
      );
      expect(b.library.reactionsOf(got.id).last.isDraft, isTrue);
      await b.library.deleteReaction(heavy.id);
      await b.react(got, a, '글은 보낼 수 있다');
      await a.mail.sync();
      expect(await a.db.query('reactions'), hasLength(2));

      // 규칙을 지키지 않는 앱이 보내도 받지 않는다.
      await b.db.update('reactions', {'weight': 0});
      await a.db.update('reactions', {'weight': CardPackage.mostWeight + 1});
      await b.mail.sendReaction(await draw());
      await b.mail.flush();
      await a.mail.sync();
      expect(await a.db.query('reactions'), hasLength(2));
      expect(await a.friends.sync(), isEmpty);
    });

    test('글이 모두 합해 너무 많으면 보내지도 받지도 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      List<CardItem> texts(int n) => [
        for (var i = 0; i < n; i++) _text('가' * 1000, i + 1),
      ];
      // 하나만으로도 넘는 것.
      final huge = await b.draw(got, a, texts(20));
      await expectLater(b.mail.sendReaction(huge), throwsA(isA<TooBig>()));
      await b.library.deleteReaction(huge.id);
      // 작은 것이 쌓여 넘는 것.
      await b.mail.sendReaction(await b.draw(got, a, texts(10)));
      final more = await b.draw(got, a, texts(10));
      await expectLater(
        b.mail.sendReaction(more),
        throwsA(isA<ReactionsFull>()),
      );
      await b.library.deleteReaction(more.id);
      await b.mail.flush();
      await a.mail.sync();
      expect(await a.db.query('reactions'), hasLength(1));
      // 규칙을 지키지 않는 앱이 보내도 받는 쪽은 한도의 두 배를 넘지 않는다.
      for (var i = 0; i < 3; i++) {
        await b.db.update('reactions', {'weight': 0});
        await b.mail.sendReaction(await b.draw(got, a, texts(18)));
        await b.mail.flush();
        await a.mail.sync();
      }
      expect(await a.db.query('reactions'), hasLength(2));
      expect(await a.friends.sync(), isEmpty);
    });

    test('가득 찬 반응을 열고 그리는 데 오래 걸리지 않는다', () async {
      final now = DateTime.now();
      final card = PhotoCard(
        id: '1',
        photo: 'photo_1.jpg',
        createdAt: now,
        updatedAt: now,
      );
      // 받는 쪽이 받아들일 수 있는 가장 무거운 것은 한도의 두 배다.
      final texts = <String, List<Object>>{
        '긴 글': [for (var i = 0; i < 36; i++) '가나다라마바사 ' * 125],
        '줄이 많은 글': [for (var i = 0; i < 36; i++) '가\n' * 500],
        '짧은 글': [for (var i = 0; i < 3400; i++) '가'],
        '점이 많은 획': [
          for (var i = 0; i < 48; i++)
            (
              1.0,
              [
                for (var n = 0; n < 9000; n++)
                  StrokePoint(
                    Offset(n % 400 + .125, n * 3 % 500 + .125),
                    n * 8,
                  ),
              ],
            ),
        ],
        '굵은 획': [
          for (var i = 0; i < 30; i++)
            (
              100.0,
              [
                for (var n = 0; n < 450; n++)
                  StrokePoint(Offset(n * 37 % 400, n * 53 % 500), n * 8),
              ],
            ),
        ],
      };
      for (final MapEntry(key: name, value: all) in texts.entries) {
        final drawn = <DrawnReaction>[
          for (var n = 0; n < Reaction.most; n++)
            (
              info: Reaction(
                id: '$n',
                cardId: '1',
                peer: 'p',
                mine: false,
                ref: 'r',
                at: now,
              ),
              drawing: card.copyWith(
                front: [
                  for (final (i, text) in all.indexed)
                    if (i % Reaction.most == n)
                      switch (text) {
                        final String text => _text(text, i + 1),
                        (final double width, final List<StrokePoint> points) =>
                          StrokeItem(
                            i + 1,
                            points: points,
                            color: const Color(0x80FF0000),
                            width: width,
                          ),
                        _ => throw text,
                      },
                ],
              ),
            ),
        ];
        var weight = 0;
        for (final r in drawn) {
          weight += await CardPackage.weightOf(r.drawing, (_) async => null);
        }
        expect(
          weight,
          inInclusiveRange(
            CardPackage.mostWeight * 1.7,
            CardPackage.mostWeight * 2,
          ),
          reason: name,
        );
        final assets = CardAssets();
        final memory = ProcessInfo.currentRss;
        final watch = Stopwatch()..start();
        final image = snapshotSide(
          stackAt(card, drawn, Reaction.most - 1),
          CardSide.front,
          assets,
          3,
        );
        await image.toByteData();
        watch.stop();
        final grown = (ProcessInfo.currentRss - memory) >> 20;
        printOnFailure('$name: ${watch.elapsedMilliseconds}ms, ${grown}MB');
        // 느린 컴퓨터에서도 지날 만큼 넉넉하다. 막기 전에는 11초와 5GB였다.
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
        expect(grown, lessThan(600), reason: name);
        image.dispose();
        assets.dispose();
      }
    });

    test('무거운 반응이 50개 쌓여도 펼친 그림은 정해 둔 크기를 넘지 않는다', () async {
      final dir = await Directory('${world.path}/heavy').create();
      final files = FileStore(dir);
      final big = await solidPng(2000, 2000, const Color(0xFF336699));
      final photo = await solidImage(1536, 2048, const Color(0xFF996633));
      await files.write('photo_1.jpg', await encodeJpeg(photo, 80));
      final now = DateTime.now();
      final card = PhotoCard(
        id: '1',
        photo: 'photo_1.jpg',
        createdAt: now,
        updatedAt: now,
      );
      final all = <DrawnReaction>[];
      for (var i = 0; i < Reaction.most; i++) {
        await files.write('got_$i.png', big);
        all.add((
          info: Reaction(
            id: '$i',
            cardId: '1',
            peer: 'p',
            mine: false,
            ref: 'r',
            at: now,
          ),
          drawing: card.copyWith(
            front: [
              StickerItem(
                1,
                file: 'got_$i.png',
                size: const Size(200, 200),
                center: const Offset(200, 400),
                scale: 2,
              ),
            ],
          ),
        ));
      }
      for (final ratio in [1.0, 3.0]) {
        final assets = CardAssets(pixelRatio: ratio);
        // 처음부터 차례로 넘겨 본다.
        for (final i in [0, 1, 9, 24, 49]) {
          expect(await assets.load(stackAt(card, all, i), files), isTrue);
          expect(assets.pixels, lessThanOrEqualTo(assets.most));
          for (var n = 0; n <= i; n++) {
            expect(assets['got_$n.png'], isNotNull);
          }
        }
        // 처음으로 돌아오면 쓰지 않는 것은 치운다.
        await assets.load(card, files);
        expect(assets.pixels, lessThanOrEqualTo(assets.most));
        if (ratio == 3) {
          expect(
            assets['photo_1.jpg']!.width,
            1536,
            reason: '줄여 읽었던 사진이 다시 또렷해진다',
          );
        }
        assets.dispose();
        expect(assets.pixels, 0);
      }
      final assets = CardAssets();
      await assets.load(stackAt(card, all, 0), files);
      expect(assets['photo_1.jpg']!.width, 1536, reason: '보통 사진은 줄이지 않는다');
      expect(assets['got_0.png']!.width, 1200, reason: '보이는 크기만큼 읽는다');
      assets.dispose();
    });

    test('되돌리면 그리던 것으로 남고, 다시 던질 수 있다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      final r = await b.draw(got, a, [_text('하나')]);
      final mid = await b.mail.sendReaction(r);
      expect(b.library.reactionsOf(got.id).single.state, DeliveryState.waiting);
      expect(await b.mail.undo(mid), isTrue);
      expect(b.library.reactionsOf(got.id).single.isDraft, isTrue);
      await b.mail.sendReaction(r);
      await b.mail.flush();
      expect(b.library.reactionsOf(got.id).single.state, DeliveryState.sent);
      await a.mail.sync();
      expect(a.library.reactionsOf(a.library.mine.single.id), hasLength(1));
    });

    test('자리가 없으면 기다렸다가 껐다 켜도 이어서 보낸다', () async {
      final (a, b) = await _pair();
      final sent = await a.throwTo([b], '원래');
      await b.mail.sync();
      final got = b.received.single;
      b.wire.refuse = {'/v1/messages': 'server_full'};
      await b.react(got, a, '하나');
      expect(b.library.reactionsOf(got.id).single.state, DeliveryState.waiting);
      b.wire.refuse = {};
      await b.reopen();
      b.clock = () => DateTime.now().add(const Duration(hours: 2));
      await b.reopen();
      await b.mail.flush();
      await a.mail.sync();
      expect(await a.layers(sent), [
        ['원래', '하나'],
      ]);
    });
  });

  test('끊긴 친구에게 간 반응은 가지 않았다고 남고, 다시 친구가 되면 보낼 수 있다', () async {
    final (a, b) = await _pair();
    final sent = await a.throwTo([b], '원래');
    await b.mail.sync();
    final got = b.received.single;
    await a.friends.unfriend(a.friend(b));
    await b.react(got, a, '하나');
    expect(b.library.reactionsOf(got.id).single.state, DeliveryState.failed);
    // 준호는 아직 친구인 줄 알므로 초대를 열기만 해도 이어진다.
    await expectLater(
      b.friends.read(await a.invite()),
      refused('already_friends'),
    );
    await a.friends.sync();
    await b.mail.retry(got.id);
    expect(b.library.reactionsOf(got.id).single.state, DeliveryState.sent);
    await a.mail.sync();
    expect(await a.layers(sent), [
      ['원래', '하나'],
    ]);
  });

  group('링크', () {
    test('모르는 사람이 열어 보고 친구가 되면 모음에 남고, 반응도 오간다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      expect(a.library.linksOf(card.id, DateTime.now()), hasLength(1));

      final (:cardId, :guest) = await b.mail.links.open(link);
      expect(cardId, isNull);
      expect(guest!.name, '민지');
      expect((guest.card.front.single as TextItem).text, '편지');
      expect(await b.files.file(guest.card.photo).readAsBytes(), _photo);
      expect(b.received, isEmpty, reason: '친구가 되기 전에는 남기지 않는다');

      await b.friends.accept(await b.friends.read(guest.invite!));
      await a.friends.sync();
      final id = await b.mail.links.adopt(guest);
      expect(b.received.single.id, id);
      // 다시 열면 가지고 있는 것을 보여 준다.
      final again = await b.mail.links.open(link);
      expect((again.cardId, again.guest), (id, null));
      expect(b.received, hasLength(1));
      await b.reopen();
      expect(b.files.file(guest.card.photo).existsSync(), isTrue);

      await b.react(b.received.single, a, '고마워');
      await a.mail.sync();
      expect(await a.layers(card.info), [
        ['편지', '고마워'],
      ]);
    });

    test('첫 한 사람만 친구가 된다', () async {
      final a = await newPhone('민지');
      final b = await newPhone('준호'), c = await newPhone('서연');
      final link = await a.mail.links.create(await a.card('편지'));
      final first = (await b.mail.links.open(link)).guest!;
      final second = (await c.mail.links.open(link)).guest!;
      await b.friends.accept(await b.friends.read(first.invite!));
      await expectLater(c.friends.read(second.invite!), refused('ended'));
      await a.friends.sync();
      expect(a.names, ['준호']);
    });

    test('이미 친구면 바로 모음에 들어간다', () async {
      final (a, b) = await _pair();
      final link = await a.mail.links.create(await a.card('편지'));
      final opened = await b.mail.links.open(link);
      expect(opened.cardId, b.received.single.id);
      // 내가 만든 링크를 내가 열면 내 사진이다.
      final own = await a.mail.links.open(link);
      expect(own.cardId, a.library.mine.single.id);
    });

    test('끝내면 열리지 않고, 먼저 연 사람도 친구가 될 수 없다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      final guest = (await b.mail.links.open(link)).guest!;
      final invitation = await b.friends.read(guest.invite!);
      await a.mail.links.end(a.library.linksOf(card.id, DateTime.now()).single);
      expect(a.library.linksOf(card.id, DateTime.now()), isEmpty);
      await expectLater(b.mail.links.open(link), refused('ended'));
      try {
        await b.friends.accept(invitation);
      } on PostError {
        // 서버가 먼저 막아도 된다.
      }
      await a.friends.sync();
      expect(a.friends.friends, isEmpty);
    });

    test('링크를 만들지 못하면 초대를 다시 쓴다', () async {
      final a = await newPhone('민지');
      final card = await a.card('편지');
      Future<int> invites() async =>
          (await a.db.query('invites', columns: ['id'])).length;
      for (final end in ['/v1/blobs', '/v1/links']) {
        a.wire.refuse = {'POST $end': 'server_full'};
        for (var i = 0; i < 22; i++) {
          await expectLater(a.mail.links.create(card), refused('server_full'));
        }
        expect(await invites(), 1);
      }
      a.wire.refuse = {};
      await a.mail.links.create(card);
      expect(await invites(), 1, reason: '못 나간 초대가 이번에 나갔다');
      await a.friends.invite();
      expect(await invites(), 2, reason: '나간 초대는 QR로 또 보여 주지 않는다');
    });

    test('사진을 지우면 되돌릴 수 없게 된 때 링크도 끝난다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      final undo = await a.library.delete(card.info);
      await a.mail.links.endOrphans();
      expect((await b.mail.links.open(link)).guest, isNotNull);
      await undo();
      await a.mail.finishDelete(card.info);
      expect((await b.mail.links.open(link)).guest, isNotNull);

      await a.library.delete(card.info);
      // 인터넷이 없으면 다음에 돌아왔을 때 끝낸다.
      a.wire.offline = true;
      await a.mail.finishDelete(card.info);
      expect(await a.db.query('links'), hasLength(1));
      a.wire.offline = false;
      await a.mail.sync();
      for (var i = 0; (await a.db.query('links')).isNotEmpty; i++) {
        expect(i, lessThan(100));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await expectLater(b.mail.links.open(link), refused('ended'));
    });

    test('사진을 지우고 앱을 꺼도 다음에 켤 때 링크가 끝난다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      await a.library.delete(card.info);
      await a.reopen();
      await a.mail.links.endOrphans();
      await expectLater(b.mail.links.open(link), refused('ended'));
      expect(await a.db.query('links'), isEmpty);
    });

    test('잘리거나 바뀐 링크는 열리지 않는다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final link = await a.mail.links.create(await a.card('편지'));
      final url = '${link.on(server)}';
      CardLink find(String text) => CardLink.find(text, server)!;
      expect(find('보세요\n$url\n').key, link.key);
      expect(
        find('memory://l/${link.id}#${encodeId(link.key!)}').key,
        link.key,
      );
      expect(find(url.replaceFirst('#', '?fbclid=a1-_%20&b=2#')).key, link.key);
      expect(CardLink.find('https://example.com/l/${link.id}', server), isNull);
      b.wire.sent.clear();
      for (final cut in [
        url.substring(0, url.length - 1),
        url.substring(0, url.indexOf('#')),
        url.substring(0, url.indexOf('#') - 3),
        '${url}a',
      ]) {
        await expectLater(b.mail.links.open(find(cut)), refused(Links.broken));
      }
      expect(b.wire.sent, isEmpty, reason: '열 수 없는 링크는 여는 횟수를 쓰지 않는다');
      await expectLater(
        b.mail.links.open(CardLink(link.id, Uint8List(32))),
        refused(Links.broken),
      );
      b.wire.offline = true;
      await expectLater(b.mail.links.open(link), refused(PostError.offline));
    });

    test('다른 사람의 이름을 단 사진은 열리지 않는다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final evil = await newPhone('나쁜 사람');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      final sodium = evil.friends.office.me.sodium;
      final sealed = await evil.friends.office.downloadLink(link.id, 1 << 20);
      final all = await CardPackage.open(sodium, sealed, link.key!);
      final head = ByteData.sublistView(all).getUint32(0);

      Future<CardLink> upload(Uint8List bytes) async {
        final office = evil.friends.office;
        final (sealed: again, key: _) = await CardPackage.seal(
          sodium,
          bytes,
          key: link.key,
        );
        final blob = await office.reserve(again);
        await office.upload(blob, again);
        final answer = await office.send('POST', '/v1/links', {'blob': blob});
        return CardLink(answer['id'] as String, link.key);
      }

      // 내용이 그대로면 열리지만, 사진이나 초대를 바꾸면 열리지 않는다.
      expect((await b.mail.links.open(await upload(all))).guest!.name, '민지');
      final other = await CardPackage.pack(
        await evil.card('가짜'),
        evil.files.readIfExists,
      );
      await expectLater(
        b.mail.links.open(
          await upload(
            Uint8List.fromList([...all.sublist(0, 4 + head), ...other]),
          ),
        ),
        refused(Links.broken),
      );
      final json = jsonDecode(
        utf8.decode(all.sublist(4, 4 + head)),
      ) as Map<String, dynamic>;
      for (final change in [
        {'from': evil.uid},
        {'invite': null},
        {
          'invite': {
            'id': encodeId(Uint8List(16)),
            'secret': encodeId(Uint8List(32)),
          },
        },
      ]) {
        final changed = utf8.encode(jsonEncode({...json, ...change}));
        await expectLater(
          b.mail.links.open(
            await upload(
              Uint8List.fromList([
                ...(ByteData(
                  4,
                )..setUint32(0, changed.length)).buffer.asUint8List(),
                ...changed,
                ...all.sublist(4 + head),
              ]),
            ),
          ),
          refused(Links.broken),
          reason: '$change',
        );
      }
    });

    test('차단한 사람의 사진은 보여 주지 않는다', () async {
      final (a, b) = await _pair();
      final link = await a.mail.links.create(await a.card('편지'));
      await b.friends.block(b.friend(a));
      await expectLater(b.mail.links.open(link), refused('you_blocked'));
      expect(b.received, isEmpty);
    });

    test('공유 창을 닫았다가 다시 보내면 같은 링크를 쓴다', () async {
      final a = await newPhone('민지');
      final card = await a.card('편지');
      final link = await a.mail.links.create(card);
      a.mail.links.keep(card, link);
      expect((await a.mail.links.create(card)).id, link.id);
      expect((await a.mail.links.create(card)).id, isNot(link.id));
      a.mail.links.keep(card, link);
      for (final l in a.library.linksOf(card.id, DateTime.now())) {
        await a.mail.links.end(l);
      }
      expect((await a.mail.links.create(card)).id, isNot(link.id));
    });

    test('서버의 기록과 저장한 것 어디에도 링크의 열쇠와 내용이 없다', () async {
      final a = await newPhone('민지'), b = await newPhone('준호');
      final link = await a.mail.links.create(await a.card('SecretLetter'));
      // 웹에서 링크를 열고, 앱에서도 열고, 주소를 통째로 잘못 보내기도 한다.
      final page = await http.get(link.on(server));
      expect(page.statusCode, 200);
      final guest = (await b.mail.links.open(link)).guest!;
      final secrets = [
        encodeId(link.key!),
        latin1.decode(link.key!),
        encodeId(guest.invite!.secret),
        'SecretLetter',
        latin1.decode(utf8.encode('민지')),
      ];
      expect(serverLog.toString(), isNotEmpty);
      var files = 0;
      final texts = [serverLog.toString(), page.body];
      await for (final f in Directory(
        '${world.path}/server',
      ).list(recursive: true)) {
        if (f is! File) continue;
        files++;
        texts.add(latin1.decode(await f.readAsBytes()));
      }
      expect(files, greaterThan(1));
      for (final secret in secrets) {
        for (final text in texts) {
          expect(text, isNot(contains(secret)));
        }
      }
      expect(serverLog.toString(), isNot(contains(link.id)));
    });
  });
}

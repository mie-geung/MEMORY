import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/crypto/intro.dart';
import 'package:memory/src/data/friend_repository.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/net/post_office.dart';
import 'package:memory/src/state/friends.dart';
import 'package:sodium/sodium.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'phones.dart';
import 'support.dart';

Future<void> main() async {
  late Sodium sodium;
  useServer();
  setUpAll(() async => sodium = await SodiumInit.init());

  final photo = img.encodeJpg(img.Image(width: 256, height: 256));

  test('링크 하나로 서로 친구가 되고, 이름과 사진이 보인다', () async {
    final a = await newPhone('민지', photo: photo);
    final b = await newPhone('준호');
    final link = await a.invite();

    final text = 'MEMORY에서 친구가 되어 주세요\n${link.on(server)}';
    final found = InviteLink.find(text, server)!;
    final invitation = await b.friends.read(found);
    expect(invitation.intro.name, '민지');
    expect(b.names, isEmpty, reason: '누르기 전에는 친구가 아니다');

    await b.friends.accept(invitation);
    expect(b.names, ['민지']);
    expect(b.friends.friends.single.photo, photo);
    await a.friends.sync();
    expect(a.names, ['준호']);
    expect(a.friends.joinedBy(link.id)?.name, '준호');

    // 서로의 열쇠를 제대로 가졌는지 상자 하나를 잠가 본다.
    final key = Identity.decode(sodium, a.keys.value!);
    expect(b.friends.friends.single.boxPublic, key.boxPublic);
    expect(b.friends.friends.single.uid, key.uid);

    await a.reopen();
    await b.reopen();
    expect(
      [a.names, b.names],
      [
        ['준호'],
        ['민지'],
      ],
      reason: '껐다 켜도 남는다',
    );
  });

  test('쓴 초대, 없는 초대, 내 초대, 이미 친구인 초대를 구별한다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    final c = await newPhone('다');
    final link = await a.invite();
    await expectLater(a.friends.read(link), refused('own_invite'));
    await b.friends.accept(await b.friends.read(link));
    await expectLater(c.friends.read(link), refused('ended'));
    final none = InviteLink(encodeId(Uint8List(16)), link.secret);
    await expectLater(c.friends.read(none), refused('ended'));

    final again = await a.invite();
    expect(again.id, isNot(link.id));
    await expectLater(b.friends.read(again), refused('already_friends'));
    await c.friends.accept(await c.friends.read(again));
    expect(c.names, ['가'], reason: '이미 친구인 사람이 열어도 초대는 남는다');
  });

  test('초대는 보내기 전까지 다시 쓰고, 보냈으면 새로 만든다', () async {
    final a = await newPhone('가');
    final first = await a.friends.invite();
    expect((await a.invite()).id, first.link.id);
    await a.friends.setShared(first, shared: true);
    final second = await a.invite();
    expect(second.id, isNot(first.link.id));
    // 보낸 초대도 여전히 쓸 수 있다.
    final b = await newPhone('나');
    await b.friends.accept(await b.friends.read(first.link));
    await a.friends.sync();
    expect(a.names, ['나']);
  });

  group('서버가 열쇠를 바꿔치기하면', () {
    test('초대를 받은 쪽이 거절한다', () async {
      final a = await newPhone('가');
      final b = await newPhone('나');
      final evil = await newPhone('악당');
      final link = await a.invite();
      final evilLink = await evil.invite();
      final evilKey = Identity.decode(sodium, evil.keys.value!);
      final real = await b.friends.read(link);
      final evilSealed = await _sealedOf(evilLink.id, evil);

      // 이름표만, 잠긴 소개만, 둘 다 바꾼다. 비밀 값을 몰라 소개를 새로 만들 수 없다.
      for (final swap in [
        {'owner': evilKey.uid},
        {'sealed': evilSealed},
        {'owner': evilKey.uid, 'sealed': evilSealed},
      ]) {
        b.wire.change = (path, json) =>
            path.startsWith('/v1/invites/') ? {...json, ...swap} : json;
        await expectLater(b.friends.read(link), refused(Friends.brokenInvite));
      }
      expect(b.names, isEmpty);
      b.wire.change = null;
      await b.friends.accept(real);
      expect(b.names, ['가']);
    });

    test('초대한 쪽도 거절하고 서버에서 끊는다', () async {
      final evil = await newPhone('악당');
      final evilKey = Identity.decode(sodium, evil.keys.value!);
      final evilSealed = await _sealedOf((await evil.invite()).id, evil);
      for (final swap in <Map<String, dynamic> Function(String)>[
        (_) => {'from': evilKey.uid},
        (_) => {'sealed': evilSealed},
        // 내가 만든 소개를 그대로 되돌려 준다.
        (own) => {'sealed': own},
      ]) {
        final a = await newPhone('가');
        final b = await newPhone('나');
        final link = await a.invite();
        final own = await _sealedOf(link.id, b);
        await b.friends.accept(await b.friends.read(link));
        a.wire.change = (path, json) => path == '/v1/inbox'
            ? {
                ...json,
                'items': [
                  for (final Map<String, dynamic> i in json['items'] as List)
                    {...i, ...swap(own)},
                ],
              }
            : json;
        await a.friends.sync();
        expect(a.names, isEmpty);
        expect(a.wire.sent.last, startsWith('DELETE /v1/friends/'));
      }
    });
  });

  group('서버와 초대한 사람이 짜고 이미 친구인 사람인 척하면', () {
    late Phone a, minji, evil;
    late Identity minjiKey, evilKey;

    Friend known() => a.friends.friends.single;

    setUp(() async {
      a = await newPhone('가');
      minji = await newPhone('민지');
      evil = await newPhone('악당');
      minjiKey = Identity.decode(sodium, minji.keys.value!);
      evilKey = Identity.decode(sodium, evil.keys.value!);
      await befriend(a, minji);
    });

    /// 민지의 이름표에 악당의 잠금용 열쇠를 붙인 소개.
    String forged(Uint8List secret, String use) => base64.encode(
      Intro(
        name: '민지',
        signPublic: minjiKey.signPublic,
        boxPublic: evilKey.boxPublic,
      ).seal(evilKey, secret, use),
    );

    test('링크를 열어도 열쇠가 바뀌지 않는다', () async {
      final link = await evil.invite();
      a.wire.change = (path, json) => path.startsWith('/v1/invites/')
          ? {
              ...json,
              'owner': minjiKey.uid,
              'sealed': forged(link.secret, Intro.forInvite),
            }
          : json;
      await expectLater(a.friends.read(link), refused(Friends.brokenInvite));
      expect(known().boxPublic, minjiKey.boxPublic);
    });

    test('내 초대를 민지인 척 수락해도 열쇠가 바뀌지 않는다', () async {
      final link = await a.invite();
      await evil.friends.accept(await evil.friends.read(link));
      a.wire.change = (path, json) => path == '/v1/inbox'
          ? {
              ...json,
              'items': [
                for (final Map<String, dynamic> i in json['items'] as List)
                  {
                    ...i,
                    'from': minjiKey.uid,
                    'sealed': forged(link.secret, Intro.forAccept(link.id)),
                  },
              ],
            }
          : json;
      await a.friends.sync();
      expect(known().boxPublic, minjiKey.boxPublic);
    });

    test('민지가 진짜로 쓴 소개를 다른 링크에 옮겨도 열리지 않는다', () async {
      final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
      final use = utf8.encode(Intro.forInvite);
      final real = await minji.invite();
      final sealed = base64.decode(await _sealedOf(real.id, evil));
      final link = await evil.invite();
      final nonce = sealed.sublist(0, aead.nonceBytes);
      final moved = aead.encrypt(
        message: aead.decrypt(
          cipherText: sealed.sublist(aead.nonceBytes),
          nonce: nonce,
          key: sodium.secureCopy(real.secret),
          additionalData: use,
        ),
        nonce: nonce,
        key: sodium.secureCopy(link.secret),
        additionalData: use,
      );
      expect(
        () => Intro.open(
          sodium,
          Uint8List.fromList([...nonce, ...moved]),
          link.secret,
          Intro.forInvite,
          uid: minjiKey.uid,
        ),
        throwsFormatException,
      );
    });
  });

  test('우편함의 답이 이상하면 연결되지 않은 것으로 본다', () async {
    final a = await newPhone('가');
    for (final item in [
      {'id': '1', 'kind': 'accept', 'mid': 3},
      {'id': 1, 'kind': 'accept', 'mid': 'x'},
      'text',
    ]) {
      a.wire.change = (path, json) => path == '/v1/inbox'
          ? {
              'items': [item],
              'more': false,
            }
          : json;
      await expectLater(a.friends.sync(), refused(PostError.offline));
    }
  });

  test('비밀 값이 틀린 링크는 열리지 않는다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    final link = await a.invite();
    await expectLater(
      b.friends.read(InviteLink(link.id, Uint8List(32))),
      refused(Friends.brokenInvite),
    );
  });

  test('시계가 한 시간 틀린 휴대폰도 친구가 된다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    b.clock = () => DateTime.now().subtract(const Duration(hours: 1));
    a.clock = () => DateTime.now().add(const Duration(days: 30));
    await a.reopen();
    await b.reopen();
    final link = await a.invite();
    // 새로 켜면 시계가 틀린 줄 아직 모른다. 그래도 남은 초대를 지우지 않는다.
    await a.reopen();
    await a.friends.sync();
    await b.friends.accept(await b.friends.read(link));
    await a.friends.sync();
    expect(
      [a.names, b.names],
      [
        ['나'],
        ['가'],
      ],
    );
  });

  test('누른 뒤 연결이 끊겨도, 답만 못 받아도 나중에 이어서 친구가 된다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    final c = await newPhone('다');
    final toB = await b.friends.read(await a.invite());
    b.wire.offline = true;
    await expectLater(b.friends.accept(toB), refused(PostError.offline));
    expect(b.names, isEmpty);
    b.wire.offline = false;
    await b.reopen();
    await b.friends.sync();
    expect(b.names, ['가']);

    final toC = await c.friends.read(await a.invite());
    c.wire.loseAnswerOf = '/accept';
    await expectLater(c.friends.accept(toC), refused(PostError.offline));
    c.wire.loseAnswerOf = null;
    await c.reopen();
    await c.friends.sync();
    expect(c.names, ['가']);
    await a.friends.sync();
    expect(a.names.toSet(), {'나', '다'});
  });

  test('기다리는 사이 초대가 끝났으면 다시 묻지 않는다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    final c = await newPhone('다');
    final link = await a.invite();
    final toB = await b.friends.read(link);
    b.wire.offline = true;
    await expectLater(b.friends.accept(toB), refused(PostError.offline));
    await c.friends.accept(await c.friends.read(link));
    b.wire.offline = false;
    await b.friends.sync();
    expect(b.names, isEmpty);
    expect(await FriendRepository(b.db).accepts(), isEmpty);
  });

  test('친구를 저장하고 받았음을 못 보내도 친구를 끊지 않는다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    await b.friends.accept(await b.friends.read(await a.invite()));
    a.wire.change = (path, json) {
      a.wire.offline = path == '/v1/inbox';
      return json;
    };
    await expectLater(a.friends.sync(), refused(PostError.offline));
    a.wire
      ..change = null
      ..offline = false;
    await a.reopen();
    await a.friends.sync();
    expect(a.names, ['나']);
    expect(a.wire.sent.where((s) => s.startsWith('DELETE')), isEmpty);
  });

  test('끊은 친구를 다시 초대할 수 있다. 끊긴 쪽은 묻지 않고 이어진다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    await befriend(a, b);
    await a.friends.rename(a.friends.friends.single, ' 나의\n친구 ');
    expect(a.names, ['나의 친구']);
    await a.friends.unfriend(a.friends.friends.single);
    expect(a.names, isEmpty);

    await expectLater(
      b.friends.read(await a.invite()),
      refused('already_friends'),
    );
    await a.friends.sync();
    expect(a.names, ['나의 친구'], reason: '바꿔 부르던 이름은 남는다');
    await a.friends.rename(a.friends.friends.single, '');
    expect(a.names, ['나']);
  });

  test('차단한 사람의 초대는 풀기 전에는 받지 않는다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    await befriend(a, b);
    await b.friends.block(b.friends.friends.single);
    expect(b.names, isEmpty);
    final link = await a.invite();
    final uid = Identity.decode(sodium, a.keys.value!).uid;
    await expectLater(
      b.friends.read(link),
      throwsA(isA<PostError>().having((e) => e.uid, 'uid', uid)),
    );
    await b.friends.unblock(uid);
    expect(b.names, ['가']);
    expect(a.names, ['나'], reason: '차단당한 것을 알 수 없다');
  });

  test('연결되지 않으면 끊기와 차단이 된 척하지 않는다', () async {
    final a = await newPhone('가');
    final b = await newPhone('나');
    await befriend(a, b);
    a.wire.offline = true;
    await expectLater(
      a.friends.block(a.friends.friends.single),
      refused(PostError.offline),
    );
    await expectLater(
      a.friends.unfriend(a.friends.friends.single),
      refused(PostError.offline),
    );
    expect(a.names, ['나']);
  });

  test('서버에는 이름이 남지 않는다', () async {
    final a = await newPhone('서버가모르는이름');
    final b = await newPhone('SecretNameOfB');
    await b.friends.accept(await b.friends.read(await a.invite()));
    var bytes = 0;
    await for (final f in Directory(
      '${world.path}/server',
    ).list(recursive: true)) {
      if (f is! File) continue;
      final data = await f.readAsBytes();
      bytes += data.length;
      final text = latin1.decode(data);
      expect(text, isNot(contains('SecretNameOfB')));
      expect(text, isNot(contains(latin1.decode(utf8.encode('서버가모르는이름')))));
    }
    expect(bytes, greaterThan(10000));
  });

  test('와이파이 로그인 화면이 답하면 연결되지 않은 것으로 본다', () async {
    final a = await newPhone('가');
    a.wire.change = (_, _) => throw http.ClientException('portal');
    await expectLater(a.friends.invite(), refused(PostError.offline));
  });

  group('열쇠', () {
    test('앱을 다시 깔아 열쇠만 남았으면 지우고 새로 시작한다', () async {
      final a = await newPhone('가');
      await a.db.close();
      await File(a.path).delete();
      await a.open();
      expect(a.keys.value, isNull);
      expect((a.friends.me, a.friends.ready), (null, false));
    });

    test('열쇠를 읽지 못하면 오류를 내고, 지우거나 덮어쓰지 않는다', () async {
      final a = await newPhone('가');
      final key = a.keys.value;
      a.keys.locked = true;
      await expectLater(a.reopen(), throwsA(isA<PlatformException>()));
      a.keys.locked = false;
      expect(a.keys.value, key);
      await a.reopen();
      expect(a.friends.ready, isTrue);
    });

    test('기록만 남고 열쇠가 없으면 알리고, 새로 시작하면 옛 친구는 끝난다', () async {
      final a = await newPhone('가');
      final b = await newPhone('나');
      await befriend(a, b);
      a.keys.value = null;
      await a.reopen();
      expect((a.friends.keyLost, a.friends.ready), (true, false));
      await a.friends.start(a.friends.me!);
      expect(a.friends.keyLost, isFalse);
      expect(a.names, isEmpty);
      await befriend(a, b);
      expect(a.names, ['나']);
    });

    test('새로 시작하다 꺼져도 새 열쇠와 옛 친구가 섞이지 않는다', () async {
      final a = await newPhone('가');
      final b = await newPhone('나');
      await befriend(a, b);
      a.keys.value = null;
      await a.reopen();
      // 열쇠를 저장하려는 때 기록에는 이미 옛 친구가 없어야 한다.
      a.keys.locked = true;
      await expectLater(
        a.friends.start(a.friends.me!),
        throwsA(isA<PlatformException>()),
      );
      a.keys.locked = false;
      await a.reopen();
      expect(a.friends.keyLost, isTrue);
      expect(a.names, isEmpty);
      // 열쇠까지 저장하고 꺼졌다.
      a.keys.value = Identity.create(sodium).encode();
      await a.reopen();
      expect(a.friends.ready, isTrue);
      expect(a.names, isEmpty);
    });

    test('비밀 열쇠는 기록 파일에 없다', () async {
      final a = await newPhone('가');
      await a.invite();
      final saved = jsonDecode(a.keys.value!) as Map<String, dynamic>;
      final file = latin1.decode(await File(a.path).readAsBytes());
      for (final k in ['sign', 'box']) {
        final seed = saved[k] as String;
        expect(file, isNot(contains(seed)));
        expect(file, isNot(contains(latin1.decode(decodeId(seed, 32)))));
      }
    });
  });

  test('잠긴 소개: 이상한 내용은 거절하고, 이상한 사진은 뺀다', () {
    final me = Identity.create(sodium);
    final secret = Uint8List(32);
    Intro intro({String name = '가', Uint8List? photo}) => Intro(
      name: name,
      signPublic: me.signPublic,
      boxPublic: me.boxPublic,
      photo: photo,
    );
    Intro open(Intro i, {String use = Intro.forInvite}) => Intro.open(
      sodium,
      i.seal(me, secret, Intro.forInvite),
      secret,
      use,
      uid: me.uid,
    );
    expect(open(intro(name: ' 가\u202E\n나 ')).name, '가 나');
    expect(open(intro(name: '가' * 500)).name, '가' * maxNameLength);
    for (final empty in [
      '\u200B \n',
      '\u200D',
      '\u3164\u115F\u1160\uFFA0',
      '\u00AD\u2800',
      '\u0301\uFE0F',
    ]) {
      expect(() => open(intro(name: empty)), throwsFormatException);
    }
    for (final kept in [
      '👨‍👩‍👧‍👦',
      '👩🏽‍❤️‍💋‍👨🏿',
      '🏴󠁧󠁢󠁳󠁣󠁴󠁿',
      'नमस्ते',
      'é',
    ]) {
      expect(open(intro(name: kept)).name, kept);
    }
    expect(
      open(intro(name: '가${'\u0301' * 3000}')).name.length,
      lessThan(20),
      reason: '한 글자에 기호를 끝없이 붙일 수 없다',
    );
    expect(
      () => open(intro(), use: Intro.forAccept('x')),
      throwsFormatException,
    );
    expect(open(intro(photo: photo)).photo, photo);
    final huge = img.encodeJpg(img.Image(width: 5000, height: 16));
    for (final bad in [huge, Uint8List(100), photo.sublist(0, 20)]) {
      expect(open(intro(photo: bad)).photo, isNull);
    }
    final sealed = intro().seal(me, secret, Intro.forInvite);
    for (final cut in [0, 10, 39, sealed.length - 1]) {
      expect(
        () => Intro.open(
          sodium,
          sealed.sublist(0, cut),
          secret,
          Intro.forInvite,
          uid: me.uid,
        ),
        throwsFormatException,
      );
    }
  });

  test('초대 링크만 찾는다', () {
    final server = Uri.parse('https://post.example');
    final link = InviteLink(encodeId(Uint8List(16)), Uint8List(32));
    final (id, secret) = (link.id, encodeId(link.secret));
    expect('${link.on(server)}', 'https://post.example/i/$id#$secret');
    for (final good in [
      'https://post.example/i/$id#$secret',
      '이거 눌러 줘 memory://i/$id#$secret 고마워',
      'https://post.example/i/$id?fbclid=a_1-%20#$secret',
    ]) {
      expect(InviteLink.find(good, server)?.id, id, reason: good);
    }
    for (final bad in [
      '',
      'https://evil.example/i/$id#$secret',
      'https://post.example.evil/i/$id#$secret',
      'https://postXexample/i/$id#$secret',
      'https://post.example/l/$id#$secret',
      'https://post.example/i/$id',
      'https://post.example/i/$id#${secret}A',
      'https://post.example/i/${id.substring(1)}B#$secret',
    ]) {
      expect(InviteLink.find(bad, server), isNull, reason: bad);
    }
  });

  test('S2까지 쓰던 기록에서 올라와도 카드가 그대로다', () async {
    final path = '${world.path}/v1.db';
    final old = await databaseFactoryFfiNoIsolate.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE cards (id TEXT PRIMARY KEY NOT NULL, photo TEXT NOT NULL,
              created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
              is_draft INTEGER NOT NULL CHECK (is_draft IN (0, 1)),
              front TEXT NOT NULL, back TEXT NOT NULL)''');
          await db.execute(
            '''
            CREATE TABLE cutouts (file TEXT PRIMARY KEY NOT NULL,
              width REAL NOT NULL, height REAL NOT NULL, added_at INTEGER NOT NULL)''',
          );
          await db.insert('cards', {
            'id': '1',
            'photo': 'photo_1.jpg',
            'created_at': 1,
            'updated_at': 1,
            'is_draft': 0,
            'front': '{}',
            'back': '{}',
          });
        },
      ),
    );
    await old.close();
    final db = await testDatabase(path);
    addTearDown(db.close);
    expect(await db.query('cards'), hasLength(1));
    expect(await FriendRepository(db).me(), isNull);
    // 새로 만든 기록과 표가 똑같다.
    Future<List<Object?>> tables(Database db) async => [
      for (final r in await db.query(
        'sqlite_master',
        where:
            "type = 'table' AND name NOT IN ('cards', 'cutouts') "
            "AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
        orderBy: 'name',
      ))
        r['sql'],
    ];
    Future<List<Object?>> cardColumns(Database db) async => [
      for (final r in await db.rawQuery('PRAGMA table_info(cards)')) r['name'],
    ];
    final fresh = await testDatabase('${world.path}/new.db');
    addTearDown(fresh.close);
    expect(await tables(db), await tables(fresh));
    expect(await tables(db), hasLength(10));
    expect(await cardColumns(db), await cardColumns(fresh));
  });
}

/// 서버가 가지고 있는 잠긴 소개.
Future<String> _sealedOf(String inviteId, Phone viewer) async {
  final office = PostOffice(
    Identity.decode(await SodiumInit.init(), viewer.keys.value!),
    server: server,
  );
  final answer = await office.send('GET', '/v1/invites/$inviteId');
  office.close();
  return answer['sealed'] as String;
}

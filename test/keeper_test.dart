import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:memory/src/crypto/identity.dart';
import 'package:memory/src/data/vault.dart';
import 'package:memory/src/models/bad_words.dart';
import 'package:memory/src/models/friend.dart';
import 'package:memory/src/models/photo_card.dart';
import 'package:memory/src/models/reaction.dart';
import 'package:memory/src/state/report.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'phones.dart';

final _photo = img.encodeJpg(img.Image(width: 300, height: 400));
final _png = img.encodePng(img.Image(width: 30, height: 20, numChannels: 4));
final _face = img.encodeJpg(img.Image(width: 64, height: 64));

extension on Phone {
  String get uid => friends.office.me.uid;
  Friend friend(Phone p) => friends.find(p.uid)!;
  List<CardInfo> get received => library.received;

  Future<CardInfo> throwTo(
    List<Phone> to,
    String text, {
    String? sticker,
  }) async {
    final id = library.newId();
    await files.write('photo_$id.jpg', _photo);
    final now = DateTime.now();
    final card = PhotoCard(
      id: id,
      photo: 'photo_$id.jpg',
      createdAt: now,
      updatedAt: now,
      isDraft: false,
      front: [
        TextItem(
          1,
          text: text,
          color: const Color(0xFF111111),
          center: const Offset(9, 9),
        ),
        if (sticker != null)
          StickerItem(
            2,
            file: sticker,
            size: const Size(30, 20),
            center: const Offset(9, 9),
          ),
      ],
    );
    await library.save(card);
    await mail.send(card.info, [for (final p in to) friend(p)]);
    await mail.flush();
    return card.info;
  }

  Future<Reaction> react(CardInfo card, Phone to, String text) async {
    final r = mail.newReaction(card, to.uid, card.mid!);
    await library.saveReaction(
      r,
      (await library.open(card.id))!.copyWith(
        front: [
          TextItem(
            1,
            text: text,
            color: const Color(0xFF111111),
            center: const Offset(9, 9),
          ),
        ],
      ),
    );
    await mail.sendReaction(r);
    await mail.flush();
    return r;
  }

  Future<String> textOf(CardInfo info) async =>
      ((await library.open(info.id))!.front.first as TextItem).text;

  /// 저장한 것 모두. 앞뒤가 같은지 볼 때 쓴다.
  Future<List<Object?>> everything() async => [
    keys.value,
    for (final t in await db.query(
      'sqlite_master',
      where: "type = 'table'",
      orderBy: 'name',
    ))
      ...await db.query(t['name']! as String),
    for (final f in [
      for (final f in files.file('x').parent.listSync()) f.path,
    ]..sort())
      '$f ${File(f).lengthSync()}',
  ].map((row) => '$row').toList();
}

Future<(Phone, Phone)> _pair() async {
  final a = await newPhone('민지', photo: _face);
  final b = await newPhone('준호');
  await befriend(a, b);
  return (a, b);
}

/// 앱을 막 깐 새 휴대폰. 이름을 정하지 않았다.
Future<Phone> _bare(String name) async {
  final phone = Phone(name);
  await phone.open();
  addTearDown(phone.close);
  return phone;
}

const _password = '비밀번호 1234';

Matcher _fails(BackupProblem problem) =>
    throwsA(isA<BackupError>().having((e) => e.problem, 'problem', problem));

/// 그림을 그리면서 진짜 서버와도 이야기한다.
class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

Future<void> main() async {
  _Binding();
  useServer();

  group('백업', () {
    test('새 휴대폰에서 가져와 바로 주고받고, 옛 휴대폰은 멈춘다', () async {
      final (a, b) = await _pair();
      final cutout = await a.library.addCutout(_png, const Size(30, 20));
      final sent = await a.throwTo([b], '원래', sticker: cutout.file);
      await b.mail.sync();
      await b.react(b.received.single, a, '덧그림');
      await b.throwTo([a], '받은 것');
      await a.mail.sync();
      final file = await a.keeper.backup(_password, DateTime(2026, 1, 2));
      expect(file.path, endsWith('/MEMORY-2026-01-02.memory'));
      final uid = a.uid;

      // 백업한 뒤 새 휴대폰을 쓰기 전에 온 것.
      await b.throwTo([a], '그사이에 온 것');

      final c = await _bare('새 휴대폰');
      await c.keeper.restore(file, _password);
      expect(c.uid, uid);
      expect(c.friends.me!.name, '민지');
      expect(c.friends.me!.photo, _face);
      expect(c.names, a.names);
      expect(c.library.cutouts.single.file, cutout.file);
      expect(await c.textOf(c.received.single), '받은 것');
      final restored = (await c.library.open(sent.id))!;
      expect(await c.files.readIfExists(restored.photo), _photo);
      expect(await c.files.readIfExists(cutout.file), _png);
      expect(await c.library.drawnReactions(sent.id), hasLength(1));

      await c.mail.sync();
      expect(c.received, hasLength(2));
      await c.throwTo([b], '새 휴대폰에서');
      await b.mail.sync();
      expect(await b.textOf(b.received.first), '새 휴대폰에서');
      await b.throwTo([c], '새 휴대폰으로');
      await c.mail.sync();
      expect(c.received, hasLength(3));

      expect(a.friends.moved, isFalse);
      await expectLater(a.mail.sync(), refused('moved'));
      expect(a.friends.moved, isTrue);
      await a.reopen();
      expect(a.friends.moved, isTrue);
      expect(a.library.cards, hasLength(2));

      // 껐다 켜도 다시 이어받지 않는다.
      c.wire.sent.clear();
      await c.reopen();
      await c.mail.sync();
      expect(c.wire.sent, isNot(contains('POST /v1/devices/claim')));
      expect(Directory('${c.docs.path}/restored').existsSync(), isFalse);
      expect(c.newKeys.value, isNull);
    });

    test('지운 앱을 다시 깔아 가져온다. 서버에 닿지 않아도 나중에 이어받는다', () async {
      final (a, b) = await _pair();
      final file = await a.keeper.backup(_password, DateTime.now());
      final c = await _bare('다시 깐 앱');
      c.wire.offline = true;
      await c.keeper.restore(file, _password);
      expect(c.names, ['준호']);
      await expectLater(c.mail.sync(), refused('offline'));
      await c.reopen();
      c.wire.offline = false;
      await c.throwTo([b], '안녕');
      await b.mail.sync();
      expect(await b.textOf(b.received.single), '안녕');
      await expectLater(a.mail.sync(), refused('moved'));
    });

    test('가져온 휴대폰의 이름표를 다시 백업해 옮길 수 있다', () async {
      final (a, b) = await _pair();
      var from = a;
      for (var i = 0; i < 2; i++) {
        final file = await from.keeper.backup(_password, DateTime.now());
        final next = await _bare('휴대폰 $i');
        await next.keeper.restore(file, _password);
        await next.mail.sync();
        await expectLater(from.mail.sync(), refused('moved'));
        from = next;
      }
      // 옮겨 간 휴대폰의 백업에는 '옮겼다'는 표시가 없다.
      final file = await a.keeper.backup(_password, DateTime.now());
      final back = await _bare('돌아온 휴대폰');
      await back.keeper.restore(file, _password);
      expect(back.friends.moved, isFalse);
      await back.throwTo([b], '돌아왔다');
      await b.mail.sync();
      expect(b.received, hasLength(1));
    });

    test('잘못된 비밀번호, 잘리거나 바뀐 파일은 지금 기록을 건드리지 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      final file = await a.keeper.backup(_password, DateTime.now());
      final good = await file.readAsBytes();
      await b.mail.sync();
      final before = await b.everything();

      Future<void> refuse(
        List<int> bytes,
        BackupProblem why, [
        String? pw,
      ]) async {
        final bad = await File('${world.path}/bad.memory').writeAsBytes(bytes);
        await expectLater(b.keeper.restore(bad, pw ?? _password), _fails(why));
        expect(await b.everything(), before);
        expect(b.newKeys.value, isNull);
        expect(Directory('${b.docs.path}/restoring').existsSync(), isFalse);
        expect(Directory('${b.docs.path}/restored').existsSync(), isFalse);
      }

      Uint8List flip(int i) => Uint8List.fromList(good)..[i] ^= 1;

      await refuse(good, BackupProblem.password, '비밀번호 1235');
      await refuse(const [], BackupProblem.notBackup);
      await refuse(_photo, BackupProblem.notBackup);
      await refuse(good.sublist(0, 30), BackupProblem.notBackup);
      await refuse(Uint8List.fromList(good)..[8] = 2, BackupProblem.newer);
      await refuse(flip(12), BackupProblem.password);
      await refuse(flip(30), BackupProblem.password);
      for (final i in [41, 50, 80, good.length ~/ 2, good.length - 1]) {
        await refuse(flip(i), BackupProblem.damaged);
      }
      for (final n in [41, 60, 70, good.length ~/ 2, good.length - 1]) {
        await refuse(good.sublist(0, n), BackupProblem.damaged);
      }
      await refuse([...good, 0], BackupProblem.damaged);

      // 아무 일도 없었던 것처럼 이어서 쓴다.
      await b.throwTo([a], '멀쩡하다');
      await a.mail.sync();
      expect(a.received, hasLength(1));
    });

    test('백업 파일에는 글, 이름, 열쇠가 보이지 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], 'findme');
      final file = await a.keeper.backup(_password, DateTime.now());
      final text = String.fromCharCodes(await file.readAsBytes());
      for (final secret in ['findme', 'photo_', 'identity', a.uid, b.uid]) {
        expect(text, isNot(contains(secret)));
      }
    });

    test('다 확인한 뒤 꺼지면 다음에 켤 때 마저 바꾼다', () async {
      final (a, _) = await _pair();
      final file = await a.keeper.backup(_password, DateTime.now());
      final c = await newPhone('바꿀 휴대폰');
      await c.files.write('photo_old.jpg', _photo);
      await c.vault.restore(file, _password);
      expect(c.uid, isNot(a.uid));
      await c.reopen();
      expect(c.uid, a.uid);
      expect(c.names, ['준호']);
      expect(await c.files.readIfExists('photo_old.jpg'), isNull);

      // 열쇠와 기록은 바꿨는데 사진 폴더를 바꾸기 전에 꺼졌다.
      final d = await newPhone('또 다른 휴대폰');
      await d.vault.restore(file, _password);
      await d.close();
      d.keys.value = d.newKeys.value;
      await File('${d.docs.path}/restored/memory.db').rename(d.path);
      await d.open();
      expect(d.uid, a.uid);
      expect(Directory('${d.docs.path}/restored').existsSync(), isFalse);
    });

    test('확인하다 꺼지면 지금 기록으로 켜진다', () async {
      final a = await newPhone('민지');
      await Directory('${a.docs.path}/restoring/images')
          .create(recursive: true);
      a.newKeys.value = 'half';
      final uid = a.uid;
      await a.reopen();
      expect(a.uid, uid);
      expect(a.newKeys.value, isNull);
      expect(Directory('${a.docs.path}/restoring').existsSync(), isFalse);
    });
  });

  group('모두 지우기', () {
    Future<List<String>> leftOnServer(String uid) async {
      final db = await databaseFactoryFfi.openDatabase(
        '${world.path}/server/memory.db',
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );
      try {
        return [
          for (final t in await db.query(
            'sqlite_master',
            where: "type = 'table'",
          ))
            for (final row in await db.query(t['name']! as String))
              if ('$row'.contains(uid)) '${t['name']}: $row',
        ];
      } finally {
        await db.close();
      }
    }

    test('가져온 뒤 서버에서 이어받기 전에도 지울 수 있다', () async {
      final (a, _) = await _pair();
      final uid = a.uid;
      final file = await a.keeper.backup(_password, DateTime.now());
      for (final name in ['이어받기 전', '서버에 이미 없음']) {
        final c = await _bare(name);
        c.wire.offline = true;
        await c.keeper.restore(file, _password);
        expect(c.uid, uid);
        await expectLater(c.keeper.erase(), refused('offline'));
        c.wire.offline = false;
        await c.keeper.erase();
        expect(c.friends.me, isNull);
        // 같은 요청을 두 번 받지 않으려는 표시만 몇 분 남는다.
        final left = await leftOnServer(uid);
        expect(left.where((r) => !r.startsWith('nonces')), isEmpty);
      }
    });

    test('서버와 휴대폰에 아무것도 남지 않고, 새로 시작할 수 있다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      await b.mail.sync();
      await b.throwTo([a], '아직 받지 않은 것');
      await a.invite();
      final uid = a.uid;
      expect(await leftOnServer(uid), isNotEmpty);
      await a.keeper.erase();
      expect(await leftOnServer(uid), isEmpty);
      expect(a.friends.ready, isFalse);
      expect(a.friends.me, isNull);
      expect(a.keys.value, isNull);
      expect(a.library.cards, isEmpty);
      expect(
        [for (final f in a.docs.listSync(recursive: true)) f.path]
          ..remove(a.path),
        isEmpty,
      );
      await a.files.file('x').parent.create();
      await a.friends.start(const Me(name: '새 이름'));
      expect(a.uid, isNot(uid));
      await befriend(a, b);
      await a.throwTo([b], '다시');
      await b.mail.sync();
      expect(b.received, hasLength(2), reason: '이미 받은 사진은 남는다');
    });

    test('서버에 닿지 못하면 아무것도 지우지 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '원래');
      final before = await a.everything();
      a.wire.offline = true;
      await expectLater(a.keeper.erase(), refused('offline'));
      expect(await a.everything(), before);
      a.wire.offline = false;
      await b.throwTo([a], '계속 쓴다');
      await a.mail.sync();
      expect(a.received, hasLength(1));
    });

    test('답을 받지 못했어도 다시 지울 수 있고, 이름표가 되살아나지 않는다', () async {
      final (a, _) = await _pair();
      final uid = a.uid;
      a.wire.loseAnswerOf = '/v1/me';
      await expectLater(a.keeper.erase(), refused('offline'));
      a.wire.loseAnswerOf = null;
      await a.keeper.erase();
      expect(await leftOnServer(uid), isEmpty);
    });

    test('지우다 꺼지면 다음에 켤 때 마저 지운다', () async {
      final a = await newPhone('민지');
      await File('${a.docs.path}/erasing').create();
      await a.reopen();
      expect(a.friends.me, isNull);
      expect(a.keys.value, isNull);
      expect(File('${a.docs.path}/erasing').existsSync(), isFalse);
    });

    test('옮긴 휴대폰에서 지워도 새 휴대폰의 이름표는 그대로다', () async {
      final (a, b) = await _pair();
      final c = await _bare('새 휴대폰');
      await c.keeper.restore(
        await a.keeper.backup(_password, DateTime.now()),
        _password,
      );
      await c.mail.sync();
      await expectLater(a.mail.sync(), refused('moved'));
      await a.keeper.erase();
      expect(a.friends.me, isNull);
      await b.throwTo([c], '새 휴대폰으로');
      await c.mail.sync();
      expect(c.received, hasLength(1));
    });
  });

  group('이름 바꾸기', () {
    test('친구들에게만 알리고, 앞의 것이 늦게 와도 되돌아가지 않는다', () async {
      final (a, b) = await _pair();
      await a.friends.change('민지2', null);
      await a.mail.tell();
      await b.mail.sync();
      expect(b.names, ['민지2']);
      expect(b.friends.friends.single.photo, isNull);
      expect(b.mail.takeArrived(), isEmpty, reason: '새 사진이 아니다');
      expect(a.wire.sent.where((s) => s == 'POST /v1/messages'), hasLength(1));
      await a.mail.tell();
      expect(a.wire.sent.where((s) => s == 'POST /v1/messages'), hasLength(1));

      final late = b.friends.friends.single;
      await b.friends.receiveProfile(late, {'v': 1, 'name': '옛 이름'}, 1);
      expect(b.names, ['민지2']);
      for (final bad in [
        {'v': 1, 'name': '  '},
        {'v': 1},
      ]) {
        await expectLater(
          b.friends.receiveProfile(late, bad, 1 << 45),
          throwsFormatException,
        );
      }
      expect(b.names, ['민지2']);
    });

    test('인터넷이 없으면 다음에 알리고, 그사이 새 친구에게도 알린다', () async {
      final (a, b) = await _pair();
      final c = await newPhone('서연');
      final old = await a.invite();
      a.wire.offline = true;
      await a.friends.change('바뀐 이름', _face);
      await expectLater(a.mail.tell(), refused('offline'));
      await a.reopen();
      a.wire.offline = false;
      // 옛 이름이 든 초대로 친구가 됐다.
      await c.friends.accept(await c.friends.read(old));
      await a.mail.sync();
      await a.mail.tell();
      for (final p in [b, c]) {
        await p.mail.sync();
        expect(p.names, contains('바뀐 이름'));
        expect(p.friends.friends.last.photo ?? _face, _face);
      }
      final d = await newPhone('하준');
      expect((await d.friends.read(await a.invite())).intro.name, '바뀐 이름');
    });
  });

  group("'열어 봤어요'", () {
    Future<Object?> seenAt(Phone p) async =>
        (await p.db.query('deliveries')).last['seen_at'];

    test('켠 사람만 알리고, 끄면 알리지 않는다', () async {
      final (a, b) = await _pair();
      final first = await a.throwTo([b], '하나');
      await b.mail.sync();
      expect(b.friends.tellSeen, isFalse);
      await b.library.markSeen(b.received.single);
      await b.mail.tell();
      await a.mail.sync();
      expect(await seenAt(a), isNull);

      await b.mail.setTellSeen(true);
      await b.reopen();
      expect(b.library.tellSeen, isTrue);
      await a.throwTo([b], '둘');
      await b.mail.sync();
      await b.library.markSeen(b.received.first);
      await b.mail.tell();
      await a.mail.sync();
      expect(await seenAt(a), isNotNull);
      expect(a.library.deliveriesOf(first.id).single.seenAt, isNull);
      expect(a.mail.takeArrived(), isEmpty);
      expect(a.library.hasNews(a.library.mine.first), isFalse);

      await a.throwTo([b], '셋');
      await b.mail.sync();
      b.wire.offline = true;
      await b.library.markSeen(b.received.first);
      await expectLater(b.mail.tell(), refused('offline'));
      await b.mail.setTellSeen(false);
      b.wire.offline = false;
      await b.mail.tell();
      await a.mail.sync();
      expect(await seenAt(a), isNull);
    });
  });

  group('차단', () {
    test('차단한 사람의 사진, 반응, 초대, 알림이 모두 막힌다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '차단 전');
      await b.mail.sync();
      await b.throwTo([a], '반응할 것');
      await a.mail.sync();
      final invite = await a.invite();
      await b.friends.block(b.friend(a));
      expect(b.friends.blocked.single.uid, a.uid);

      await a.throwTo([b], '차단 뒤');
      await a.react(a.received.single, b, '몰래');
      await a.friends.change('바꾼 이름', null);
      await a.mail.tell();
      await b.mail.sync();
      expect(b.received, hasLength(1));
      expect(await b.db.query('reactions'), isEmpty);
      expect(b.friends.find(a.uid)!.name, '민지');
      await expectLater(b.friends.read(invite), refused('you_blocked'));

      await b.friends.unblock(a.uid);
      expect(b.friends.blocked, isEmpty);
      await a.throwTo([b], '푼 뒤');
      await b.mail.sync();
      expect(b.received, hasLength(2));
    });
  });

  group('흐리게 보여 주기', () {
    test('새 친구의 첫 사진과 민감할 수 있는 사진만 가린다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '첫 사진');
      await b.mail.sync();
      expect(b.library.isVeiled(b.received.single), isTrue);
      expect(b.library.isFirst(b.received.single), isTrue);
      await b.library.markSeen(b.received.single);
      expect(b.library.isVeiled(b.received.single), isFalse);

      await a.throwTo([b], '둘째');
      await b.mail.sync();
      expect(b.library.isVeiled(b.received.first), isFalse);
      b.sensitive = true;
      await a.throwTo([b], '셋째');
      await b.mail.sync();
      expect(b.library.isVeiled(b.received.first), isTrue);
      expect(b.library.isFirst(b.received.first), isFalse);
      await b.reopen();
      expect(b.library.isVeiled(b.received.first), isTrue);
      await b.library.markSeen(b.received.first);
      expect(b.library.isVeiled(b.received.first), isFalse);
    });
  });

  group('오려 둔 사진', () {
    test('지워도 이미 붙인 카드에는 남고, 쓰지 않는 파일은 다음에 치운다', () async {
      final (a, b) = await _pair();
      final used = await a.library.addCutout(_png, const Size(30, 20));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final unused = await a.library.addCutout(_png, const Size(30, 20));
      await a.throwTo([b], '원래', sticker: used.file);
      for (final c in [...a.library.cutouts]) {
        await a.library.deleteCutout(c);
      }
      expect(a.library.cutouts, isEmpty);
      await a.reopen();
      expect(a.library.cutouts, isEmpty);
      expect(await a.files.readIfExists(used.file), isNotNull);
      expect(await a.files.readIfExists(unused.file), isNull);
    });
  });

  group('신고', () {
    test('운영자의 열쇠로만 열리고, 신고한 사람은 남지 않는다', () async {
      final (a, b) = await _pair();
      await a.throwTo([b], '나쁜 말');
      await b.mail.sync();
      final card = (await b.library.open(b.received.single.id))!;
      final key = '${world.path}/report.key';
      Future<String> tool(List<String> args) async {
        final r = await Process.run('go', [
          'run',
          './cmd/reports',
          ...args,
        ], workingDirectory: 'server');
        expect(r.exitCode, 0, reason: '${r.stderr}');
        return '${r.stdout}';
      }

      final public = RegExp(r'MEMORY_REPORT_KEY=(\S+)')
          .firstMatch(await tool(['keygen', key]))![1]!;
      Future<void> report(String key) => sendReport(
        b.friends.office,
        b.files,
        card,
        from: card.from!,
        name: '민지',
        at: card.createdAt,
        reason: ReportReason.abuse,
        key: key,
      );
      await expectLater(report(''), throwsA(isA<NoReports>()));
      await report(public);

      final out = Directory('${world.path}/reports');
      final said = await tool([
        'open',
        '-key',
        key,
        '-dir',
        '${world.path}/server',
        '-out',
        out.path, //
      ]);
      expect(said, contains('새로 연 신고 1개'));
      final folder = out.listSync().single.path;
      final text = await File('$folder/신고.txt').readAsString();
      expect(text, allOf(contains('괴롭히거나'), contains(a.uid), contains('민지')));
      expect(text, isNot(contains(b.uid)));
      for (final side in ['앞면', '뒷면']) {
        final picture = img.decodeJpg(
          await File('$folder/$side.jpg').readAsBytes(),
        )!;
        expect((picture.width, picture.height), (786, 1704));
      }
      expect('$serverLog', isNot(contains('나쁜 말')));
      expect(decodeId(public, 32), hasLength(32));
    });
  });

  test('심한 욕설만 막는다', () {
    for (final bad in [
      '씨발', '씨1발', '야 이 병신아', '개새끼', '개 새끼야 개새끼', 'ㅅㅂ', '좆같네', //
      'fuck you',
      'FUUUCK',
      'what the fucking',
      '느금마',
      '시발',
      '야이병신아',
      '이병신',
      '니애미', '창녀',
    ]) {
      expect(hasBadWords(bad), isTrue, reason: bad);
    }
    for (final fine in [
      '날씨 발표', '아저씨 발 조심', '시발점', '시발역에서 만나', '병신년', '강아지 새끼', //
      '아버지 발', '글씨 팔아요', 'Scunthorpe', 'class', '고등어 새 끼니', 'ㅅㄱ', '창녕', '안녕',
      '질병신고', '간병신청', '문병신청', '이병신고합니다', '언니에미안', '시발음',
      '여기서 시발된', '유리창녀석', '언니에미안해',
    ]) {
      expect(hasBadWords(fine), isFalse, reason: fine);
    }
  });

  test('욕설이 든 사진은 보내지도 링크로 만들지도 않는다', () async {
    final (a, b) = await _pair();
    await expectLater(a.throwTo([b], '씨발'), throwsA(isA<BadWords>()));
    final card = (await a.library.open(a.library.cards.single.id))!;
    await expectLater(a.mail.links.create(card), throwsA(isA<BadWords>()));
    expect(a.wire.sent.where((s) => s.contains('messages')), isEmpty);
  });
}

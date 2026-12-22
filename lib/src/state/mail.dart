import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sodium/sodium.dart' show Sodium;

import '../crypto/envelope.dart';
import '../crypto/identity.dart';
import '../crypto/package.dart';
import '../data/file_store.dart';
import '../data/mail_repository.dart';
import '../data/sensitivity.dart';
import '../models/bad_words.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../net/post_office.dart';
import 'friends.dart';
import 'library.dart';
import 'links.dart';
import 'one_at_a_time.dart';

/// 도착한 것 하나. 반응이면 [card]는 그 반응을 단 카드다.
typedef Arrival = ({CardInfo card, Reaction? reaction});

/// 사진을 보내고 받는다. 보낼 것은 먼저 휴대폰에 적어 두고, 될 때까지 다시 보낸다.
class Mail extends ChangeNotifier {
  Mail(
    this._library,
    this._friends,
    this._repository, {
    DateTime Function() clock = DateTime.now,
    this._isSensitive = isSensitive,
  }) : _now = clock {
    _library.tellSeen = _friends.tellSeen;
  }

  final DateTime Function() _now;
  final Future<bool> Function(List<String> paths) _isSensitive;

  final Library _library;
  final Friends _friends;
  final MailRepository _repository;

  /// 이 동안은 서버에 아무것도 보내지 않아서 되돌릴 수 있다.
  static const undoTime = Duration(seconds: 5);

  /// 한 번에 고를 수 있는 사람.
  static const maxPeople = 20;

  static const _waits = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(hours: 1),
  ];
  static const _giveUp = Duration(days: 30);
  static const _remember = Duration(days: 60);

  /// 아직 되돌릴 수 있는 것.
  final _undoable = <String>{};

  /// 이번에는 다시 받아 보지 않을 우편. 내용이 깨져서 왔거나 새 버전의 것이다.
  final _later = <String>{};

  /// 이 버전이 모르는 것을 친구마다 이만큼만 우편함에 남겨 둔다.
  static const mostNewer = 50;
  final _newer = <String, Set<String>>{};
  bool _toldNewer = false;

  /// 앱을 업데이트해야 볼 수 있는 것이 왔는지. 앱을 켤 때마다 한 번만 참이다.
  bool takeNewer() {
    if (_toldNewer || _newer.isEmpty) return false;
    return _toldNewer = true;
  }

  List<Arrival> _arrived = [];
  Timer? _timer;
  Future<void>? _pumping;

  /// 휴대폰에 적지 못해 멈춘 횟수와 쉬는 때. 다음에 할 시각도 적지 못하므로 여기에만 둔다.
  int _stumbles = 0;
  DateTime? _restUntil;
  bool _disposed = false;

  /// 마지막으로 보낼 때 막힌 까닭. 사진은 이 휴대폰에서 기다리고, 풀리면 저절로 간다.
  /// [PostError.offline], [storageFull], [serverFull] 가운데 하나이거나 null.
  String? get trouble => _trouble;
  String? _trouble;

  /// 내가 맡긴 사진이 한도에 닿았다. 친구가 받으면 자리가 난다.
  static const storageFull = 'storage_full';

  /// 서버 전체에 자리가 없다.
  static const serverFull = 'server_full';

  /// 카드를 지우고 되돌리지 않았다. 그 카드의 링크도 바로 끝낸다.
  Future<void> finishDelete(CardInfo card) async {
    _library.finishDelete(card);
    if (_friends.ready) await _endLinks();
  }

  Timer? _linkTimer;

  /// 지운 카드의 링크를 끝낸다. 연결되지 않으면 앱을 쓰는 동안 1분마다 다시 해 본다.
  Future<void> _endLinks() async {
    var done = false;
    await _quietly(() async => done = await links.endOrphans());
    _linkTimer?.cancel();
    _linkTimer = null;
    if (done || _disposed) return;
    _linkTimer = Timer(const Duration(minutes: 1), _endLinks);
  }

  /// 앱 밖으로 보내고 여는 링크.
  late final links = Links(_library, _friends, _repository, _now, _isSensitive);

  Sodium get _sodium => _friends.office.me.sodium;

  /// 알림을 눌러 들어왔다. 무엇을 하던 중이든 도착한 사진을 보여 준다.
  bool showNow = false;

  /// 아직 화면에 알리지 않은 도착한 사진. 한 번 가져가면 비워진다.
  List<Arrival> takeArrived() {
    final arrived = _arrived;
    _arrived = [];
    return arrived;
  }

  /// [after]가 지나고 [undoTime] 뒤에 보낸다. 사진이 날아가는 동안에는 되돌리기가
  /// 보이지 않으므로 그만큼 늦춘다. [undo]에 쓸 번호를 준다.
  /// 너무 크면 [TooBig], 심한 욕설이 있으면 [BadWords], 카드를 읽을 수 없으면
  /// [FormatException].
  Future<String> send(
    CardInfo info,
    List<Friend> to, {
    Duration after = Duration.zero,
  }) async {
    final card = await _library.open(info.id);
    if (card != null) checkWords(card);
    final mid = encodeId(_sodium.randombytes.buf(16));
    final key = await _pack(info.id, mid);
    return _add(
      mid,
      info.id,
      key,
      after,
      (o) => _repository.add(o, [for (final f in to.take(maxPeople)) f.uid]),
    );
  }

  /// 그릴 반응 하나. [ref]로 부르는 카드를 주고받은 [peer]에게만 간다.
  Reaction newReaction(CardInfo card, String peer, String ref) => Reaction(
    id: encodeId(_sodium.randombytes.buf(16)),
    cardId: card.id,
    peer: peer,
    mine: true,
    ref: ref,
    at: null,
  );

  /// 그려서 적어 둔 반응을 던진다. 나머지는 [send]와 같다. 그 친구와 이 카드에
  /// 쌓인 것이 모두 합해 너무 많으면 [ReactionsFull].
  Future<String> sendReaction(
    Reaction reaction, {
    Duration after = Duration.zero,
  }) async {
    final drawing = (await _repository.reaction(reaction.id))?.drawing;
    if (drawing == null) throw const FormatException('Card is gone');
    checkWords(drawing);
    final weight = await CardPackage.weightOf(
      drawing,
      _library.files.readIfExists,
    );
    final before = await _repository.reactionTotals(
      reaction.cardId,
      reaction.peer,
    );
    if (weight > CardPackage.mostWeight) throw const TooBig();
    if (before.weight + weight > CardPackage.mostWeight) {
      throw const ReactionsFull();
    }
    final key = await _pack(reaction.cardId, reaction.id);
    // 상대의 시계가 조금 빨라도, 보고 그린 것보다 앞에 놓이지 않게 한다.
    var at = _friends.office.now();
    for (final r in _library.reactionsOf(reaction.cardId)) {
      if (r.peer != reaction.peer) continue;
      if (r.at case final last? when !at.isAfter(last)) {
        at = last.add(const Duration(milliseconds: 1));
      }
    }
    return _add(
      reaction.id,
      reaction.cardId,
      key,
      after,
      (o) => _repository.addReaction(o, at, weight),
    );
  }

  Future<String> _add(
    String mid,
    String cardId,
    Uint8List key,
    Duration after,
    Future<bool> Function(Outgoing) write,
  ) async {
    final now = _now();
    // 적는 순간 다른 것을 보내던 일이 이것까지 가져가지 않게 먼저 넣는다.
    _undoable.add(mid);
    final added = await write(
      Outgoing(
        mid: mid,
        cardId: cardId,
        key: key,
        addedAt: now,
        nextAt: now.add(after + undoTime),
      ),
    );
    if (!added) {
      _undoable.remove(mid);
      await _deleteFile(mid);
      throw const FormatException('Card is gone');
    }
    await _library.refreshDeliveries();
    await _schedule();
    return mid;
  }

  /// 이미 보내기 시작했으면 false.
  Future<bool> undo(String mid) async {
    if (!_undoable.remove(mid)) return false;
    await _repository.cancel(mid);
    await _deleteFile(mid);
    await _library.refreshDeliveries();
    await _schedule();
    return true;
  }

  /// 앱을 나갈 때. 되돌리기를 기다리지 않고 바로 보낸다.
  Future<void> flush() async {
    _undoable.clear();
    await _repository.hurry(_now());
    await pump();
    await _quietly(tell);
  }

  /// 바뀐 내 이름과 사진, '열어 봤어요'를 친구들에게 알린다. 보내지 못한 것은 기록에
  /// 남아 있어서 다음에 다시 한다. 상대 휴대폰은 알림 없이 받는다.
  Future<void> tell() => _telling();

  /// [tell]과 같지만 실패해도 조용히 넘어간다. 다음에 다시 한다.
  Future<void> tellSoon() => _quietly(tell);

  late final _telling = OneAtATime(_tell);

  Future<void> _tell() async {
    if (!_friends.ready || _friends.moved) return;
    final office = _friends.office;
    Future<void> send(List<Friend> to, Envelope envelope) => office.send(
      'POST',
      '/v1/messages',
      {
        'mid': envelope.mid,
        'blob': ?envelope.parcel?.blob,
        'quiet': true,
        'envelopes': [
          for (final f in to)
            {'to': f.uid, 'sealed': base64.encode(envelope.seal(office.me, f))},
        ],
      },
    );

    final me = _friends.me!;
    final untold = await _friends.untold();
    for (var i = 0; i < untold.length && !_disposed; i += maxPeople) {
      final to = untold.skip(i).take(maxPeople).toList();
      final (:key, :sealed) = await CardPackage.seal(
        _sodium,
        utf8.encode(
          jsonEncode({
            'v': 1,
            'name': me.name,
            if (me.photo case final photo?) 'photo': base64.encode(photo),
          }),
        ),
      );
      final blob = await office.reserve(sealed);
      await office.upload(blob, sealed);
      await send(
        to,
        Envelope.profile(
          mid: encodeId(_sodium.randombytes.buf(16)),
          parcel: (
            blob: blob,
            sha: Uint8List.fromList(sha256.convert(sealed).bytes),
            key: key,
          ),
          version: me.version,
          at: office.now(),
        ),
      );
      await _friends.setTold(to, me.version);
    }

    if (!_friends.tellSeen) return;
    for (final MapEntry(key: uid, value: all)
        in (await _repository.receipts()).entries) {
      final friend = _friends.find(uid);
      if (friend == null) continue;
      for (var i = 0; i < all.length && !_disposed; i += Envelope.mostCards) {
        final cards = all.skip(i).take(Envelope.mostCards).toList();
        await send(
          [friend],
          Envelope.seen(
            mid: encodeId(_sodium.randombytes.buf(16)),
            cards: cards,
            at: office.now(),
          ),
        );
        await _repository.setReceiptsSent(uid, cards);
      }
    }
  }

  /// '열어 봤어요'를 켜거나 끈다. 켜기 전에 연 사진은 알리지 않는다.
  Future<void> setTellSeen(bool value) async {
    await _friends.setTellSeen(value);
    _library.tellSeen = value;
    if (!value) await _repository.dropReceipts();
  }

  /// 더는 아무것도 보내거나 받지 않는다. 기록을 바꾸거나 지우기 전에 부른다.
  Future<void> stop() async {
    _disposed = true;
    _timer?.cancel();
    _linkTimer?.cancel();
    _friends.stop();
    for (final work in [_pumping, _telling.running, _syncing.running]) {
      try {
        await work;
      } on Exception {
        // 이미 멈추는 중이다.
      }
    }
  }

  /// 보내지 못한 것을 다시 보낸다. 기다리던 것도 바로 보낸다.
  Future<void> retry(String cardId) async {
    await _repository.retry(cardId, _now());
    await _library.refreshDeliveries();
    await wake();
  }

  /// 기다리던 것을 지금 보내 본다. 되돌리기를 기다리는 것은 그대로 둔다.
  Future<void> wake() async {
    await _repository.hurry(_now(), except: {..._undoable});
    await pump();
  }

  Future<Uint8List> _pack(String cardId, String mid) async {
    final reaction = (await _repository.reaction(mid))?.drawing;
    final card = reaction ?? await _library.open(cardId);
    if (card == null) throw const FormatException('Unreadable card');
    final package = await CardPackage.pack(
      card,
      _library.files.readIfExists,
      withPhoto: reaction == null,
    );
    final (:key, :sealed) = await CardPackage.seal(_sodium, package);
    await _library.files.write(Outgoing.fileOf(mid), sealed);
    return key;
  }

  Future<void> _deleteFile(String mid) async {
    try {
      await _library.files.file(Outgoing.fileOf(mid)).delete();
    } on FileSystemException {
      // 다음에 앱을 켤 때 정리한다.
    }
  }

  // 보내기

  /// 때가 된 것을 모두 보낸다. 여러 번 불러도 한 번에 하나만 돈다.
  Future<void> pump() => _pumping ??= _pump().whenComplete(() {
    _pumping = null;
    return _schedule();
  });

  Future<void> _pump() async {
    while (_friends.ready && !_disposed) {
      final now = _now();
      final due = [
        for (final o in await _repository.waiting())
          if (!o.nextAt!.isAfter(now)) o,
      ];
      if (due.isEmpty) return;
      for (final o in due) {
        _undoable.remove(o.mid);
        try {
          await _deliver(o);
          _stumbles = 0;
          _restUntil = null;
        } on Object {
          _restUntil = _now().add(_waitAfter(_stumbles++));
          rethrow;
        }
      }
    }
  }

  /// 기다리지 않는 일. 저장소를 읽지 못해도 다음 기회에 다시 한다.
  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on Exception catch (e) {
      debugPrint('mail failed: ${e.runtimeType}');
    }
  }

  Future<void> _schedule() async {
    final waiting = await _repository.waiting();
    _timer?.cancel();
    _timer = null;
    if (waiting.isEmpty || _disposed || _pumping != null) return;
    var next = waiting.first.nextAt!;
    if (_restUntil case final rest? when rest.isAfter(next)) next = rest;
    final wait = next.difference(_now());
    _timer = Timer(
      wait.isNegative ? Duration.zero : wait,
      () => _quietly(pump),
    );
  }

  Future<void> _deliver(Outgoing o) async {
    try {
      await _tryDeliver(o);
      _setTrouble(null);
    } on PostError catch (e) {
      debugPrint('send failed: ${e.code}');
      _setTrouble(
        const {PostError.offline, storageFull, serverFull}.contains(e.code)
            ? e.code
            : null,
      );
      if (e.canRetry || const {storageFull, _gone}.contains(e.code)) {
        await _wait(o);
      } else {
        await _fail(o);
      }
    } on FileSystemException {
      // 저장 공간이 없어 다시 묶지 못했다.
      await _wait(o);
    } on FormatException {
      await _fail(o);
    } on TooBig {
      await _fail(o);
    }
  }

  /// 서버에 그 번호의 자리가 없다. 오래 기다리는 사이 서버가 치웠다.
  static const _gone = 'not_found';

  Future<void> _wait(Outgoing o) =>
      _repository.delay(o.mid, o.tries + 1, _now().add(_waitAfter(o.tries)));

  static Duration _waitAfter(int tries) =>
      _waits[tries.clamp(0, _waits.length - 1)];

  Future<void> _fail(Outgoing o) async => _settle(o, {
    for (final uid in await _repository.waitingFor(o.mid))
      uid: DeliveryState.failed,
  });

  Future<void> _settle(Outgoing o, Map<String, DeliveryState> results) async {
    final done = await _repository.settle(o.mid, results, _now());
    if (done) await _deleteFile(o.mid);
    await _library.refreshDeliveries();
    await _friends.refresh();
  }

  void _setTrouble(String? value) {
    if (_trouble == value) return;
    _trouble = value;
    if (!_disposed) notifyListeners();
  }

  Future<void> _tryDeliver(Outgoing o) async {
    if (_now().difference(o.addedAt) > _giveUp) return _fail(o);
    final to = <Friend>[];
    final lost = <String, DeliveryState>{};
    for (final uid in await _repository.waitingFor(o.mid)) {
      switch (_friends.find(uid)) {
        case final friend? when friend.state == FriendState.friend:
          to.add(friend);
        case _:
          lost[uid] = DeliveryState.failed;
      }
    }
    // 되돌렸거나 카드를 지웠으면 받을 사람이 없다.
    if (lost.isNotEmpty || to.isEmpty) await _settle(o, lost);
    if (to.isEmpty) return;

    var key = o.key, blob = o.blob, uploaded = o.uploaded;
    final file = _library.files.file(o.file);
    if (!await file.exists()) {
      key = await _pack(o.cardId, o.mid);
      await _repository.setKey(o.mid, key);
      (blob, uploaded) = (null, false);
    }
    final sealed = await file.readAsBytes();
    final sha = Uint8List.fromList(sha256.convert(sealed).bytes);
    final office = _friends.office;
    try {
      if (blob == null) {
        blob = await office.reserve(sealed);
        await _repository.setBlob(o.mid, blob);
      }
      if (!uploaded) {
        await office.upload(blob, sealed);
        await _repository.setBlob(o.mid, blob, uploaded: true);
      }
      // 올리는 사이에 카드를 지웠으면 보내지 않는다.
      if (await _repository.find(o.mid) == null) return;
      final envelope = Envelope(
        mid: o.mid,
        parcel: (blob: blob, sha: sha, key: key),
        at: office.now(),
        reaction: switch ((await _repository.reaction(o.mid))?.info) {
          Reaction(:final ref, :final at?) => (ref: ref, at: at),
          _ => null,
        },
      );
      final answer = await office.send('POST', '/v1/messages', {
        'mid': o.mid,
        'blob': blob,
        'envelopes': [
          for (final f in to)
            {'to': f.uid, 'sealed': base64.encode(envelope.seal(office.me, f))},
        ],
      });
      final results = answer['results'];
      if (results is! Map) throw const PostError(PostError.offline);
      await _settle(o, {
        for (final f in to)
          f.uid: results[f.uid] == 'sent'
              ? DeliveryState.sent
              : DeliveryState.failed,
      });
    } on PostError catch (e) {
      // 다음에는 처음부터 다시 올린다.
      if (e.code == _gone) await _repository.setBlob(o.mid, null);
      rethrow;
    }
  }

  // 받기

  /// 못 보낸 것을 다시 보내고 우편함을 연다. 받는 도중에 부르면 끝난 뒤 한 번 더 받는다.
  Future<void> sync() => _syncing();
  late final _syncing = OneAtATime(_sync);

  Future<void> _sync() async {
    if (!_friends.ready) return;
    unawaited(_quietly(wake));
    unawaited(_endLinks());
    unawaited(_quietly(tell));
    final arrived = <Arrival>[];
    try {
      for (final item in await _friends.sync()) {
        if (_disposed) return;
        if (_later.contains(item['id'])) continue;
        await _receive(item, arrived);
      }
    } finally {
      // 함께 온 것은 다 받은 뒤 한 번에 알린다. 도중에 끊겼으면 받은 것만 알린다.
      if (arrived.isNotEmpty) {
        _arrived = [..._arrived, ...arrived];
        if (!_disposed) notifyListeners();
      }
    }
    await _repository.forgetReceivedBefore(_now().subtract(_remember));
  }

  /// 다 저장한 뒤에만 '받았음'을 보낸다. 믿을 수 없는 것은 저장하지 않고 치운다.
  Future<void> _receive(
    Map<String, dynamic> item,
    List<Arrival> arrived,
  ) async {
    final office = _friends.office;
    if (item case {
      'id': final String id,
      'mid': final String mid,
      'from': final String uid,
      'sealed': final String sealed,
      'at': final int at,
    }) {
      Future<void> done() async {
        await office.send('POST', '/v1/inbox/$id/ack');
      }

      final from = _friends.find(uid);
      if (from == null || from.state == FriendState.ended) {
        // 치우면 사진이 사라진다. 친구가 된 다음에 열게 우편함에 둔다.
        if (await _friends.isJoining(uid)) return;
        return done();
      }
      if (from.state != FriendState.friend) return done();
      if (await _repository.hasReceived(uid, mid)) return done();
      const known = CardPackage.formatVersion;
      Future<void> keepNewer() async {
        final kept = _newer[uid] ??= {};
        if (kept.length >= mostNewer) return done();
        kept.add(id);
        _later.add(id);
        if (!_toldNewer && !_disposed) notifyListeners();
      }

      if (await _repository.isNewer(uid, mid, known)) return keepNewer();
      final bool whole;
      try {
        whole = await _open(
          item,
          from,
          mid,
          base64.decode(sealed),
          at,
          arrived,
        );
      } on NewerEnvelope {
        return keepNewer();
      } on FormatException catch (e) {
        debugPrint('mail refused: ${e.message}');
        return done();
      } on PostError catch (e) {
        if (e.code != _gone) rethrow;
        return done();
      }
      if (!whole) {
        _later.add(id);
        return;
      }
      await _friends.refresh();
      await done();
    }
  }

  /// 꾸러미를 받아 풀고 파일과 기록까지 저장한다. 화면에 알릴 것은 [arrived]에 넣는다.
  /// 오는 길에 깨졌으면 false.
  Future<bool> _open(
    Map<String, dynamic> item,
    Friend from,
    String mid,
    Uint8List sealed,
    int at,
    List<Arrival> arrived,
  ) async {
    final office = _friends.office;
    final envelope = Envelope.open(office.me, from, mid, sealed);
    // 서버는 30일까지만 맡아 둔다. 받은 적 있는지 잊은 뒤에 다시 준 것이면 버린다.
    if (office.now().difference(envelope.at) > _remember) {
      throw const FormatException('Too old');
    }
    if (envelope.kind == Kind.seen) {
      await _repository.setOpenedBy(from.uid, envelope.cards, envelope.at);
      await _library.refreshDeliveries();
      return true;
    }
    final parcel = envelope.parcel!;
    CardInfo? reacted;
    if (envelope.reaction case (:final ref, at: _)) {
      // 원래 카드를 지웠으면 내려받지 않고 조용히 버린다.
      final cardId = await _repository.cardOf(ref, from.uid);
      reacted = _library.cards.where((c) => c.id == cardId).firstOrNull;
      if (reacted == null) throw const FormatException('Card is gone');
      final before = await _repository.reactionTotals(reacted.id, from.uid);
      // 서로 동시에 던졌을 수 있어 하나만큼은 더 받는다.
      if (before.count >= Reaction.most ||
          before.weight > CardPackage.mostWeight) {
        throw const FormatException('Too many reactions');
      }
    }
    if (item['blob']
        case {
          'id': final String blob,
          'size': final int size,
          'sha256': final String sha,
        }
        when blob == parcel.blob &&
            size <= CardPackage.maxSealed &&
            sha == base64.encode(parcel.sha)) {
      final bytes = await office.download(blob, size);
      if (!listEquals(sha256.convert(bytes).bytes, parcel.sha)) return false;
      final package = await CardPackage.open(_sodium, bytes, parcel.key);
      if (envelope.kind == Kind.profile) {
        CardPackage.checkDepth(package);
        final json = jsonDecode(utf8.decode(package));
        if (json is! Map<String, dynamic>) {
          throw const FormatException('Bad profile');
        }
        await _friends.receiveProfile(from, json, envelope.version);
        return true;
      }
      final id = reacted?.id ?? 'r${_library.newId()}';
      final part = _library.newId();
      final now = _now();
      final cameAt = DateTime.fromMillisecondsSinceEpoch(
        at.clamp(0, now.millisecondsSinceEpoch ~/ 1000) * 1000,
      );
      PhotoCard card;
      final Map<String, Uint8List> files;
      final int weight;
      try {
        (:card, :files) = await CardPackage.unpack(
          package,
          id: id,
          at: cameAt,
          from: from.uid,
          mid: mid,
          nameOf: (n) => reacted == null
              ? FileStore.receivedName(id, n)
              : FileStore.reactionName(id, part, n),
          withPhoto: reacted == null,
        );
        weight = reacted == null
            ? 0
            : await CardPackage.weightOf(card, (name) async => files[name]);
        if (weight > CardPackage.mostWeight) {
          throw const FormatException('Too heavy');
        }
      } on NewerEnvelope {
        // 다 받아 봐야 알 수 있어서, 켤 때마다 다시 받지 않게 적어 둔다.
        await _repository.addNewer(from.uid, mid, CardPackage.formatVersion);
        rethrow;
      }
      for (final MapEntry(key: name, value: bytes) in files.entries) {
        await _library.files.write(name, bytes);
      }
      final sensitive = await _isSensitive([
        for (final name in files.keys) _library.files.file(name).path,
      ]);
      if (reacted == null) {
        card = card.copyWith(sensitive: sensitive);
        await _repository.receive(card, mid);
        _library.add(card.info);
        arrived.add((card: card.info, reaction: null));
        return true;
      }
      final (:ref, at: thrown) = envelope.reaction!;
      final latest = office.now().add(const Duration(minutes: 5));
      final reaction = Reaction(
        id: mid,
        cardId: id,
        peer: from.uid,
        mine: false,
        ref: ref,
        at: thrown.isAfter(latest) ? latest : thrown,
        sensitive: sensitive,
      );
      await _repository.receiveReaction(reaction, card, weight);
      await _library.refreshDeliveries();
      arrived.add((card: reacted, reaction: reaction));
      return true;
    }
    throw const FormatException('Wrong package');
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _linkTimer?.cancel();
    super.dispose();
  }
}

class MailScope extends InheritedNotifier<Mail> {
  const MailScope({super.key, required Mail mail, required super.child})
    : super(notifier: mail);

  static Mail of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MailScope>()!.notifier!;

  /// 바뀌어도 다시 그리지 않아도 되는 곳에서 쓴다.
  static Mail read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MailScope>()!.notifier!;
}

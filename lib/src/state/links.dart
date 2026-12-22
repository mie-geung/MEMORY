import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sodium/sodium.dart' show Sodium;

import '../crypto/envelope.dart';
import '../crypto/identity.dart';
import '../crypto/intro.dart';
import '../crypto/package.dart';
import '../data/file_store.dart';
import '../data/mail_repository.dart';
import '../models/bad_words.dart';
import '../models/card_link.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import 'friends.dart';
import 'library.dart';

/// 링크로 연 사진. 친구가 되기 전에는 모음에 넣지 않는다.
class LinkedCard {
  const LinkedCard({
    required this.link,
    required this.card,
    required this.name,
    this.invite,
  });

  final CardLink link;

  /// 보낸 사람은 [PhotoCard.from]. 그 사람이 이 카드에 서명한 것을 확인했다.
  final PhotoCard card;
  final String name;

  /// 첫 한 사람만 쓸 수 있는 초대.
  final InviteLink? invite;
}

/// 앱 밖으로 보내는 링크를 만들고, 받은 링크를 연다.
class Links {
  Links(
    this._library,
    this._friends,
    this._repository,
    this._now,
    this._isSensitive,
  );

  final Library _library;
  final Friends _friends;
  final MailRepository _repository;
  final DateTime Function() _now;
  final Future<bool> Function(List<String> paths) _isSensitive;

  /// 서버가 링크를 두는 날. 답에 적힌 때를 쓰고, 화면의 말에만 쓴다.
  static const days = 7;

  /// 열쇠가 없거나 맞지 않는다. 링크가 잘렸거나 누군가 내용을 바꿨다.
  static const broken = 'broken_link';

  /// 더 새 버전의 앱이 만든 사진.
  static const newer = 'newer';

  static const _version = 1;
  static const _maxHead = 256 << 10;

  Sodium get _sodium => _friends.office.me.sodium;

  /// 만들었지만 공유 창을 그냥 닫은 링크. 같은 카드를 다시 보낼 때 쓴다.
  final _unused = <String, CardLink>{};

  /// 소개를 잠그는 비밀 값. 링크의 열쇠에서 만든다.
  Uint8List _introSecret(Uint8List key) {
    final secret = _sodium.secureCopy(key);
    try {
      return _sodium.crypto.genericHash(
        message: utf8.encode('memory-link-intro-v1'),
        outLen: Intro.secretBytes,
        key: secret,
      );
    } finally {
      secret.dispose();
    }
  }

  /// 소개의 쓰임. 다른 사진이나 다른 초대에 옮겨 붙이면 열리지 않는다.
  static String _use(Uint8List package, InviteLink? invite) => [
    'memory-link-v1',
    encodeId(sha256.convert(package).bytes),
    if (invite != null) ...[invite.id, encodeId(invite.secret)],
  ].join(' ');

  /// [card]를 여는 링크를 만들어 올린다. 너무 크면 [TooBig], 심한 욕설이 있으면
  /// [BadWords].
  Future<CardLink> create(PhotoCard card) async {
    final open = {for (final l in _library.linksOf(card.id, _now())) l.id};
    if (_unused.remove(card.id) case final link? when open.contains(link.id)) {
      return link;
    }
    checkWords(card);
    final package = await CardPackage.pack(card, _library.files.readIfExists);
    final key = _sodium.randombytes.buf(32);
    final invite = await _invite();
    try {
      return await _create(card, package, key, invite);
    } on Object {
      // 아무에게도 나가지 않은 초대다. 다음에 다시 쓰지 않으면 실패할 때마다 하나씩
      // 없어져서, 그날은 QR도 만들지 못하게 된다.
      if (invite != null) await _friends.setShared(invite, shared: false);
      rethrow;
    }
  }

  Future<CardLink> _create(
    PhotoCard card,
    Uint8List package,
    Uint8List key,
    Invite? invite,
  ) async {
    final office = _friends.office;
    final head = utf8.encode(
      jsonEncode({
        'v': _version,
        'from': office.me.uid,
        'intro': base64.encode(
          _friends.introduce(_introSecret(key), _use(package, invite?.link)),
        ),
        if (invite case Invite(:final link))
          'invite': {'id': link.id, 'secret': encodeId(link.secret)},
      }),
    );
    final (:sealed, key: _) = await CardPackage.seal(
      _sodium,
      Uint8List.fromList([
        ...(ByteData(4)..setUint32(0, head.length)).buffer.asUint8List(),
        ...head,
        ...package,
      ]),
      key: key,
    );
    final blob = await office.reserve(sealed);
    await office.upload(blob, sealed);
    final answer = await office.send('POST', '/v1/links', {'blob': blob});
    if (answer case {'id': final String id, 'expires_at': final int at}) {
      await _repository.addLink((
        id: id,
        cardId: card.id,
        invite: invite?.link.id,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      ));
      await _library.refreshDeliveries();
      return CardLink(id, key);
    }
    throw const PostError(PostError.offline);
  }

  /// 공유 창을 그냥 닫았다고 한다. 보내고도 그렇게 알리는 앱이 있을 수 있어 지우지
  /// 않고, 다시 보낼 때 같은 링크를 쓴다.
  void keep(PhotoCard card, CardLink link) => _unused[card.id] = link;

  /// 링크마다 새 초대를 넣는다. 오늘 만들 수 있는 초대를 다 썼으면 사진만 보낸다.
  Future<Invite?> _invite() async {
    try {
      final invite = await _friends.invite();
      // QR이나 다른 링크로 또 나가지 않게 한다.
      await _friends.setShared(invite, shared: true);
      return invite;
    } on PostError catch (e) {
      if (e.code == 'too_many') return null;
      rethrow;
    }
  }

  /// 링크를 끝낸다. 아직 친구가 되지 않은 사람은 이제 친구도 될 수 없다.
  Future<void> end(CardLinkRow link) async {
    await _friends.office.send('DELETE', '/v1/links/${link.id}');
    if (link.invite case final invite?) await _friends.dropInvite(invite);
    _unused.remove(link.cardId);
    // 이미 친구가 된 사람의 반응은 받을 수 있게 번호는 남긴다.
    await _repository.expireLink(link.id);
    await _library.refreshDeliveries();
  }

  /// 지운 카드의 링크를 끝낸다. 아직 되돌릴 수 있는 카드의 것은 둔다.
  /// 다 끝냈으면 true.
  Future<bool> endOrphans() async {
    for (final link in await _repository.orphanLinks()) {
      if (_library.canUndo(link.cardId)) continue;
      try {
        if (link.expiresAt.isAfter(_now())) await end(link);
        await _repository.deleteLink(link.id);
      } on PostError catch (e) {
        debugPrint('link not ended: ${e.code}');
        return false;
      }
    }
    return true;
  }

  /// 이미 모음에 있거나 친구가 보낸 것이면 모음에 넣고 그 카드의 id를,
  /// 모르는 사람이 보낸 것이면 [LinkedCard]를 준다.
  Future<({String? cardId, LinkedCard? guest})> open(CardLink link) async {
    final key = link.key;
    if (key == null) throw const PostError(broken);
    if (await _repository.linkedCard(link.id) case final mine?) {
      return (cardId: mine, guest: null);
    }
    final LinkedCard guest;
    try {
      guest = await _open(link, key);
    } on NewerEnvelope {
      throw const PostError(newer);
    } on FormatException catch (e) {
      debugPrint('link refused: ${e.message}');
      throw const PostError(broken);
    }
    final from = guest.card.from!;
    switch (_friends.find(from)?.state) {
      case FriendState.blocked:
        throw PostError('you_blocked', uid: from);
      case FriendState.friend:
        return (cardId: await adopt(guest), guest: null);
      case FriendState.ended || null:
        return (cardId: null, guest: guest);
    }
  }

  Future<LinkedCard> _open(CardLink link, Uint8List key) async {
    final sealed = await _friends.office.downloadLink(
      link.id,
      CardPackage.maxSealed,
    );
    final all = await CardPackage.open(_sodium, sealed, key);
    if (all.length < 4) throw const FormatException('Too short');
    final length = ByteData.sublistView(all).getUint32(0);
    if (length > _maxHead || length > all.length - 4) {
      throw const FormatException('Bad head size');
    }
    final head = Uint8List.sublistView(all, 4, 4 + length);
    final package = Uint8List.sublistView(all, 4 + length);
    CardPackage.checkDepth(head);
    final json = jsonDecode(utf8.decode(head));
    if (json case {'v': final int v} when v > _version) {
      throw const NewerEnvelope();
    }
    if (json
        case {
              'v': _version,
              'from': final String from,
              'intro': final String intro,
            } &&
            final Map<String, dynamic> map) {
      decodeId(from, 16);
      final invite = switch (map['invite']) {
        {'id': final String id, 'secret': final String secret} => InviteLink(
          encodeId(decodeId(id, 16)),
          decodeId(secret, Intro.secretBytes),
        ),
        _ => null,
      };
      final owner = Intro.open(
        _sodium,
        base64.decode(intro),
        _introSecret(key),
        _use(package, invite),
        uid: from,
      );
      final id = 'r${_library.newId()}';
      final (:card, :files) = await CardPackage.unpack(
        package,
        id: id,
        at: _now(),
        from: from,
        mid: link.id,
        nameOf: (n) => FileStore.receivedName(id, n),
      );
      // 모음에 넣지 않은 사진 파일은 다음에 앱을 켤 때 지워진다.
      for (final MapEntry(key: name, value: bytes) in files.entries) {
        await _library.files.write(name, bytes);
      }
      return LinkedCard(
        link: link,
        card: card.copyWith(
          sensitive: await _isSensitive([
            for (final name in files.keys) _library.files.file(name).path,
          ]),
        ),
        name: owner.name,
        invite: from == _friends.office.me.uid ? null : invite,
      );
    }
    throw const FormatException('Unknown link');
  }

  /// 친구가 된 다음 모음에 넣는다. 같은 링크를 두 번 열어도 한 장이다.
  /// 이미 열어 보고 친구가 됐으면 [seen]이다.
  Future<String> adopt(LinkedCard guest, {bool seen = false}) async {
    final card = guest.card;
    final known = await _repository.receivedCard(card.from!, guest.link.id);
    if (known != null) return known;
    await _repository.receive(card, guest.link.id);
    _library.add(card.info);
    if (seen) await _library.markSeen(card.info);
    await _friends.refresh();
    return card.id;
  }
}

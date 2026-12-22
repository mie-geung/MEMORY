import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/card_repository.dart';
import '../data/file_store.dart';
import '../data/mail_repository.dart' show CardLinkRow;
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';

/// 휴대폰 안의 모든 카드와 오린 사진.
class Library extends ChangeNotifier {
  Library(this._repository, this.files);

  final CardRepository _repository;
  final FileStore files;

  List<CardInfo> _cards = [];
  List<Cutout> _cutouts = [];
  Map<String, List<Delivery>> _deliveries = {};
  Map<String, List<Reaction>> _reactions = {};
  Map<String, List<CardLinkRow>> _links = {};
  Set<String> _opened = {};

  /// 처음 연 카드를 보낸 친구에게 알릴지. 설정에서 켠 사람만 true다.
  bool tellSeen = false;

  /// 최근에 만든 것부터.
  List<CardInfo> get cards => _cards;
  List<Cutout> get cutouts => _cutouts;
  List<CardInfo> get received => [
    for (final c in _cards)
      if (c.isReceived) c,
  ];
  List<CardInfo> get mine => [
    for (final c in _cards)
      if (!c.isReceived) c,
  ];

  /// 이 카드를 누구에게 보냈는지. 보낸 적이 없으면 비어 있다.
  List<Delivery> deliveriesOf(String cardId) => _deliveries[cardId] ?? const [];

  /// 이 카드에서 주고받은 반응. 던진 차례대로이고, 그리는 중인 것은 맨 뒤다.
  List<Reaction> reactionsOf(String cardId) => _reactions[cardId] ?? const [];

  /// 아직 보지 않은 사진이거나, 보지 않은 반응이 있는지.
  bool hasNews(CardInfo card) =>
      card.isNew || reactionsOf(card.id).any((r) => r.isNew);

  /// 열기 전에 흐리게 보여 줄 카드인지. 새 친구의 첫 사진과 민감할 수 있는 사진이다.
  bool isVeiled(CardInfo card) =>
      card.isNew && (card.sensitive || !_opened.contains(card.from));

  /// 새 친구가 보낸 첫 사진인지.
  bool isFirst(CardInfo card) => card.isNew && !_opened.contains(card.from);

  /// 아직 열리는 링크.
  List<CardLinkRow> linksOf(String cardId, DateTime now) => [
    for (final link in _links[cardId] ?? const <CardLinkRow>[])
      if (link.expiresAt.isAfter(now)) link,
  ];

  Future<void> load() async {
    _cards = await _repository.cards();
    _cutouts = await _repository.cutouts();
    await refreshDeliveries();
    final outgoing = await _repository.outgoingFiles();
    try {
      await files.removeUnused(
        _cards,
        outgoing: outgoing,
        usesCutout: _repository.usesCutout,
      );
    } on FileSystemException catch (e) {
      // 정리는 다음에 켤 때 다시 한다.
      debugPrint('cleanup failed: ${e.osError}');
    }
  }

  /// 카드의 그림 기록까지 읽는다. 읽을 수 없으면 null.
  Future<PhotoCard?> open(String id) => _repository.card(id);

  int _lastId = 0;

  /// 만든 시각으로 짓는다. 한꺼번에 여러 장이 와도 겹치지 않는다.
  String newId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return '${_lastId = now > _lastId ? now : _lastId + 1}';
  }

  /// 고른 사진을 앱 안으로 복사해 새 카드를 만든다. 아직 저장하지는 않는다.
  Future<PhotoCard> newCard(String photoPath) async {
    final id = newId();
    final now = DateTime.now();
    return PhotoCard(
      id: id,
      photo: await files.importPhoto(photoPath, id),
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> save(PhotoCard card) async {
    await _repository.save(card);
    _put(card.info);
  }

  /// 이미 저장된 카드를 목록에 넣는다.
  void add(CardInfo card) => _put(card);

  /// 보낸 것과 주고받은 반응, 링크를 다시 읽는다.
  Future<void> refreshDeliveries() async {
    _deliveries = await _repository.deliveries();
    _reactions = await _repository.reactions();
    _links = await _repository.links();
    _opened = await _repository.opened();
    notifyListeners();
  }

  /// 반응을 그림까지 읽는다.
  Future<List<DrawnReaction>> drawnReactions(String cardId) =>
      _repository.drawnReactions(cardId);

  /// 그리는 중인 반응을 적는다. 도중에 꺼져도 남는다.
  Future<void> saveReaction(Reaction reaction, PhotoCard drawing) async {
    await _repository.saveReaction(reaction, drawing);
    await refreshDeliveries();
  }

  Future<void> deleteReaction(String id) async {
    await _repository.deleteReaction(id);
    await refreshDeliveries();
  }

  Future<void> markReactionSeen(Reaction reaction) async {
    if (!reaction.isNew) return;
    await _repository.setReactionSeen(reaction.id, DateTime.now());
    await refreshDeliveries();
  }

  Future<void> markSeen(CardInfo card) async {
    if (!card.isNew) return;
    final now = DateTime.now();
    await _repository.setSeen(card.id, now, tell: tellSeen);
    _opened = {..._opened, ?card.from};
    if (_cards.any((c) => c.id == card.id)) _put(card.seen(now));
  }

  void _put(CardInfo card) {
    final i = _cards.indexWhere((c) => c.id == card.id);
    _cards = [..._cards];
    if (i >= 0) {
      _cards[i] = card;
    } else {
      _cards.add(card);
      // 서버의 시각은 초까지라, 함께 온 것은 나중에 받은 것이 앞이다.
      _cards.sort((a, b) {
        final at = b.createdAt.compareTo(a.createdAt);
        return at != 0 ? at : b.id.compareTo(a.id);
      });
    }
    notifyListeners();
  }

  /// 홈에 쓸 앞면 미리보기를 만든다. 없어도 홈이 직접 그리므로 실패해도 괜찮다.
  Future<void> writePreview(PhotoCard card, CardAssets assets) async {
    if (assets[card.photo] == null) return;
    final image = snapshotSide(card, CardSide.front, assets, 2);
    try {
      await files.writePreview(card, image);
      notifyListeners();
    } on Exception catch (e) {
      debugPrint('preview failed: $e');
    } finally {
      image.dispose();
    }
  }

  final _undoable = <String>{};

  /// 지웠지만 아직 되돌릴 수 있는 카드인지.
  bool canUndo(String cardId) => _undoable.contains(cardId);

  /// 되돌리기가 화면에서 사라졌다.
  void finishDelete(CardInfo card) => _undoable.remove(card.id);

  /// 되돌리는 함수를 준다. 사진 파일은 다음에 앱을 켤 때 지우므로 그때까지 돌아온다.
  /// 더는 되돌리지 않으면 [finishDelete]를 부른다.
  Future<Future<void> Function()> delete(CardInfo card) async {
    _undoable.add(card.id);
    final deleted = await _repository.delete(card.id);
    _cards = [
      for (final c in _cards)
        if (c.id != card.id) c,
    ];
    await refreshDeliveries();
    return () async {
      if (deleted['cards']!.isEmpty) return;
      await _repository.restore(deleted);
      _put(card);
      await refreshDeliveries();
    };
  }

  /// 모아 둔 것에서 뺀다. 이미 붙인 카드는 그대로다.
  Future<void> deleteCutout(Cutout cutout) async {
    await _repository.deleteCutout(cutout.file);
    _cutouts = [
      for (final c in _cutouts)
        if (c.file != cutout.file) c,
    ];
    notifyListeners();
  }

  Future<Cutout> addCutout(Uint8List png, Size size) async {
    final cutout = Cutout(
      file: await files.writeCutout(png, newId()),
      size: size,
      addedAt: DateTime.now(),
    );
    await _repository.addCutout(cutout);
    _cutouts = [cutout, ..._cutouts];
    notifyListeners();
    return cutout;
  }
}

class LibraryScope extends InheritedNotifier<Library> {
  const LibraryScope({
    super.key,
    required Library library,
    required super.child,
  }) : super(notifier: library);

  static Library of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryScope>()!.notifier!;

  /// 바뀌어도 다시 그리지 않아도 되는 곳에서 쓴다.
  static Library read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LibraryScope>()!.notifier!;
}

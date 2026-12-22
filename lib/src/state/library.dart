import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/card_repository.dart';
import '../data/file_store.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/side_painter.dart';

/// 휴대폰 안의 모든 카드와 오린 사진.
class Library extends ChangeNotifier {
  Library(this._repository, this.files);

  final CardRepository _repository;
  final FileStore files;

  List<CardInfo> _cards = [];
  List<Cutout> _cutouts = [];

  /// 최근에 만든 것부터.
  List<CardInfo> get cards => _cards;
  List<Cutout> get cutouts => _cutouts;

  Future<void> load() async {
    if (_repository.isNew) await _recover();
    _cards = await _repository.cards();
    _cutouts = await _repository.cutouts();
    notifyListeners();
    try {
      await files.removeUnused(_cards);
    } on FileSystemException catch (e) {
      // 정리는 다음에 켤 때 다시 한다.
      debugPrint('cleanup failed: ${e.osError}');
    }
  }

  /// 기록 파일이 깨져 운영체제가 지웠을 때, 남은 사진으로 카드를 다시 만든다.
  /// 꾸민 내용은 없지만 사진은 정리되지 않고 남는다.
  Future<void> _recover() async {
    try {
      for (final id in await files.photoIds()) {
        // id는 만든 시각이다(_newId).
        final made = DateTime.fromMicrosecondsSinceEpoch(int.parse(id));
        await _repository.save(
          PhotoCard(
            id: id,
            photo: 'photo_$id.jpg',
            createdAt: made,
            updatedAt: made,
          ),
        );
      }
    } on FileSystemException catch (e) {
      debugPrint('recover failed: ${e.osError}');
    }
  }

  /// 카드의 그림 기록까지 읽는다. 읽을 수 없으면 null.
  Future<PhotoCard?> open(String id) => _repository.card(id);

  static String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  /// 고른 사진을 앱 안으로 복사해 새 카드를 만든다. 아직 저장하지는 않는다.
  Future<PhotoCard> newCard(String photoPath) async {
    final id = _newId();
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

  void _put(CardInfo card) {
    final i = _cards.indexWhere((c) => c.id == card.id);
    _cards = [..._cards];
    if (i >= 0) {
      _cards[i] = card;
    } else {
      _cards.add(card);
      _cards.sort((a, b) => b.createdAt.compareTo(a.createdAt));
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

  /// 되돌리는 함수를 준다. 사진 파일은 다음에 앱을 켤 때 지우므로 그때까지 돌아온다.
  Future<Future<void> Function()> delete(CardInfo card) async {
    final deleted = await _repository.delete(card.id);
    _cards = [
      for (final c in _cards)
        if (c.id != card.id) c,
    ];
    notifyListeners();
    return () async {
      if (deleted == null) return;
      await _repository.restore(deleted);
      _put(card);
    };
  }

  Future<Cutout> addCutout(Uint8List png, Size size) async {
    final cutout = Cutout(
      file: await files.writeCutout(png, _newId()),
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

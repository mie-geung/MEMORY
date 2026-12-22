import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../models/photo_card.dart';
import '../theme/memory_colors.dart';

enum Tool { pen, text, paste }

/// 꾸미기 화면의 상태. 면마다 실행 취소 기록을 따로 가진다.
class EditorController extends ChangeNotifier {
  EditorController(PhotoCard card, {this.side = CardSide.front})
    : _card = card,
      _nextId =
          [
            0,
            for (final i in [...card.front, ...card.back]) i.id,
          ].reduce((a, b) => a > b ? a : b) +
          1;

  PhotoCard _card;
  int _nextId;

  PhotoCard get card => _card;
  CardSide side;
  Tool tool = Tool.pen;
  double penWidth = 4;

  final _colors = {
    CardSide.front: MemoryColors.card,
    CardSide.back: MemoryColors.ink,
  };
  final _undo = {for (final s in CardSide.values) s: <List<CardItem>>[]};
  final _redo = {for (final s in CardSide.values) s: <List<CardItem>>[]};
  List<CardItem>? _beforeTransform;

  int? _selectedId;

  List<CardItem> get items => _card.items(side);
  Color get color => _colors[side]!;
  bool get canUndo => _undo[side]!.isNotEmpty;
  bool get canRedo => _redo[side]!.isNotEmpty;

  /// 손으로 옮기거나 돌리는 중.
  bool get isTransforming => _beforeTransform != null;

  /// 한 손가락으로 옮기는 중. 이때만 휴지통에 버릴 수 있다.
  bool get isMoving => isTransforming && _moving;
  bool _moving = false;

  PlacedItem? get selected => _find(_selectedId);

  PlacedItem? _find(int? id) {
    for (final i in items) {
      if (i is PlacedItem && i.id == id) return i;
    }
    return null;
  }

  int newId() => _nextId++;

  PhotoCard _with(List<CardItem> next) {
    final list = List<CardItem>.unmodifiable(next);
    return side == CardSide.front
        ? _card.copyWith(front: list, updatedAt: DateTime.now())
        : _card.copyWith(back: list, updatedAt: DateTime.now());
  }

  void _set(List<CardItem> next) {
    _card = _with(next);
    notifyListeners();
  }

  void _commit(List<CardItem> next) {
    _undo[side]!.add(items);
    _redo[side]!.clear();
    _set(next);
  }

  void selectTool(Tool value) {
    tool = value;
    if (value == Tool.pen) _selectedId = null;
    notifyListeners();
  }

  void select(int? id) {
    if (_selectedId == id) return;
    _selectedId = id;
    notifyListeners();
  }

  /// 글자를 골라 둔 상태면 그 글자의 색도 바꾼다.
  void setColor(Color value) {
    _colors[side] = value;
    final s = selected;
    if (s is TextItem && s.color != value) {
      replace(s.edit(color: value));
    } else {
      notifyListeners();
    }
  }

  void setPenWidth(double value) {
    penWidth = value;
    notifyListeners();
  }

  void add(CardItem item) {
    if (item is PlacedItem) _selectedId = item.id;
    _commit([...items, item]);
  }

  /// [item]을 넣거나 바꾼 카드. 실행 취소 기록과 화면은 그대로 둔다.
  PhotoCard preview(CardItem item) {
    final found = items.any((i) => i.id == item.id);
    return _with([
      for (final i in items) i.id == item.id ? item : i,
      if (!found) item,
    ]);
  }

  void replace(CardItem item) =>
      _commit([for (final i in items) i.id == item.id ? item : i]);

  void remove(int id) {
    _beforeTransform = null;
    if (_selectedId == id) _selectedId = null;
    _commit([
      for (final i in items)
        if (i.id != id) i,
    ]);
  }

  /// 옮기기 시작. 끝날 때까지의 움직임을 실행 취소 한 번으로 묶는다.
  void beginTransform(int id, {bool moving = false}) {
    _moving = moving;
    _beforeTransform = items;
    _selectedId = id;
    notifyListeners();
  }

  void transform(PlacedItem item) =>
      _set([for (final i in items) i.id == item.id ? item : i]);

  void endTransform() {
    final before = _beforeTransform;
    if (before == null) return;
    _beforeTransform = null;
    if (!identical(before, items)) {
      _undo[side]!.add(before);
      _redo[side]!.clear();
    }
    notifyListeners();
  }

  /// 옮기던 것을 버린다. 옮기기 전 자리에서 지운 것으로 기록한다.
  void removeTransformed(int id) {
    final before = _beforeTransform;
    if (before != null) _set(before);
    remove(id);
  }

  void undo() => _step(_undo[side]!, _redo[side]!);
  void redo() => _step(_redo[side]!, _undo[side]!);

  void _step(List<List<CardItem>> from, List<List<CardItem>> to) {
    if (from.isEmpty) return;
    to.add(items);
    _set(from.removeLast());
  }

  /// '완료'. 더는 쓰는 중인 카드가 아니다.
  void finish() {
    _card = _card.copyWith(isDraft: false, updatedAt: DateTime.now());
    notifyListeners();
  }

  void flip() {
    endTransform();
    _selectedId = null;
    side = side == CardSide.front ? CardSide.back : CardSide.front;
    notifyListeners();
  }
}

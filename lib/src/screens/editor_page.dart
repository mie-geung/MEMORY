import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../render/card_assets.dart';
import '../render/paper_flip.dart';
import '../render/side_painter.dart';
import '../state/editor_controller.dart';
import '../state/library.dart';
import '../theme/memory_colors.dart';
import '../widgets/color_panel.dart';
import '../widgets/common.dart';
import '../widgets/editor_canvas.dart';
import '../widgets/photo_source.dart';
import '../widgets/text_entry.dart';
import 'cutout_page.dart';
import 'viewer_page.dart' show PhotoShade;

/// 꾸미기. 앞면과 뒷면 모두 아무 데나 쓴다. 바뀔 때마다 저절로 저장한다.
/// 쓰던 카드를 '완료'로 닫으면 true를 돌려준다.
class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.card,
    this.side = CardSide.front,
    this.onSave,
  });

  final PhotoCard card;
  final CardSide side;

  /// 반응처럼 카드가 아닌 것을 그릴 때 적는 곳. 없으면 카드로 저장한다.
  final Future<void> Function(PhotoCard drawing)? onSave;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _c = EditorController(widget.card, side: widget.side)
    ..addListener(_changed);
  late final Library _library = LibraryScope.read(context);
  final _assets = CardAssets();
  int _version = 0;
  final _busy = ValueNotifier(false);

  late final _flip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  (ui.Image, ui.Image)? _snapshots;

  late PhotoCard _saved = widget.card;
  Future<bool>? _saving;
  bool _closing = false;

  /// 쓰고 있는 글자까지 넣은 카드. 쓰는 도중 꺼져도 글자가 남게 이것을 저장한다.
  PhotoCard? _typed;
  Timer? _typedTimer;

  bool _trayOpen = false;
  bool _writing = false;
  final _hinted = <Tool>{};
  String? _hint;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAssets();
      _showHint(Tool.pen);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 앱을 내리면 기다리지 않고 바로 저장한다.
    if (state != AppLifecycleState.resumed) _save();
  }

  Future<void> _loadAssets() async {
    final loaded = await _assets.load(_c.card, _library.files, editing: true);
    if (mounted && loaded) setState(() => _version++);
  }

  void _changed() {
    setState(() {});
    if (!_c.isTransforming) _save();
  }

  /// 바뀔 때마다 바로 저장한다. 저장하는 동안 또 바뀌면 끝난 뒤 한 번 더 저장한다.
  /// 아무것도 하지 않은 새 카드는 저장하지 않는다. 실패하면 false.
  Future<bool> _save() =>
      _saving ??= _saveAll().whenComplete(() => _saving = null);

  Future<bool> _saveAll() async {
    while (!identical(_typed ?? _c.card, _saved)) {
      final card = _typed ?? _c.card;
      try {
        await (widget.onSave ?? _library.save)(card);
        _saved = card;
      } on Exception {
        if (mounted) {
          showMessage(context, AppLocalizations.of(context).saveFailed);
        }
        return false;
      }
    }
    return true;
  }

  Future<void> _close({required bool finish}) async {
    // 저장하는 동안 또 눌러도 한 번만 닫는다.
    if (_closing) return;
    _closing = true;
    // 처음으로 다 꾸몄다. 보낼 차례다.
    final finished = finish && _c.card.isDraft;
    if (finished) _c.finish();
    final saved = await _save();
    if (!mounted) return;
    if (!saved) {
      final leave = await _askLeave();
      if (!mounted) return;
      _closing = false;
      if (leave) closePage(context);
      return;
    }
    if (!identical(_c.card, widget.card) && widget.onSave == null) {
      unawaited(_library.writePreview(_c.card, _assets));
    }
    closePage(context, finished);
  }

  /// 저장 공간이 없어 저장이 안 될 때도 화면에 갇히지 않게 묻는다.
  Future<bool> _askLeave() async {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final l = AppLocalizations.of(context);
    final leave = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(l.leaveTitle),
        content: Text(l.leaveBody),
        actions: [
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.leave),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.keepEditing),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  void _showHint(Tool tool) {
    if (!_hinted.add(tool)) return;
    final l = AppLocalizations.of(context);
    setState(
      () => _hint = switch (tool) {
        Tool.pen => l.hintPen,
        Tool.text => l.hintText,
        Tool.paste => l.hintTransform,
      },
    );
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  void _selectTool(Tool tool) {
    _c.selectTool(tool);
    setState(() => _trayOpen = tool == Tool.paste && !_trayOpen);
    if (tool == Tool.paste) {
      if (_library.cutouts.isEmpty) {
        _trayOpen = false;
        _cutNew();
      }
    } else {
      _showHint(tool);
    }
  }

  void _pickColor() =>
      showColorPanel(context, color: _c.color, onChanged: _c.setColor);

  Future<void> _cutNew() async {
    final path = await pickPhoto(context);
    if (path == null || !mounted) return;
    final cutout = await Navigator.push(
      context,
      fadeRoute<Cutout>(CutoutPage(photoPath: path)),
    );
    if (cutout != null && mounted) _paste(cutout);
  }

  void _paste(Cutout cutout) {
    setState(() => _trayOpen = false);
    _c.add(
      StickerItem(
        _c.newId(),
        file: cutout.file,
        size: cutout.size,
        center: const Offset(196.5, 400),
      ),
    );
    _loadAssets();
    _showHint(Tool.paste);
  }

  /// 쓰는 동안에는 도구를 숨겨 '완료'가 하나만 보이게 한다.
  /// [place]는 쓰던 글자를 카드에 놓을 모습으로 바꾼다.
  Future<String?> _enter(
    Color color,
    TextItem Function(String text) place, [
    String initial = '',
  ]) async {
    setState(() => _writing = true);
    final text = await enterText(
      context,
      color: color,
      onPhoto: _c.side == CardSide.front,
      initial: initial,
      onChanged: (text) {
        _typed = text.isEmpty ? null : _c.preview(place(text));
        _typedTimer ??= Timer(const Duration(milliseconds: 300), () {
          _typedTimer = null;
          _save();
        });
      },
    );
    _typedTimer?.cancel();
    _typedTimer = null;
    _typed = null;
    if (mounted) setState(() => _writing = false);
    return text;
  }

  /// 화면 끝을 눌러도 글자가 잘리지 않게 안쪽으로 옮긴다.
  TextItem _textAt(int id, String text, Offset at) {
    final item = TextItem(id, text: text, color: _c.color, center: at);
    final half = sizeOf(item) / 2;
    double keep(double v, double h, double max) =>
        h + 28 > max / 2 ? max / 2 : v.clamp(h + 28, max - h - 28);
    return item.place(
      center: Offset(
        keep(at.dx, half.width, canvasSize.width),
        keep(at.dy, half.height, canvasSize.height),
      ),
    );
  }

  Future<void> _write(Offset at) async {
    final id = _c.newId();
    final text = await _enter(_c.color, (text) => _textAt(id, text, at));
    if (text == null || !mounted) return;
    if (text.isEmpty) {
      // 쓰다가 모두 지웠다. 쓰는 동안 저장한 것도 되돌린다.
      await _save();
      return;
    }
    _c.add(_textAt(id, text, at));
    _hinted.remove(Tool.paste);
    _showHint(Tool.paste);
  }

  Future<void> _editText(TextItem item) async {
    final text = await _enter(
      item.color,
      (text) => item.edit(text: text),
      item.text,
    );
    if (text == null || !mounted) return;
    if (text == item.text) {
      await _save();
    } else if (text.isEmpty) {
      _c.remove(item.id);
    } else {
      _c.replace(item.edit(text: text));
    }
  }

  Future<void> _turnOver() async {
    if (_flip.isAnimating) return;
    final ratio =
        MediaQuery.devicePixelRatioOf(context) *
        MediaQuery.sizeOf(context).width /
        canvasSize.width;
    final other = _c.side == CardSide.front ? CardSide.back : CardSide.front;
    setState(() {
      _trayOpen = false;
      _snapshots = (
        snapshotSide(_c.card, _c.side, _assets, ratio),
        snapshotSide(_c.card, other, _assets, ratio),
      );
    });
    HapticFeedback.selectionClick();
    await _flip.animateTo(1, curve: Curves.easeInOutCubic);
    if (!mounted) return;
    _c.flip();
    setState(_dropSnapshots);
    _flip.value = 0;
  }

  void _dropSnapshots() {
    _snapshots?.$1.dispose();
    _snapshots?.$2.dispose();
    _snapshots = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hintTimer?.cancel();
    _typedTimer?.cancel();
    _flip.dispose();
    _dropSnapshots();
    _c
      ..removeListener(_changed)
      ..dispose();
    _busy.dispose();
    _assets.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshots = _snapshots;
    final onPhoto = _c.side == CardSide.front;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close(finish: false);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: onPhoto && snapshots == null && cardFills(context)
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: onPhoto
              ? MemoryColors.background
              : MemoryColors.paper,
          body: snapshots != null
              ? CardFit(
                  builder: (_, _) => AnimatedBuilder(
                    animation: _flip,
                    builder: (_, _) => CustomPaint(
                      size: Size.infinite,
                      painter: PaperFlipPainter(
                        front: snapshots.$1,
                        back: snapshots.$2,
                        turn: _flip.value,
                      ),
                    ),
                  ),
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    CardFit(
                      builder: (_, scale) => EditorCanvas(
                        controller: _c,
                        assets: _assets,
                        assetsVersion: _version,
                        scale: scale,
                        busy: _busy,
                        onWriteAt: _write,
                        onEditText: _editText,
                        onAnyColor: _pickColor,
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _busy,
                      builder: (_, busy, child) => IgnorePointer(
                        ignoring: busy || _writing,
                        child: AnimatedOpacity(
                          opacity: busy || _writing ? 0 : 1,
                          duration: const Duration(milliseconds: 160),
                          child: child,
                        ),
                      ),
                      child: CardOverlay(child: _controls(onPhoto)),
                    ),
                    if (_c.isMoving) const _Trash(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _controls(bool onPhoto) {
    final l = AppLocalizations.of(context);
    final color = onPhoto ? MemoryColors.card : MemoryColors.ink;
    final faint = onPhoto ? MemoryColors.card : MemoryColors.secondary;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (onPhoto) const PhotoShade(bottom: false),
        SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  _Corner(
                    alignment: Alignment.centerLeft,
                    children: [
                      BarButton(
                        label: l.close,
                        color: faint,
                        onTap: () => _close(finish: false),
                      ),
                      _Step(
                        icon: Icons.undo_rounded,
                        label: l.undo,
                        color: faint,
                        onTap: _c.canUndo ? _c.undo : null,
                      ),
                    ],
                  ),
                  _FlipThumb(
                    card: _c.card,
                    side: onPhoto ? CardSide.back : CardSide.front,
                    assets: _assets,
                    version: _version,
                    label: l.flip,
                    onTap: _turnOver,
                  ),
                  _Corner(
                    alignment: Alignment.centerRight,
                    children: [
                      _Step(
                        icon: Icons.redo_rounded,
                        label: l.redo,
                        color: faint,
                        onTap: _c.canRedo ? _c.redo : null,
                      ),
                      BarButton(
                        label: l.done,
                        strong: true,
                        color: color,
                        onTap: () => _close(finish: true),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _hint == null ? 0 : 1,
                  duration: const Duration(milliseconds: 200),
                  child: _HintPill(_hint ?? ''),
                ),
              ),
              const Spacer(),
              if (_trayOpen)
                _Tray(
                  library: _library,
                  addLabel: l.pickPhoto,
                  onAdd: () {
                    setState(() => _trayOpen = false);
                    _cutNew();
                  },
                  onPick: _paste,
                ),
              _ToolPill(
                onPhoto: onPhoto,
                tool: _c.tool,
                color: _c.color,
                onTool: _selectTool,
                onColor: _pickColor,
              ),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ],
    );
  }
}

/// 위쪽 줄의 한쪽 끝. 화면이 좁거나 글씨가 커서 넘치면 그만큼 줄인다.
class _Corner extends StatelessWidget {
  const _Corner({required this.alignment, required this.children});

  final Alignment alignment;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Expanded(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class _Step extends StatelessWidget {
  const _Step({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: onTap == null ? 0 : 1,
    duration: const Duration(milliseconds: 150),
    child: Semantics(
      button: true,
      label: label,
      enabled: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 44,
          child: Icon(icon, size: 20, color: color),
        ),
      ),
    ),
  );
}

/// 반대쪽 면의 작은 모습. 누르면 뒤집힌다.
class _FlipThumb extends StatelessWidget {
  const _FlipThumb({
    required this.card,
    required this.side,
    required this.assets,
    required this.version,
    required this.label,
    required this.onTap,
  });

  final PhotoCard card;
  final CardSide side;
  final CardAssets assets;
  final int version;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Container(
            width: 36,
            height: 44,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: MemoryColors.paper,
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x24000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: CustomPaint(
                size: canvasSize,
                painter: SidePainter(
                  card,
                  side,
                  assets,
                  assetsVersion: version,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _HintPill extends StatelessWidget {
  const _HintPill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: const ShapeDecoration(
      shape: StadiumBorder(),
      color: MemoryColors.ink,
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 13, color: MemoryColors.card),
    ),
  );
}

class _ToolPill extends StatelessWidget {
  const _ToolPill({
    required this.onPhoto,
    required this.tool,
    required this.color,
    required this.onTool,
    required this.onColor,
  });

  final bool onPhoto;
  final Tool tool;
  final Color color;
  final ValueChanged<Tool> onTool;
  final VoidCallback onColor;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ink = onPhoto ? MemoryColors.card : MemoryColors.ink;
    Widget button(
      String label,
      Widget child,
      VoidCallback onTap, {
      bool? selected,
    }) => Semantics(
      button: true,
      label: label,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 46,
          height: 52,
          child: Center(
            child: AnimatedOpacity(
              opacity: selected == false ? 0.4 : 1,
              duration: const Duration(milliseconds: 150),
              child: child,
            ),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: onPhoto ? MemoryColors.glass : MemoryColors.card,
        shadows: onPhoto
            ? null
            : const [
                BoxShadow(
                  color: Color(0x1A000000),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            l.pen,
            Icon(Icons.edit_outlined, size: 22, color: ink),
            () => onTool(Tool.pen),
            selected: tool == Tool.pen,
          ),
          button(
            l.text,
            Text(
              'Aa',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            () => onTool(Tool.text),
            selected: tool == Tool.text,
          ),
          button(
            l.paste,
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: ink, width: 2),
              ),
            ),
            () => onTool(Tool.paste),
            selected: tool == Tool.paste,
          ),
          button(
            '${l.color}, ${colorName(l, color)}',
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(
                  color: onPhoto ? MemoryColors.card : MemoryColors.line,
                  width: onPhoto ? 2.5 : 1,
                ),
              ),
            ),
            onColor,
          ),
        ],
      ),
    );
  }
}

/// 전에 오려 둔 사진들. 맨 앞은 새로 오리기.
class _Tray extends StatelessWidget {
  const _Tray({
    required this.library,
    required this.addLabel,
    required this.onAdd,
    required this.onPick,
  });

  final Library library;
  final String addLabel;
  final VoidCallback onAdd;
  final ValueChanged<Cutout> onPick;

  @override
  Widget build(BuildContext context) => Container(
    height: 84,
    margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: MemoryColors.card,
      borderRadius: BorderRadius.circular(26),
    ),
    child: ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(10),
      itemCount: library.cutouts.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Semantics(
            button: true,
            label: addLabel,
            child: GestureDetector(
              onTap: onAdd,
              child: Container(
                width: 64,
                decoration: BoxDecoration(
                  color: MemoryColors.background,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Icon(Icons.add),
              ),
            ),
          );
        }
        final cutout = library.cutouts[i - 1];
        return Semantics(
          button: true,
          label: AppLocalizations.of(context).cutout(i),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onPick(cutout),
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: SizedBox(
                width: 64,
                child: Image.file(
                  library.files.file(cutout.file),
                  cacheWidth: 200,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// 옮기는 동안 도구 알약 자리에 나타난다.
class _Trash extends StatelessWidget {
  const _Trash();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CardFit(
      builder: (_, scale) => Stack(
        children: [
          Positioned.fromRect(
            rect: Rect.fromCenter(
              center: trashZone.center * scale,
              width: 56,
              height: 56,
            ),
            child: const DecoratedBox(
              decoration: BoxDecoration(
                color: MemoryColors.ink,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.delete_outline,
                color: MemoryColors.card,
                size: 24,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

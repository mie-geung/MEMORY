import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/memory_colors.dart';
import 'common.dart';

/// 글자를 쓰는 동안만 화면을 덮는다. 바깥을 누르거나 '완료'를 누르면 끝난다.
Future<String?> enterText(
  BuildContext context, {
  required Color color,
  required bool onPhoto,
  String initial = '',
}) => showGeneralDialog<String>(
  context: context,
  barrierColor: onPhoto ? const Color(0x99000000) : const Color(0xE6F7F5F0),
  transitionDuration: const Duration(milliseconds: 180),
  pageBuilder: (_, _, _) =>
      _TextEntry(initial: initial, color: color, onPhoto: onPhoto),
);

class _TextEntry extends StatefulWidget {
  const _TextEntry({
    required this.initial,
    required this.color,
    required this.onPhoto,
  });

  final String initial;
  final Color color;
  final bool onPhoto;

  @override
  State<_TextEntry> createState() => _TextEntryState();
}

class _TextEntryState extends State<_TextEntry> {
  late final _text = TextEditingController(text: widget.initial);

  void _finish() => Navigator.pop(context, _text.text.trim());

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<String>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _finish();
    },
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: BarButton(
                  label: AppLocalizations.of(context).done,
                  strong: true,
                  color: widget.onPhoto ? MemoryColors.card : MemoryColors.ink,
                  onTap: _finish,
                ),
              ),
              Expanded(
                child: Center(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    maxLines: null,
                    maxLength: 500,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.multiline,
                    cursorColor: widget.color,
                    style: TextStyle(
                      fontSize: 32,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: widget.color,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      counterText: '',
                      contentPadding: EdgeInsets.symmetric(horizontal: 26),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

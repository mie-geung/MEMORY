import 'package:flutter/material.dart';

import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import 'common.dart';

/// 닫기와 큰 제목이 있는 화면. 내용이 길면 넘겨 본다.
class SheetPage extends StatelessWidget {
  const SheetPage({
    super.key,
    required this.title,
    required this.close,
    required this.children,
    this.canClose = true,
  });

  final String title;
  final String close;
  final List<Widget> children;

  /// 하던 일이 끝날 때까지 나갈 수 없으면 false.
  final bool canClose;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: canClose,
    child: Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BarButton(
              label: close,
              color: canClose ? MemoryColors.ink : MemoryColors.faint,
              onTap: canClose ? () => Navigator.pop(context) : null,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                    child: Semantics(
                      header: true,
                      child: Text(title, style: MemoryText.title),
                    ),
                  ),
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 흰 카드 안에 줄을 나눠 놓는다.
class WhiteList extends StatelessWidget {
  const WhiteList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(
      color: MemoryColors.card,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0)
            const Divider(height: 1, thickness: 1, color: MemoryColors.line),
          child,
        ],
      ],
    ),
  );
}

/// [WhiteList]의 한 줄. 오른쪽에 지금 값이나 [end]가 온다.
class WhiteRow extends StatelessWidget {
  const WhiteRow({
    super.key,
    required this.label,
    this.value,
    this.end,
    this.onTap,
    this.red = false,
    this.selected,
  });

  final String label;
  final String? value;
  final Widget? end;
  final VoidCallback? onTap;
  final bool red;

  /// 여럿 가운데 하나를 고르는 줄이면 골랐는지.
  final bool? selected;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: onTap != null,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: MemoryText.body.copyWith(
                      color: red ? MemoryColors.alertText : null,
                    ),
                  ),
                ),
                if (value case final value?)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      value,
                      style: MemoryText.body.copyWith(
                        color: MemoryColors.secondary,
                      ),
                    ),
                  ),
                if (end case final end?)
                  Padding(padding: const EdgeInsets.only(left: 12), child: end),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 목록 아래에 붙는 작은 설명.
class SmallNote extends StatelessWidget {
  const SmallNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 20),
    child: Text(text, style: MemoryText.caption.copyWith(height: 1.5)),
  );
}

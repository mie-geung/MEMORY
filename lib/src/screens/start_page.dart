import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../l10n/app_localizations.dart';
import '../models/bad_words.dart';
import '../models/friend.dart';
import '../models/memory_link.dart';
import '../state/friends.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/face.dart';
import '../widgets/notice.dart';
import '../widgets/paste_link.dart';
import '../widgets/photo_source.dart';
import 'backup_page.dart';

/// 처음 시작. 이름 한 칸, 그다음 얼굴 사진(건너뛸 수 있다).
class StartPage extends StatefulWidget {
  const StartPage({super.key, required this.hasLink, required this.onLink});

  /// 링크로 앱을 열었다. 이름을 정하면 이어서 보여 준다.
  final bool hasLink;
  final ValueChanged<MemoryLink> onLink;

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  final _name = TextEditingController();
  bool _named = false;
  bool _busy = false;
  Uint8List? _photo;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _next() {
    if (cleanName(_name.text).isEmpty) return;
    if (hasBadWords(_name.text)) {
      return showMessage(context, AppLocalizations.of(context).badName);
    }
    FocusScope.of(context).unfocus();
    setState(() => _named = true);
  }

  Future<void> _pick() async {
    final path = await pickPhoto(context);
    if (path == null) return;
    try {
      final photo = await makeFace(await File(path).readAsBytes());
      if (mounted) setState(() => _photo = photo);
    } on Exception {
      if (mounted) {
        showMessage(context, AppLocalizations.of(context).photoFailed);
      }
    } finally {
      await discardPicked(path);
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FriendsScope.read(context)
          .start(Me(name: cleanName(_name.text), photo: _photo));
    } on Exception catch (e) {
      debugPrint('start failed: ${e.runtimeType}');
      if (!mounted) return;
      showMessage(context, AppLocalizations.of(context).startSaveFailed);
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: !_named,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _named = false);
      },
      child: Scaffold(body: SafeArea(child: _named ? _face(l) : _nameStep(l))),
    );
  }

  Widget _nameStep(AppLocalizations l) => Notice(
    title: l.nameTitle,
    body: l.nameBody,
    children: [
      SizedBox(
        width: 220,
        child: TextField(
          controller: _name,
          autofocus: true,
          textAlign: TextAlign.center,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.givenName],
          maxLength: maxNameLength,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w500),
          cursorColor: MemoryColors.ink,
          decoration: InputDecoration(
            hintText: l.nameHint,
            hintStyle: const TextStyle(color: MemoryColors.line),
            counterText: '',
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: MemoryColors.ink, width: 1.5),
            ),
          ),
          onSubmitted: (_) => _next(),
        ),
      ),
      const SizedBox(height: 40),
      ValueListenableBuilder(
        valueListenable: _name,
        builder: (_, value, _) => PillButton(
          label: l.next,
          onTap: cleanName(value.text).isEmpty ? null : _next,
        ),
      ),
      const SizedBox(height: 16),
      if (widget.hasLink)
        Text(
          l.linkKept,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: MemoryColors.secondary),
        )
      else
        PasteLinkButton(onLink: widget.onLink),
      BarButton(
        label: l.restore,
        color: MemoryColors.secondary,
        onTap: () => openRestore(context),
      ),
    ],
  );

  Widget _face(AppLocalizations l) => Notice(
    title: l.faceTitle,
    body: l.faceBody,
    children: [
      Face(name: cleanName(_name.text), photo: _photo, size: 140),
      const SizedBox(height: 40),
      if (_photo == null) ...[
        PillButton(label: l.pickPhoto, onTap: _busy ? null : _pick),
        const SizedBox(height: 8),
        BarButton(label: l.skip, onTap: _start, color: MemoryColors.secondary),
      ] else ...[
        PillButton(label: l.start, onTap: _busy ? null : _start),
        const SizedBox(height: 8),
        BarButton(
          label: l.otherPhoto,
          onTap: _busy ? null : _pick,
          color: MemoryColors.secondary,
        ),
      ],
      const TermsLine(),
    ],
  );
}

/// 시작하면 동의하는 글. 주소를 정하지 않은 개발용 빌드에는 나오지 않는다.
class TermsLine extends StatelessWidget {
  const TermsLine({
    super.key,
    this.terms = Config.terms,
    this.privacy = Config.privacy,
  });

  final String terms;
  final String privacy;

  @override
  Widget build(BuildContext context) {
    if (terms.isEmpty || privacy.isEmpty) return const SizedBox();
    final l = AppLocalizations.of(context);
    const style = TextStyle(fontSize: 13, color: MemoryColors.secondary);
    Widget link(String label, String address) => Semantics(
      link: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => launchUrl(Uri.parse(address)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Text(
            label,
            style: style.copyWith(decoration: TextDecoration.underline),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        children: [
          Text(l.agreeByStarting, textAlign: TextAlign.center, style: style),
          Wrap(
            alignment: WrapAlignment.center,
            children: [link(l.terms, terms), link(l.privacy, privacy)],
          ),
        ],
      ),
    );
  }
}

/// 기록은 있는데 열쇠가 없을 때. 사진은 그대로 두고 이름표만 새로 만든다.
class KeyLostPage extends StatelessWidget {
  const KeyLostPage({super.key});

  Future<void> _start(BuildContext context) async {
    final friends = FriendsScope.read(context);
    try {
      await friends.start(friends.me!);
    } on Exception catch (e) {
      debugPrint('start failed: ${e.runtimeType}');
      if (context.mounted) {
        showMessage(context, AppLocalizations.of(context).startSaveFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: Notice(
          title: l.keyLostTitle,
          body: l.keyLostBody,
          children: [
            PillButton(label: l.keyLostStart, onTap: () => _start(context)),
            const SizedBox(height: 8),
            BarButton(
              label: l.restore,
              color: MemoryColors.secondary,
              onTap: () => openRestore(context),
            ),
          ],
        ),
      ),
    );
  }
}

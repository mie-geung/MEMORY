import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../data/vault.dart';
import '../l10n/app_localizations.dart';
import '../state/keeper.dart';
import '../theme/memory_colors.dart';
import '../widgets/common.dart';
import '../widgets/white_list.dart';

/// 사진과 친구, 이름표를 비밀번호로 잠근 파일 하나로 만든다.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _password = TextEditingController(), _again = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    if (_password.text != _again.text) {
      return showMessage(context, l.passwordDiffers);
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final keeper = KeeperScope.read(context);
    final box = context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    File? file;
    try {
      file = await keeper.backup(_password.text, DateTime.now());
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/octet-stream')],
          sharePositionOrigin: origin,
        ),
      );
      if (result.status != ShareResultStatus.dismissed && mounted) {
        showMessage(context, l.backupDone);
        closePage(context);
      }
    } on Exception catch (e) {
      debugPrint('backup failed: ${e.runtimeType}');
      if (mounted) showMessage(context, l.backupFailed);
    } finally {
      // 안드로이드의 앱은 공유 창이 닫힌 뒤에 읽기도 한다. 그때는 다음에 켤 때 지운다.
      if (Platform.isIOS && file != null && await file.exists()) {
        await file.delete();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SheetPage(
      title: l.backupTitle,
      close: l.close,
      canClose: !_busy,
      children: [
        SmallNote(l.backupBody),
        PasswordField(controller: _password, label: l.newPassword),
        PasswordField(controller: _again, label: l.passwordAgain),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: Listenable.merge([_password, _again]),
          builder: (context, _) => PillButton(
            label: _busy ? l.backupMaking : l.makeBackupFile,
            onTap:
                _busy ||
                    _password.text.characters.length < Vault.shortest ||
                    _again.text.isEmpty
                ? null
                : _make,
          ),
        ),
      ],
    );
  }
}

/// 백업 파일을 고르고 비밀번호를 묻는 화면으로 간다.
Future<void> openRestore(BuildContext context) async {
  final XFile? file;
  try {
    file = await openFile(
      acceptedTypeGroups: const [
        // 휴대폰은 .memory 파일을 모르므로 모든 파일에서 고른다.
        XTypeGroup(uniformTypeIdentifiers: ['public.data'], mimeTypes: ['*/*']),
      ],
    );
  } on Exception catch (e) {
    debugPrint('pick failed: ${e.runtimeType}');
    if (context.mounted) {
      showMessage(context, AppLocalizations.of(context).restoreDamaged);
    }
    return;
  }
  if (file == null || !context.mounted) return;
  await Navigator.push(
    context,
    fadeRoute<void>(RestorePage(file: File(file.path))),
  );
}

/// 백업을 만들 때 정한 비밀번호로 연다. 다 되면 앱이 처음부터 다시 시작한다.
class RestorePage extends StatefulWidget {
  const RestorePage({super.key, required this.file});

  final File file;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    if (_busy || _password.text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _problem = null;
    });
    final l = AppLocalizations.of(context);
    String problem;
    try {
      await KeeperScope.read(context).restore(widget.file, _password.text);
      return;
    } on BackupError catch (e) {
      problem = switch (e.problem) {
        BackupProblem.password => l.restorePassword,
        BackupProblem.damaged => l.restoreDamaged,
        BackupProblem.notBackup => l.restoreNotBackup,
        BackupProblem.newer => l.restoreNewer,
      };
    } on Exception catch (e) {
      debugPrint('restore failed: ${e.runtimeType}');
      problem = l.restoreFailed;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SheetPage(
      title: l.restoreTitle,
      close: l.close,
      canClose: !_busy,
      children: [
        SmallNote(l.restoreBody),
        PasswordField(
          controller: _password,
          label: l.password,
          autofocus: true,
          onDone: _restore,
        ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                problem,
                style: const TextStyle(
                  fontSize: 14,
                  color: MemoryColors.alertText,
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        ValueListenableBuilder(
          valueListenable: _password,
          builder: (context, value, _) => PillButton(
            label: _busy ? l.restoring : l.restoreGo,
            onTap: _busy || value.text.isEmpty ? null : _restore,
          ),
        ),
      ],
    );
  }
}

class PasswordField extends StatelessWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.onDone,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final VoidCallback? onDone;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      obscureText: true,
      autofocus: autofocus,
      autocorrect: false,
      enableSuggestions: false,
      cursorColor: MemoryColors.ink,
      style: const TextStyle(fontSize: 17),
      onSubmitted: onDone == null ? null : (_) => onDone!(),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: MemoryColors.secondary),
        floatingLabelStyle: const TextStyle(color: MemoryColors.secondary),
        filled: true,
        fillColor: MemoryColors.card,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 10,
        ),
        // 작아진 이름이 칸의 테두리에 걸치지 않고 안에 들어간다.
        border: UnderlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide.none,
        ),
      ),
    ),
  );
}

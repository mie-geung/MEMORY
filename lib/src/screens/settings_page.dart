import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../models/bad_words.dart';
import '../models/friend.dart';
import '../models/photo_card.dart';
import '../net/post_office.dart';
import '../state/friends.dart';
import '../state/keeper.dart';
import '../state/library.dart';
import '../state/mail.dart';
import '../state/push.dart';
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import '../version.dart';
import '../widgets/common.dart';
import '../widgets/confirm.dart';
import '../widgets/face.dart';
import '../widgets/notice.dart';
import '../widgets/photo_source.dart';
import '../widgets/white_list.dart';
import 'backup_page.dart';

/// 문의할 이메일과 문서의 주소. 빌드할 때 넣고, 없으면 그 줄을 보여 주지 않는다.
const _contact = String.fromEnvironment('MEMORY_CONTACT');
const _privacy = String.fromEnvironment('MEMORY_PRIVACY_URL');
const _terms = String.fromEnvironment('MEMORY_TERMS_URL');

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.push});

  final Push push;

  void _go(BuildContext context, Widget page) =>
      Navigator.push(context, fadeRoute<void>(page));

  Future<void> _notify() => push.asked
      // 한 번 거절한 뒤에는 휴대폰 설정에서만 켤 수 있다.
      ? launchUrl(Uri.parse('app-settings:'))
      : push.ask();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final friends = FriendsScope.of(context);
    final library = LibraryScope.of(context);
    final me = friends.me;
    // 모두 지우는 동안에는 이름이 없다.
    if (me == null) return const Scaffold();
    return SheetPage(
      title: l.settings,
      close: l.close,
      children: [
        if (friends.ready && !friends.moved)
          WhiteList(
            children: [
              Semantics(
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _go(context, const ProfilePage()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      children: [
                        Face(
                          name: me.name,
                          uid: friends.office.me.uid,
                          photo: me.photo,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                me.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(l.changeMe, style: MemoryText.caption),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        WhiteList(
          children: [
            if (!friends.moved) ...[
              ListenableBuilder(
                listenable: push,
                builder: (context, _) => push.supported
                    ? WhiteRow(
                        label: l.notifications,
                        value: push.on ? l.on : l.off,
                        onTap: _notify,
                      )
                    : const SizedBox(width: double.infinity),
              ),
              WhiteRow(
                label: l.tellSeen,
                onTap: () =>
                    MailScope.read(context).setTellSeen(!friends.tellSeen),
                end: CupertinoSwitch(
                  value: friends.tellSeen,
                  activeTrackColor: MemoryColors.ink,
                  onChanged: MailScope.read(context).setTellSeen,
                ),
              ),
              WhiteRow(
                label: l.blockedPeople,
                value: l.peopleCount(friends.blocked.length),
                onTap: () => _go(context, const BlockedPage()),
              ),
            ],
            WhiteRow(
              label: l.cutouts,
              value: l.photoCount(library.cutouts.length),
              onTap: () => _go(context, const CutoutsPage()),
            ),
          ],
        ),
        if (!friends.moved) ...[
          SmallNote(l.tellSeenBody),
          WhiteList(
            children: [
              WhiteRow(
                label: l.makeBackup,
                onTap: () => _go(context, const BackupPage()),
              ),
            ],
          ),
        ],
        WhiteList(
          children: [
            if (_contact.isNotEmpty)
              WhiteRow(
                label: l.contact,
                onTap: () => launchUrl(Uri(scheme: 'mailto', path: _contact)),
              ),
            if (_privacy.isNotEmpty)
              WhiteRow(
                label: l.privacy,
                onTap: () => launchUrl(Uri.parse(_privacy)),
              ),
            if (_terms.isNotEmpty)
              WhiteRow(
                label: l.terms,
                onTap: () => launchUrl(Uri.parse(_terms)),
              ),
            WhiteRow(
              label: l.openSource,
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'MEMORY',
                applicationVersion: appVersion,
              ),
            ),
            WhiteRow(label: l.version, value: appVersion),
          ],
        ),
        WhiteList(
          children: [
            WhiteRow(
              label: friends.moved ? l.eraseHere : l.eraseAll,
              red: true,
              onTap: () => eraseAll(context),
            ),
          ],
        ),
      ],
    );
  }
}

/// 묻고 나서 모두 지운다. 다 지우면 앱이 처음부터 다시 시작한다.
Future<void> eraseAll(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final keeper = KeeperScope.read(context);
  final moved = FriendsScope.read(context).moved;
  final yes = await confirm(
    context,
    title: l.eraseAsk,
    body: moved ? l.eraseAskMoved : l.eraseAskBody,
    label: l.eraseAll,
  );
  if (!yes || !context.mounted) return;
  final navigator = Navigator.of(context);
  final wait = fadeRoute<void>(WaitPage(label: l.erasing));
  unawaited(navigator.push(wait));
  String? problem;
  try {
    await keeper.erase();
  } on PostError catch (e) {
    problem = errorText(l, e);
  } on Exception catch (e) {
    debugPrint('erase failed: ${e.runtimeType}');
    problem = l.eraseFailed;
  }
  if (problem == null) return;
  if (wait.isActive) navigator.removeRoute(wait);
  if (context.mounted) showMessage(context, problem);
}

/// 도중에 나가면 안 되는 일을 기다린다.
class WaitPage extends StatelessWidget {
  const WaitPage({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator.adaptive(),
            const SizedBox(height: 20),
            Text(label, style: MemoryText.body),
          ],
        ),
      ),
    ),
  );
}

/// 내 이름과 사진을 바꾼다. 친구들의 휴대폰에서도 바뀐다.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late final Me _me = FriendsScope.read(context).me!;
  late final _name = TextEditingController(text: _me.name);
  late Uint8List? _photo = _me.photo;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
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

  Future<void> _save() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final name = cleanName(_name.text);
    if (name == _me.name && identical(_photo, _me.photo)) {
      return closePage(context);
    }
    if (hasBadWords(name)) return showMessage(context, l.badName);
    setState(() => _busy = true);
    final mail = MailScope.read(context);
    try {
      await FriendsScope.read(context).change(name, _photo);
      unawaited(mail.tellSoon());
      if (mounted) closePage(context);
    } on Exception catch (e) {
      debugPrint('change failed: ${e.runtimeType}');
      if (!mounted) return;
      showMessage(context, l.saveFailed);
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final uid = FriendsScope.read(context).office.me.uid;
    return Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder(
          valueListenable: _name,
          builder: (context, value, _) {
            final name = cleanName(value.text);
            final ready = name.isNotEmpty && !_busy;
            return Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    BarButton(
                      label: l.close,
                      color: MemoryColors.ink,
                      onTap: () => Navigator.pop(context),
                    ),
                    BarButton(
                      label: l.done,
                      strong: true,
                      color: ready ? MemoryColors.ink : MemoryColors.faint,
                      onTap: ready ? _save : null,
                    ),
                  ],
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        children: [
                          Face(name: name, uid: uid, photo: _photo, size: 140),
                          const SizedBox(height: 8),
                          BarButton(
                            label: l.changePhoto,
                            color: MemoryColors.ink,
                            onTap: _pick,
                          ),
                          if (_photo != null)
                            BarButton(
                              label: l.removePhoto,
                              color: MemoryColors.secondary,
                              onTap: () => setState(() => _photo = null),
                            ),
                          const SizedBox(height: 24),
                          SizedBox(
                            width: 220,
                            child: TextField(
                              controller: _name,
                              textAlign: TextAlign.center,
                              textCapitalization: TextCapitalization.words,
                              textInputAction: TextInputAction.done,
                              maxLength: maxNameLength,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w500,
                              ),
                              cursorColor: MemoryColors.ink,
                              decoration: InputDecoration(
                                hintText: l.nameHint,
                                hintStyle: const TextStyle(
                                  color: MemoryColors.line,
                                ),
                                counterText: '',
                                focusedBorder: const UnderlineInputBorder(
                                  borderSide: BorderSide(
                                    color: MemoryColors.ink,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            l.changeMeBody,
                            textAlign: TextAlign.center,
                            style: MemoryText.caption,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 차단한 사람. 여기서만 풀 수 있다.
class BlockedPage extends StatefulWidget {
  const BlockedPage({super.key});

  @override
  State<BlockedPage> createState() => _BlockedPageState();
}

class _BlockedPageState extends State<BlockedPage> {
  final _busy = <String>{};

  Future<void> _unblock(Friend friend) async {
    if (!_busy.add(friend.uid)) return;
    setState(() {});
    final l = AppLocalizations.of(context);
    try {
      await FriendsScope.read(context).unblock(friend.uid);
      if (mounted) showMessage(context, l.unblocked(friend.shownName));
    } on PostError catch (e) {
      if (mounted) showMessage(context, errorText(l, e));
    } finally {
      _busy.remove(friend.uid);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final blocked = FriendsScope.of(context).blocked;
    return SheetPage(
      title: l.blockedPeople,
      close: l.close,
      children: [
        if (blocked.isEmpty)
          SmallNote(l.blockedEmpty)
        else
          WhiteList(
            children: [
              for (final friend in blocked)
                Padding(
                  key: ValueKey(friend.uid),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Face(
                        name: friend.shownName,
                        uid: friend.uid,
                        photo: friend.photo,
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          friend.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MemoryText.body,
                        ),
                      ),
                      Semantics(
                        button: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _busy.contains(friend.uid)
                              ? null
                              : () => _unblock(friend),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
                            child: Text(
                              l.unblock,
                              style: MemoryText.body.copyWith(
                                color: MemoryColors.secondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        SmallNote(l.blockedBody),
      ],
    );
  }
}

/// 오려 둔 사진을 지운다.
class CutoutsPage extends StatelessWidget {
  const CutoutsPage({super.key});

  Future<void> _delete(BuildContext context, Cutout cutout) async {
    final l = AppLocalizations.of(context);
    final library = LibraryScope.read(context);
    if (!await confirm(context, title: l.cutoutAsk, label: l.delete)) return;
    await library.deleteCutout(cutout);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final library = LibraryScope.of(context);
    final cutouts = library.cutouts;
    return SheetPage(
      title: l.cutouts,
      close: l.close,
      children: [
        SmallNote(cutouts.isEmpty ? l.cutoutsEmpty : l.cutoutsBody),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: cutouts.length,
          itemBuilder: (context, i) => Semantics(
            key: ValueKey(cutouts[i].file),
            button: true,
            label: l.cutout(i + 1),
            child: GestureDetector(
              onTap: () => _delete(context, cutouts[i]),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: MemoryColors.card,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Image.file(
                  library.files.file(cutouts[i].file),
                  cacheWidth: 360,
                  errorBuilder: (_, _, _) => const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

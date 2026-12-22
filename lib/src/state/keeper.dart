import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../data/vault.dart';
import 'friends.dart';
import 'mail.dart';

/// 휴대폰에 저장한 것 전체를 백업하고, 가져오고, 지운다. 기록이 통째로 바뀌면 앱을
/// 처음부터 다시 켠 것처럼 시작한다.
class Keeper {
  Keeper({
    required this._vault,
    required this._db,
    required this._friends,
    required this._mail,
    required this._temporary,
    required this._restart,
  });

  final Vault _vault;
  final Database _db;
  final Friends _friends;
  final Mail _mail;
  final Future<Directory> Function() _temporary;
  final Future<void> Function() _restart;

  /// 백업 파일을 만든다. 다 쓰면 지워야 한다.
  Future<File> backup(String password, DateTime day) async {
    String two(int n) => '$n'.padLeft(2, '0');
    final name = 'MEMORY-${day.year}-${two(day.month)}-${two(day.day)}.memory';
    final file = File(p.join((await _temporary()).path, name));
    await _vault.backup(_db, password, file);
    return file;
  }

  /// 가져올 수 없으면 [BackupError]. 그때는 지금 기록이 그대로 있다.
  Future<void> restore(File file, String password) async {
    await _vault.restore(file, password);
    await _close();
    await _restart();
  }

  /// 서버에서 먼저 지운다. 닿지 못하면 `PostError`이고 아무것도 지우지 않는다.
  /// 이름표를 다른 휴대폰으로 옮겼으면 이 휴대폰에서만 지운다.
  Future<void> erase() async {
    if (_friends.ready && !_friends.moved) await _friends.office.leave();
    await _close();
    await _vault.erase();
    await _restart();
  }

  Future<void> _close() async {
    await _mail.stop();
    await _db.close();
  }
}

class KeeperScope extends InheritedWidget {
  const KeeperScope({super.key, required this.keeper, required super.child});

  final Keeper keeper;

  static Keeper read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<KeeperScope>()!.keeper;

  @override
  bool updateShouldNotify(KeeperScope old) => false;
}

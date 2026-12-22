import 'dart:convert';
import 'dart:typed_data';

import '../models/friend.dart';
import 'identity.dart';

/// 진짜 친구가 보냈지만 이 버전의 앱은 모르는 봉투. 앱을 업데이트하면 읽을 수 있게
/// 버리지 않고 서버에 그대로 둔다.
class NewerEnvelope implements Exception {
  const NewerEnvelope();
}

/// 받는 사람마다 하나씩 만드는 봉투. 꾸러미를 여는 열쇠가 들어 있다.
///
/// 보낸 사람의 비밀 열쇠와 받는 사람의 공개 열쇠로 함께 잠가서, 열리면 그 친구가
/// 나에게 쓴 것이 맞다.
class Envelope {
  const Envelope({
    required this.mid,
    required this.blob,
    required this.sha,
    required this.key,
    required this.at,
  });

  final String mid;
  final String blob;
  final Uint8List sha;
  final Uint8List key;
  final DateTime at;

  static const _card = 'card';

  Uint8List seal(Identity me, Friend to) => me.lockFor(
    to.boxPublic,
    utf8.encode(
      jsonEncode({
        'v': 1,
        'mid': mid,
        'kind': _card,
        'from': me.uid,
        'to': to.uid,
        'blob': blob,
        'sha': encodeId(sha),
        'key': encodeId(key),
        'at': at.millisecondsSinceEpoch,
      }),
    ),
  );

  /// [from]이 나에게 쓴 [mid]번 봉투가 아니면 [FormatException],
  /// 맞지만 모르는 종류면 [NewerEnvelope].
  static Envelope open(Identity me, Friend from, String mid, Uint8List sealed) {
    final json = jsonDecode(utf8.decode(me.unlockFrom(from.boxPublic, sealed)));
    if (json is! Map<String, dynamic> ||
        json['from'] != from.uid ||
        json['to'] != me.uid ||
        json['mid'] != mid) {
      throw const FormatException('Not for me');
    }
    if (json['v'] != 1 || json['kind'] != _card) throw const NewerEnvelope();
    if (json
        case {
          'blob': final String blob,
          'sha': final String sha,
          'key': final String key,
          'at': final int at,
        }
        when at >= 0 && at < 1 << 50) {
      return Envelope(
        mid: mid,
        blob: blob,
        sha: decodeId(sha, 32),
        key: decodeId(key, 32),
        at: DateTime.fromMillisecondsSinceEpoch(at),
      );
    }
    throw const FormatException('Bad envelope');
  }
}

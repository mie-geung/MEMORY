import 'dart:convert';
import 'dart:typed_data';

import '../models/friend.dart';
import 'identity.dart';

/// 진짜 친구가 보냈지만 이 버전의 앱은 모르는 봉투. 앱을 업데이트하면 읽을 수 있게
/// 버리지 않고 서버에 그대로 둔다.
class NewerEnvelope implements Exception {
  const NewerEnvelope();
}

/// 봉투에 든 것. 카드와 반응, 바뀐 이름과 사진에는 꾸러미가 있다.
enum Kind { card, reaction, seen, profile }

/// 꾸러미가 있는 자리와 해시, 여는 열쇠.
typedef Parcel = ({String blob, Uint8List sha, Uint8List key});

/// 받는 사람마다 하나씩 만드는 봉투. 꾸러미를 여는 열쇠가 들어 있다.
///
/// 보낸 사람의 비밀 열쇠와 받는 사람의 공개 열쇠로 함께 잠가서, 열리면 그 친구가
/// 나에게 쓴 것이 맞다.
class Envelope {
  /// [reaction]은 어느 카드의 반응인지([ref])와 던진 때. 카드면 null.
  const Envelope({
    required this.mid,
    required Parcel this.parcel,
    required this.at,
    this.reaction,
  }) : kind = reaction == null ? Kind.card : Kind.reaction,
       cards = const [],
       version = 0;

  /// 내가 열어 본 카드들. 하나의 봉투에 [mostCards]개까지 적는다.
  const Envelope.seen({
    required this.mid,
    required this.cards,
    required this.at,
  }) : kind = Kind.seen,
       parcel = null,
       reaction = null,
       version = 0;

  /// 바뀐 내 이름과 사진. [version]은 바꾼 때다.
  const Envelope.profile({
    required this.mid,
    required Parcel this.parcel,
    required this.version,
    required this.at,
  }) : kind = Kind.profile,
       cards = const [],
       reaction = null;

  /// 서버가 봉투 하나를 4KB까지 받는다.
  static const mostCards = 100;

  final Kind kind;
  final String mid;
  final Parcel? parcel;
  final DateTime at;
  final ({String ref, DateTime at})? reaction;
  final List<String> cards;
  final int version;

  Uint8List seal(Identity me, Friend to) => me.lockFor(
    to.boxPublic,
    utf8.encode(
      jsonEncode({
        'v': 1,
        'mid': mid,
        'kind': kind.name,
        'from': me.uid,
        'to': to.uid,
        if (parcel case (:final blob, :final sha, :final key)) ...{
          'blob': blob,
          'sha': encodeId(sha),
          'key': encodeId(key),
        },
        'at': at.millisecondsSinceEpoch,
        if (reaction case (:final ref, :final at)) ...{
          'card': ref,
          'thrown': at.millisecondsSinceEpoch,
        },
        if (kind == Kind.seen) 'cards': cards,
        if (kind == Kind.profile) 'version': version,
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
    final kind = Kind.values.asNameMap()[json['kind']];
    if (json['v'] != 1 || kind == null) throw const NewerEnvelope();
    final at = DateTime.fromMillisecondsSinceEpoch(_ms(json['at']));
    if (kind == Kind.seen) {
      final cards = json['cards'];
      if (cards is! List || cards.length > mostCards) {
        throw const FormatException('Bad cards');
      }
      return Envelope.seen(
        mid: mid,
        cards: [for (final c in cards) encodeId(decodeId('$c', 16))],
        at: at,
      );
    }
    final parcel = switch (json) {
      {
        'blob': final String blob,
        'sha': final String sha,
        'key': final String key,
      } =>
        (blob: blob, sha: decodeId(sha, 32), key: decodeId(key, 32)),
      _ => throw const FormatException('Bad envelope'),
    };
    if (kind == Kind.profile) {
      return Envelope.profile(
        mid: mid,
        parcel: parcel,
        version: _ms(json['version']),
        at: at,
      );
    }
    return Envelope(
      mid: mid,
      parcel: parcel,
      at: at,
      reaction: switch (json) {
        _ when kind == Kind.card => null,
        {'card': final String ref} => (
          ref: ref,
          at: DateTime.fromMillisecondsSinceEpoch(_ms(json['thrown'])),
        ),
        _ => throw const FormatException('Bad reaction'),
      },
    );
  }

  static int _ms(Object? value) => value is int && value >= 0 && value < 1 << 50
      ? value
      : throw const FormatException('Bad envelope');
}

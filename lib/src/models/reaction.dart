import 'photo_card.dart';

/// 카드 위에 덧그린 한 겹. 원래 카드는 바꾸지 않고 따로 둔다.
///
/// 한 카드를 여러 친구에게 보냈어도 반응은 [peer]와 나만 본다.
class Reaction {
  const Reaction({
    required this.id,
    required this.cardId,
    required this.peer,
    required this.mine,
    required this.ref,
    required this.at,
    this.seenAt,
    this.state,
    this.sensitive = false,
  });

  /// 한 친구와 한 카드에서 주고받을 수 있는 수. 두 휴대폰이 똑같이 셀 수 있게
  /// 다른 친구의 반응은 넣지 않는다.
  static const most = 50;

  /// 보낼 때의 mid와 같다.
  final String id;
  final String cardId;

  /// 주고받는 친구.
  final String peer;
  final bool mine;

  /// 두 휴대폰이 함께 아는 카드의 번호. 카드를 보낸 mid이거나 링크의 번호다.
  final String ref;

  /// 던진 때. 아직 그리는 중이면 null.
  final DateTime? at;
  final DateTime? seenAt;

  /// 내가 던진 것이 어떻게 됐는지.
  final DeliveryState? state;

  /// 휴대폰이 민감할 수 있다고 본 것.
  final bool sensitive;

  bool get isDraft => at == null;
  bool get isNew => !mine && seenAt == null;

  static Reaction fromRow(Map<String, Object?> r) => Reaction(
    id: r['id']! as String,
    cardId: r['card_id']! as String,
    peer: r['peer']! as String,
    mine: r['mine'] == 1,
    ref: r['ref']! as String,
    at: _time(r['at']),
    seenAt: _time(r['seen_at']),
    state: switch (r['state']) {
      final String name => DeliveryState.values.byName(name),
      _ => null,
    },
    sensitive: r['sensitive'] == 1,
  );

  static DateTime? _time(Object? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);

  /// [drawing]의 앞면과 뒷면이 반응에 그린 것이다.
  Map<String, Object?> toRow(PhotoCard drawing) => {
    'id': id,
    'card_id': cardId,
    'peer': peer,
    'mine': mine ? 1 : 0,
    'ref': ref,
    'at': at?.millisecondsSinceEpoch,
    'seen_at': seenAt?.millisecondsSinceEpoch,
    'state': state?.name,
    'sensitive': sensitive ? 1 : 0,
    'front': PhotoCard.encodeSide(drawing.front, drawing.frontMeta),
    'back': PhotoCard.encodeSide(drawing.back, drawing.backMeta),
  };
}

/// 반응과 그 그림.
typedef DrawnReaction = ({Reaction info, PhotoCard drawing});

/// [reactions]의 [i]번째를, 그 전에 같은 친구와 주고받은 것 위에 겹친 카드.
PhotoCard stackAt(PhotoCard card, List<DrawnReaction> reactions, int i) =>
    stack(
      card,
      reactions.take(i),
      peer: reactions[i].info.peer,
      id: reactions[i].info.id,
      top: reactions[i].drawing,
    );

/// [card] 위에 [peer]와 주고받은 반응을 차례로 겹치고, 그 위에 [top]을 그릴 카드.
/// [top]이 없으면 새로 덧그릴 빈 겹이다.
PhotoCard stack(
  PhotoCard card,
  Iterable<DrawnReaction> reactions, {
  required String peer,
  required String id,
  PhotoCard? top,
}) {
  final below = [
    card,
    for (final r in reactions)
      if (r.info.peer == peer) r.drawing,
  ];
  return PhotoCard(
    id: id,
    photo: card.photo,
    // 뒷면에 적히는 날짜는 원래 카드의 것이다.
    createdAt: card.createdAt,
    updatedAt: card.updatedAt,
    from: card.from,
    front: top?.front ?? const [],
    back: top?.back ?? const [],
    frontMeta: top?.frontMeta ?? const {},
    backMeta: top?.backMeta ?? const {},
    under: {
      for (final side in CardSide.values)
        side: [for (final c in below) ...c.items(side)],
    },
  );
}

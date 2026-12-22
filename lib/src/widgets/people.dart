import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../state/friends.dart';

/// 친구를 끊은 뒤에도 받은 사진에는 이름이 남는다.
String nameOf(BuildContext context, String uid) =>
    FriendsScope.of(context).find(uid)?.shownName ??
    AppLocalizations.of(context).someone;

/// "민지, 준호". 같은 이름은 한 번만 쓴다.
String namesOf(BuildContext context, Iterable<String> uids) =>
    {for (final uid in uids) nameOf(context, uid)}.join(', ');

/// 방금, 오늘이면 시각, 아니면 날짜.
String whenOf(BuildContext context, DateTime at) {
  final now = DateTime.now();
  final locale = Localizations.localeOf(context).toString();
  if (now.difference(at) < const Duration(minutes: 5)) {
    return AppLocalizations.of(context).justNow;
  }
  return DateUtils.isSameDay(now, at)
      ? DateFormat.jm(locale).format(at)
      : DateFormat.MMMd(locale).format(at);
}

/// 카드 하나를 두고 보낸 일이 어떻게 됐는지.
typedef Sent = ({List<String> all, List<String> waiting, List<String> failed});

Sent sentOf(List<Delivery> deliveries) {
  List<String> where(DeliveryState state) => [
    for (final d in deliveries)
      if (d.state == state) d.uid,
  ];
  return (
    all: [for (final d in deliveries) d.uid],
    waiting: where(DeliveryState.waiting),
    failed: where(DeliveryState.failed),
  );
}

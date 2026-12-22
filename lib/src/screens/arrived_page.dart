import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/people.dart';
import 'viewer_page.dart';

/// 사진이 도착한 순간. 여러 장이 함께 와도 한 번만 알린다.
class ArrivedPage extends StatelessWidget {
  const ArrivedPage({super.key, required this.cards});

  /// 하나 이상.
  final List<CardInfo> cards;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final newest = cards.reduce(
      (a, b) => a.createdAt.isAfter(b.createdAt) ? a : b,
    );
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.only(bottom: 24),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.6,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              children: [
                const SizedBox(height: 48),
                Text(
                  l.arrivedFrom(
                    namesOf(context, [for (final c in cards) c.from!]),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    color: MemoryColors.secondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  l.arrived(cards.length),
                  textAlign: TextAlign.center,
                  style: MemoryText.title,
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 36),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 380),
                        child: AspectRatio(
                          aspectRatio: 280 / 370,
                          child: Transform.rotate(
                            angle: .07,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x1F000000),
                                    blurRadius: 32,
                                    offset: Offset(0, 14),
                                  ),
                                ],
                              ),
                              child: CardThumb(card: newest, radius: 28),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                PillButton(
                  label: l.openPhoto,
                  onTap: () => Navigator.pushReplacement(
                    context,
                    fadeRoute<void>(ViewerPage(cardId: newest.id)),
                  ),
                ),
                const SizedBox(height: 8),
                BarButton(
                  label: l.notNow,
                  color: MemoryColors.secondary,
                  onTap: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

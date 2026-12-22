import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/photo_card.dart';
import '../models/reaction.dart';
import '../state/library.dart';
import '../state/mail.dart' show Arrival;
import '../theme/memory_colors.dart';
import '../theme/memory_text.dart';
import '../widgets/card_thumb.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/people.dart';
import 'viewer_page.dart';

/// 사진이 도착한 순간. 여러 장이 함께 와도 한 번만 알린다.
class ArrivedPage extends StatefulWidget {
  const ArrivedPage({super.key, required this.arrivals});

  /// 하나 이상.
  final List<Arrival> arrivals;

  @override
  State<ArrivedPage> createState() => _ArrivedPageState();
}

class _ArrivedPageState extends State<ArrivedPage>
    with SingleTickerProviderStateMixin {
  /// 0.7초에 내려앉고, 그때부터 글씨와 버튼이 나타난다.
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _end),
  )..addListener(_onTick);
  static const _landed = 700, _end = 900;

  late final _texts = CurvedAnimation(
    parent: _motion,
    curve: const Interval(_landed / _end, 1),
  );
  bool _felt = false;

  /// 마지막에 온 것을 보여 준다.
  late final Arrival _newest = widget.arrivals.reduce(
    (a, b) => _when(b).isBefore(_when(a)) ? a : b,
  );
  static DateTime _when(Arrival a) => a.reaction?.at ?? a.card.createdAt;

  /// 열기 전에는 무엇인지 알 수 없게 흐리게 보여 준다.
  late final bool _veiled = switch (_newest.reaction) {
    final reaction? => reaction.sensitive,
    null => LibraryScope.read(context).isVeiled(_newest.card),
  };

  /// 반응이면 원래 사진 위에 겹친 모습.
  PhotoCard? _drawing;

  Future<void> _draw(Reaction reaction) async {
    final library = LibraryScope.read(context);
    final card = await library.open(reaction.cardId);
    final all = await library.drawnReactions(reaction.cardId);
    final i = all.indexWhere((r) => r.info.id == reaction.id);
    if (!mounted || card == null || i < 0) return;
    setState(() => _drawing = stackAt(card, all, i));
  }

  @override
  void initState() {
    super.initState();
    if (_newest.reaction case final reaction?) _draw(reaction);
    // 앞의 화면이 사라지는 동안 날아오기 시작한다.
    _motion.forward();
  }

  @override
  void dispose() {
    _texts.dispose();
    _motion.dispose();
    super.dispose();
  }

  void _onTick() {
    if (_felt || _motion.value * _end < 550) return;
    _felt = true;
    HapticFeedback.lightImpact();
  }

  /// Figma F-2의 '받기'. 화면 위 밖에서 호를 그리며 내려와 3% 지나쳤다가 놓인다.
  Widget _fly(BuildContext context, Widget? card) {
    final ms = _motion.value * _end;
    if (reduceMotion(context)) {
      return Opacity(
        opacity: (ms / _landed).clamp(0, 1),
        child: Transform.rotate(angle: .07, child: card),
      );
    }
    final screen = MediaQuery.sizeOf(context);
    final x = glide([
      (0, .31),
      (200, .224),
      (400, .148),
      (550, .015),
      (700, 0),
    ], ms);
    final y = glide([(0, -.7), (200, -.174), (400, -.012), (700, 0)], ms);
    final scale = glide([
      (0, .45),
      (200, .71),
      (400, .97),
      (550, 1.03),
      (700, 1),
    ], ms);
    final angle = glide([
      (0, .49),
      (200, .31),
      (400, .14),
      (550, .035),
      (700, .07),
    ], ms);
    return Transform.translate(
      offset: Offset(x * screen.width, y * screen.height),
      child: Transform.rotate(
        angle: angle,
        child: Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              boxShadow: paperShadow((ms / 400).clamp(0, 1)),
            ),
            child: card,
          ),
        ),
      ),
    );
  }

  /// 읽어 주기는 글씨가 나타나기를 기다리지 않는다.
  Widget _later(Widget child) => FadeTransition(
    opacity: _texts,
    alwaysIncludeSemantics: true,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final reacted = _newest.reaction != null;
    // 사진과 반응이 함께 왔으면 보여 주는 쪽만 센다. 나머지는 홈의 점이 알린다.
    final same = [
      for (final a in widget.arrivals)
        if ((a.reaction != null) == reacted) a,
    ];
    final newest = _newest.card;
    final library = LibraryScope.of(context);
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
                _later(
                  Text(
                    l.arrivedFrom(
                      namesOf(context, [
                        for (final a in same) a.reaction?.peer ?? a.card.from!,
                      ]),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: MemoryColors.secondary,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _later(
                  Text(
                    reacted
                        ? l.arrivedReaction(same.length)
                        : same.length == 1 && library.isFirst(newest)
                        ? l.arrivedFirst
                        : l.arrived(same.length),
                    textAlign: TextAlign.center,
                    style: MemoryText.title,
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 36),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 380),
                        child: AspectRatio(
                          aspectRatio: 280 / 370,
                          child: AnimatedBuilder(
                            animation: _motion,
                            builder: _fly,
                            child: RepaintBoundary(
                              child: CardThumb(
                                card: newest,
                                radius: 28,
                                drawing: _drawing,
                                blurred: _veiled,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _later(
                  PillButton(
                    label: l.openPhoto,
                    onTap: () => Navigator.pushReplacement(
                      context,
                      fadeRoute<void>(ViewerPage(cardId: newest.id)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _later(
                  BarButton(
                    label: l.notNow,
                    color: MemoryColors.secondary,
                    onTap: () => Navigator.pop(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

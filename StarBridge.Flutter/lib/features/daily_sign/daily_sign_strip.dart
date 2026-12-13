import 'package:flutter/material.dart';

import 'daily_sign_motion.dart';
import '../../design_system/styles/daily_sign_palette.dart';
import 'daily_sign_slip.dart';
import 'daily_sign_wordbook.dart';

final class DailySignStrip extends StatelessWidget {
  const DailySignStrip({
    required this.language,
    required this.words,
    required this.scale,
    this.result,
    this.motion,
    this.frame,
    this.cards,
    super.key,
  });

  static const initialCards = [
    'iron',
    'copper',
    'iron',
    'silver',
    'iron',
    'quantum',
    'platinum',
  ];
  final int language;
  final DailySignWordbook words;
  final double scale;
  final DailySignPresentation? result;
  final DailySignMotion? motion;
  final DailySignFrame? frame;

  /// Cards for a strip that rolls without a result yet (the waiting spin).
  final List<String>? cards;

  @override
  Widget build(BuildContext context) {
    final active = frame;
    final cards = motion?.cards ?? this.cards ?? initialCards;
    final slot = 81.92 * scale;
    final width = 66.56 * scale;
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: DailySignPalette.line),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              DailySignPalette.rail.withValues(alpha: .55),
              DailySignPalette.rail.withValues(alpha: .7),
            ],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final anchor =
                active?.position ?? (box.maxWidth - width) / (slot * 2);
            final left = (box.maxWidth - width) / 2 - anchor * slot;
            final start = (-left / slot).floor().clamp(0, cards.length);
            final end = ((box.maxWidth - left) / slot).ceil().clamp(
              0,
              cards.length,
            );
            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (var index = start; index < end; index++)
                    Positioned(
                      width: width,
                      top: 12.8 * scale,
                      bottom: 12.8 * scale,
                      left: left + index * slot,
                      child: DailySignSlip(
                        rarityKey: cards[index],
                        rarity:
                            words.lookup(cards[index], language) ??
                            dailySignText(language, '签', '籤', 'Slip'),
                        language: language,
                        engraved:
                            active?.stopped == true &&
                            index == DailySignMotion.target,
                        edge: active?.edge ?? 0,
                        engraving: active?.engraving ?? 0,
                        fortune: result?.sign.blank == false
                            ? result?.fortune
                            : null,
                      ),
                    ),
                  for (final leftSide in [true, false])
                    Align(
                      alignment: leftSide
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: SizedBox(
                        width: 56 * scale,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: leftSide
                                  ? Alignment.centerLeft
                                  : Alignment.centerRight,
                              end: leftSide
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              colors: [
                                DailySignPalette.rail.withValues(alpha: .95),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  for (final top in [true, false])
                    Align(
                      alignment: top
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      child: Container(
                        width: 2,
                        height: 11 * scale,
                        color: DailySignPalette.marker,
                      ),
                    ),
                  if (active?.disconnected == true)
                    const _StagedDisconnection(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

final class _StagedDisconnection extends StatelessWidget {
  const _StagedDisconnection();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black54,
    child: Center(
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ColoredBox(
                color: DailySignPalette.fakeError,
                child: SizedBox.square(
                  dimension: 40,
                  child: Center(
                    child: Text(
                      '×',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 32,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: DailySignPalette.fakeTitle,
                        border: Border.all(color: DailySignPalette.fakeError),
                      ),
                      child: const Text(
                        'DISCONNECTION · 30000',
                        style: TextStyle(
                          color: DailySignPalette.failure,
                          fontSize: 16,
                          fontFamily: 'Saira',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: DailySignPalette.ink,
                        border: Border.all(color: DailySignPalette.dim),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Connection lost',
                            style: TextStyle(
                              color: DailySignPalette.text,
                              fontSize: 12,
                              fontFamily: 'Saira',
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              width: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: DailySignPalette.dialog,
                                border: Border.all(color: DailySignPalette.dim),
                              ),
                              child: const Text(
                                'OK',
                                style: TextStyle(
                                  color: DailySignPalette.text,
                                  fontSize: 12,
                                  fontFamily: 'Saira',
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

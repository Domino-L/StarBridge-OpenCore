import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/daily_sign_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

final class DailySignSlip extends StatelessWidget {
  const DailySignSlip({
    required this.rarityKey,
    required this.rarity,
    required this.language,
    this.fortune,
    this.edge = 0,
    this.engraving = 0,
    this.engraved = false,
    super.key,
  });

  final String? rarityKey, fortune;
  final String rarity;
  final int language;
  final double edge, engraving;
  final bool engraved;

  @override
  Widget build(BuildContext context) {
    final color = DailySignPalette.rarity(rarityKey);
    final rare = rarityKey == 'gold' || rarityKey == 'quantum';
    final edgeColor = rare
        ? Color.lerp(color, Colors.white, .42)!
        : DailySignPalette.marker;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final label = Text(
          rarity,
          maxLines: 1,
          style: TextStyle(
            color: Color.lerp(color, Colors.white, .17),
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: language == 2 ? .8 : 1.7,
          ),
        );
        // On a light card the slip keeps the dark rail under its translucent
        // face, as it has on the strip; otherwise the fortune washes out.
        final theme = Theme.of(context);
        final onLight = theme.brightness == Brightness.light &&
            theme.extension<StarBridgeTokens>() != null;
        final slip = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: engraved ? .07 : .10),
                DailySignPalette.ink.withValues(alpha: engraved ? .93 : .6),
              ],
            ),
            border: Border.all(
              color: rare
                  ? color.withValues(alpha: .55)
                  : DailySignPalette.line,
            ),
            boxShadow: rare
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: .30),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: Container(height: engraved ? 3 : 2, color: color),
              ),
              if (engraved) ...[
                for (final alignment in [
                  Alignment.centerLeft,
                  Alignment.centerRight,
                ])
                  Align(
                    alignment: alignment,
                    child: Container(
                      width: 1.6,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0, .12, .88, 1],
                          colors: [
                            Colors.transparent,
                            edgeColor.withValues(alpha: edge),
                            edgeColor.withValues(alpha: edge),
                            Colors.transparent,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: edgeColor.withValues(alpha: edge * .62),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (fortune case final value? when engraving > 0)
                  Positioned(
                    left: w * .13,
                    right: w * .13,
                    top: h * .13,
                    bottom: h * .24,
                    child: ClipRect(
                      clipper: _EngravingClip(engraving),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topCenter,
                        child: _VerticalLabel(
                          value,
                          language,
                          TextStyle(
                            height: 1,
                            fontSize: math.min(w * .52, h * .26),
                            fontWeight: FontWeight.w900,
                            color: edgeColor.withValues(
                              alpha: math.min(1, engraving * 2),
                            ),
                            shadows: [
                              Shadow(
                                color: edgeColor.withValues(alpha: .55),
                                blurRadius: 7,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: w * .07,
                  right: w * .07,
                  bottom: h * .09,
                  child: FittedBox(fit: BoxFit.scaleDown, child: label),
                ),
              ] else
                Positioned(
                  left: 3,
                  right: 3,
                  top: 7,
                  bottom: 9,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomCenter,
                    child: _VerticalLabel(rarity, language, label.style!),
                  ),
                ),
            ],
          ),
        );
        return onLight
            ? DecoratedBox(
                decoration: const BoxDecoration(color: DailySignPalette.rail),
                child: slip,
              )
            : slip;
      },
    );
  }
}

final class _VerticalLabel extends StatelessWidget {
  const _VerticalLabel(this.value, this.language, this.style);
  final String value;
  final int language;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => language == 2
      ? RotatedBox(quarterTurns: 1, child: Text(value, style: style))
      : Text(
          value.runes.map(String.fromCharCode).join('\n'),
          style: style,
          textAlign: TextAlign.center,
        );
}

final class _EngravingClip extends CustomClipper<Rect> {
  const _EngravingClip(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, size.height * fraction);

  @override
  bool shouldReclip(_EngravingClip oldClipper) =>
      fraction != oldClipper.fraction;
}

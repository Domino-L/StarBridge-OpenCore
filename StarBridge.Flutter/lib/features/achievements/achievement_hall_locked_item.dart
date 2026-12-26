import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import 'achievement_hall_density.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_art.dart';
import 'achievement_definition.dart' show AchievementSource;
import 'achievement_entry.dart' show achievementPointsText;
import 'achievement_hall_object.dart';
import 'achievement_hall_points_row.dart';
import 'achievement_points.dart';
import 'achievement_presentation.dart';

class AchievementHallLockedItem extends StatefulWidget {
  const AchievementHallLockedItem({
    required this.item,
    required this.objectWidth,
    required this.primary,
    required this.secondary,
    required this.palette,

    required this.focus,
    required this.onInspect,
    super.key,
  });

  final AchievementPresentation item;
  final double objectWidth;
  final Color primary;
  final Color secondary;
  final AchievementHallPalette palette;

  final FocusNode focus;
  final VoidCallback onInspect;

  @override
  State<AchievementHallLockedItem> createState() =>
      _AchievementHallLockedItemState();
}

class _AchievementHallLockedItemState extends State<AchievementHallLockedItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final palette = widget.palette;
    final quality = achievementQuality(item.definition);
    final points = achievementQualityPoints(quality);

    final fraction = item.fraction;
    final accent = palette.lockedAccent;
    final density = AchievementHallDensity.of(context);
    final name = Text(
      item.name,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: widget.primary,
        fontSize: density.name,
        fontWeight: FontWeight.w600,
      ),
    );
    final count = fraction != null || item.definition.usesCompletedContracts
        ? item.progressText ?? '—'
        : '—';
    final progress = fraction == null
        ? Text(
            // Rows without progress show nothing; a bare dash read as an empty date.
            count == '—' ? '' : count,
            style: TextStyle(color: widget.secondary, fontSize: 13),
          )
        : LayoutBuilder(
            builder: (context, box) {
              final countStyle = TextStyle(
                color: widget.secondary,
                fontSize: 13,
              );
              final bar = LinearProgressIndicator(
                value: fraction,
                minHeight: 4,
                color: accent,
                backgroundColor: accent.withValues(alpha: .2),
                borderRadius: BorderRadius.circular(2),
              );
              final painter = TextPainter(
                text: TextSpan(text: count, style: countStyle),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final fits = painter.width + 8 + 24 <= box.maxWidth;
              painter.dispose();
              // A long count (English "Picked up 17 / 48") goes under the bar
              // instead of squeezing it or running out of the object.
              if (!fits) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    bar,
                    const SizedBox(height: 4),
                    Text(count, textAlign: TextAlign.center, style: countStyle),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: bar),
                  const SizedBox(width: 8),
                  Text(count, style: countStyle),
                ],
              );
            },
          );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      // D572: the shared row target (keyboard-only focus face), not a
      // Material TextButton; the object draws its own hover.
      child: StarBridgeActionRow(
        controlKey: Key('achievement-hall-locked-item-${item.definition.id}'),
        focusNode: widget.focus,
        onActivate: (_, _) => widget.onInspect(),
        hoverFace: false,
        inheritContentStyle: true,
        // The dashed frame, its colour and the bare number, in words.
        semanticLabel: [
          item.name,
          item.strings.text('achievements.locked'),
          achievementPointsText(item),
          if (count != '—') count,
          item.condition,
          ?item.prerequisiteHint,
        ].join('. '),
        child: ExcludeSemantics(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 4,
              vertical: density.tilePadding,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  key: Key(
                    'achievement-hall-locked-frame-${item.definition.id}',
                  ),
                  dimension: widget.objectWidth,
                  child: AchievementHallPoints(points: points, locked: true)
                      .overFrame(
                        AchievementHallObject(
                          locked: true,

                          highlighted: _hovered,
                          quality: quality,
                          lightBackground: palette.light,
                          art: ColorFiltered(
                            // A hidden card's picture has its tier colour on
                            // the frame, so it is darkened but not greyed.
                            colorFilter:
                                item.concealed &&
                                    item.definition.source ==
                                        AchievementSource.bridge
                                ? AchievementHallPalette.concealedArt
                                : AchievementHallPalette.lockedArt,
                            child: AchievementArt.of(
                              item,
                              cornerRadius: 0,
                              size:
                                  (widget.objectWidth -
                                          2 * AchievementHallObject.borderWidth)
                                      .clamp(0.0, double.infinity),
                            ),
                          ),
                        ),
                        palette,
                      ),
                ),
                const SizedBox(height: 6),
                name,
                const SizedBox(height: 4),
                SizedBox(width: widget.objectWidth, child: progress),
                DefaultTextStyle.merge(
                  textAlign: TextAlign.center,
                  child: StarBridgeExpandableText(
                    item.condition,
                    collapsedLines: 2,
                    style: TextStyle(
                      color: widget.secondary,
                      fontSize: density.meta,
                    ),
                  ),
                ),
                if (item.prerequisiteHint case final hint?)
                  Text(
                    hint,
                    textAlign: TextAlign.center,
                    // D826: the same words, in the attention colour so the
                    // required order is not read as one more condition line.
                    style: TextStyle(
                      color: context.tokens.colors.warning,
                      fontSize: 13,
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

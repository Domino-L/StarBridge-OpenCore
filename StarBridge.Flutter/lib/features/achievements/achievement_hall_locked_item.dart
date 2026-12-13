import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import 'achievement_art.dart';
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
    final name = Text(
      item.name,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: widget.primary,
        fontSize: 19,
        fontWeight: FontWeight.w600,
      ),
    );
    final progress = fraction == null
        ? Text('—', style: TextStyle(color: widget.secondary, fontSize: 13))
        : Row(
            children: [
              Expanded(
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  color: accent,
                  backgroundColor: accent.withValues(alpha: .2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${achievementNumber(item.peak!)} / ${achievementNumber(item.definition.target!)}',
                style: TextStyle(color: widget.secondary, fontSize: 13),
              ),
            ],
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
          fraction == null
              ? '—'
              : '${achievementNumber(item.peak!)} / ${achievementNumber(item.definition.target!)}',
          item.condition,
          ?item.prerequisiteHint,
        ].join('. '),
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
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
                          art: item.concealed
                              ? Center(
                                  child: Text(
                                    item.strings.text(
                                      'achievements.hallConcealedMark',
                                    ),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 40,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                )
                              : ColorFiltered(
                                  colorFilter: AchievementHallPalette.lockedArt,
                                  child: AchievementArt.of(
                                    item,
                                    cornerRadius: 0,
                                    size:
                                        (widget.objectWidth -
                                                2 *
                                                    AchievementHallObject
                                                        .borderWidth)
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
                    style: TextStyle(color: widget.secondary, fontSize: 14),
                  ),
                ),
                if (item.prerequisiteHint case final hint?)
                  Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: widget.secondary, fontSize: 13),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

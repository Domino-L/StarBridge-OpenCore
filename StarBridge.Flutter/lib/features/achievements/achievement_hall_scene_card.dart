import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_art.dart';
import 'achievement_hall_object.dart';
import 'achievement_points.dart';
import 'achievement_presentation.dart';

class AchievementHallSceneCard extends StatelessWidget {
  const AchievementHallSceneCard({
    required this.entries,
    required this.selected,
    required this.buttonKey,
    required this.focus,
    required this.onPressed,
    this.title,
    this.journeyComplete = false,
    super.key,
  });

  static const width = 200.0;
  static const _minHeight = 112.0;

  final List<AchievementPresentation> entries;
  final bool selected;
  final bool journeyComplete;
  final Key buttonKey;
  final FocusNode focus;
  final VoidCallback onPressed;

  /// Overrides the group name (the "all" hall has no group of its own).
  final String? title;

  @override
  Widget build(BuildContext context) {
    final first = entries.first;
    final byId = {
      for (final item in entries)
        if (item.earned) item.definition.id: item,
    };
    final earned = recentAchievements([
      for (final item in byId.values) item.definition,
    ], first.collection).map((definition) => byId[definition.id]!).toList();
    final title =
        this.title ?? first.strings.text(first.definition.groupNameKey);
    final count = first.strings
        .text('achievements.hallCollected')
        .replaceAll(
          '{count}',
          '${earned.length} / ${entries.length} · ${earned.length * 100 ~/ entries.length}%',
        );
    final palette = AchievementHallPalette(light: !context.tokens.isDark);
    final accent = context.tokens.colors.accent;
    final textTheme = Theme.of(context).textTheme;
    final countLabel = Text(
      count,
      style: textTheme.labelMedium?.copyWith(color: palette.wallText),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleMedium?.copyWith(color: palette.wallText),
        ),
        countLabel,
        // User 11-28: a progress bar in place of the one-line description.
        Padding(
          padding: const EdgeInsets.only(top: 4, right: 4),
          child: LinearProgressIndicator(
            key: Key('achievement-hall-scene-progress-$title'),
            value: entries.isEmpty ? 0 : earned.length / entries.length,
            minHeight: 4,
            color: journeyComplete
                ? AchievementHallPalette.gold.frame
                : context.tokens.colors.stateAccent,
            backgroundColor: palette.wallText.withValues(alpha: .18),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        if (earned.isNotEmpty) ...[
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: _SceneThumbnails(earned: earned, palette: palette),
          ),
        ],
      ],
    );
    final background = earned.isEmpty ? first : earned.first;
    final art = FittedBox(
      fit: BoxFit.cover,
      child: AchievementArt.of(background, size: width, cornerRadius: 0),
    );
    final frame = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: ColoredBox(
        color: palette.wall,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: ExcludeSemantics(
                child: earned.isEmpty
                    ? ColorFiltered(
                        colorFilter: AchievementHallPalette.lockedArt,
                        child: art,
                      )
                    : art,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: palette.sceneCardScrim),
              ),
            ),
            ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _minHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: details,
                ),
              ),
            ),
            if (selected) ...[
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: accent)),
                ),
              ),
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: 3,
                child: ColoredBox(color: accent),
              ),
            ],
            // D572: the shared row target (keyboard-only focus face) instead
            // of a Material TextButton; it carries the selected state.
            Positioned.fill(
              child: StarBridgeActionRow(
                controlKey: buttonKey,
                focusNode: focus,
                onActivate: (_, _) => onPressed(),
                semanticLabel: '$title, $count',
                semanticSelected: selected,
                baseRadius: 4,
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    );
    return Opacity(opacity: earned.isEmpty ? .4 : 1, child: frame);
  }
}

class _SceneThumbnails extends StatelessWidget {
  const _SceneThumbnails({required this.earned, required this.palette});

  final List<AchievementPresentation> earned;
  final AchievementHallPalette palette;

  @override
  Widget build(BuildContext context) {
    const size = 28.0;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          for (final item in earned.take(5))
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(
                  color: AchievementHallObject.finishFor(
                    achievementQuality(item.definition),
                  ).frame,
                ),
              ),
              child: AchievementArt.of(item, size: size, cornerRadius: 0),
            ),
          if (earned.length > 5)
            ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: size,
                minHeight: size,
              ),
              child: Center(
                child: Text(
                  '+${earned.length - 5}',
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: palette.wallText),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_art.dart';
import 'achievement_catalog.dart';
import 'achievement_collection_port.dart';
import 'achievement_points.dart';
import 'achievement_presentation.dart';

class AchievementEntry extends StatefulWidget {
  const AchievementEntry({
    required this.definition,
    required this.collection,
    required this.focusNode,
    required this.onPressed,
    this.wall = false,
    this.width,
    super.key,
  });
  final AchievementDefinition definition;
  final AchievementCollection collection;
  final FocusNode focusNode;
  final VoidCallback onPressed;
  final bool wall;

  /// D207: the grid's column width. With it the card fills the row height the
  /// grid gives it (cards in one row are equally tall, the progress bar sits on
  /// the bottom edge) and long text is clamped with a visible "details" hint.
  final double? width;
  @override
  State<AchievementEntry> createState() => _AchievementEntryState();
}

class _AchievementEntryState extends State<AchievementEntry> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) {
    final p = AchievementPresentation(
      widget.definition,
      widget.collection,
      AppStrings.of(context),
    );
    final tokens = context.tokens;
    final progress = p.progressText;
    final date = widget.collection.dateFor(widget.definition.id);
    final equal = widget.width != null;
    final title = Row(
      children: [
        Flexible(
          child: Text(
            p.name,
            maxLines: equal ? 1 : null,
            overflow: equal ? TextOverflow.ellipsis : null,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        if (widget.definition.source == AchievementSource.scm) ...[
          const SizedBox(width: 6),
          const AchievementSourceTag(),
        ],
      ],
    );
    final summary = p.earned ? p.memory : p.condition;
    final secondary = TextStyle(
      fontSize: 12,
      color: tokens.colors.textSecondary,
    );
    Widget clamp(String text, TextStyle style, double width, int lines) => equal
        ? AchievementClampedText(text, style: style, width: width, lines: lines)
        : Text(text, style: style);
    Widget? note(double width) => p.note == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: clamp(p.note!, secondary, width, 2),
          );
    final foot = progress == null ? null : AchievementProgress(presentation: p);
    final points = Padding(
      padding: const EdgeInsets.only(top: 6),
      child: AchievementPointsLine(presentation: p),
    );
    // In an equal-height row the free space goes above the progress bar, so
    // the bar sits on the card's bottom edge.
    List<Widget> bottom() => [
      if (foot != null) ...[
        equal ? const Spacer() : const SizedBox(height: 8),
        foot,
      ] else if (equal)
        const Spacer(),
    ];
    Widget wall(double width) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(
              color: _hovered
                  ? tokens.colors.accent
                  : tokens.surfaces.panel.border,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: AchievementArt(
              definition: widget.definition,
              earned: p.earned,
              size: (width - 2).clamp(1, 1000),
            ),
          ),
        ),
        const SizedBox(height: 10),
        title,
        points,
        ?note(width),
        AchievementRarityInfo(presentation: p),
        if (p.memory.isNotEmpty) ...[
          const SizedBox(height: 4),
          clamp(p.memory, secondary, width, 2),
        ],
        const SizedBox(height: 4),
        Text(
          date == null
              ? p.strings.text('achievements.datePending')
              : achievementDate(context, date),
          style: TextStyle(fontSize: 11, color: tokens.colors.textSecondary),
        ),
        ...bottom(),
      ],
    );
    Widget list(double width) {
      final stacked =
          width < 300 || MediaQuery.textScalerOf(context).scale(1) >= 1.5;
      final textWidth = stacked ? width - 28 : width - 28 - 64 - 12;
      final art = AchievementArt(
        definition: widget.definition,
        earned: p.earned,
        size: 64,
      );
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          points,
          ?note(textWidth),
          AchievementRarityInfo(presentation: p),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 4),
            clamp(
              summary,
              TextStyle(fontSize: 13, color: tokens.colors.textSecondary),
              textWidth,
              3,
            ),
          ],
          ...bottom(),
        ],
      );
      return Padding(
        padding: const EdgeInsets.all(14),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: art,
                  ),
                  const SizedBox(height: 12),
                  if (equal) Expanded(child: text) else text,
                ],
              )
            : Row(
                crossAxisAlignment: equal
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.start,
                children: [
                  Align(alignment: AlignmentDirectional.topStart, child: art),
                  const SizedBox(width: 12),
                  Expanded(child: text),
                ],
              ),
      );
    }

    final width = widget.width;
    final body = width != null
        ? (widget.wall ? wall(width) : list(width))
        : LayoutBuilder(
            builder: (context, constraints) => widget.wall
                ? wall(constraints.maxWidth)
                : list(constraints.maxWidth),
          );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      // Feedback 12-03 #12: no outer focus frame. It stayed after a click and
      // the grid edge cut its left side; the row's own suite focus face
      // (keyboard only, inside the card) is the selection cue.
      child: Material(
        color: widget.wall ? Colors.transparent : tokens.surfaces.panel.fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: widget.wall
              ? BorderSide.none
              : BorderSide(color: tokens.surfaces.panel.border),
        ),
        child: StarBridgeActionRow(
          focusNode: widget.focusNode,
          onActivate: (_, _) => widget.onPressed(),
          semanticLabel: [
            p.name,
            ?p.status,
            achievementPointsText(p),
            summary,
            ?p.note,
            progress ?? '',
          ].join('. '),
          baseRadius: 8,
          child: ExcludeSemantics(
            child: DefaultTextStyle(
              style: DefaultTextStyle.of(context).style,
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}

String _format(String text, Map<String, Object> values) {
  var out = text;
  values.forEach((key, value) => out = out.replaceAll('{$key}', '$value'));
  return out;
}

String achievementPointsText(AchievementPresentation p) {
  final s = p.strings;
  final quality = achievementQuality(p.definition);
  return _format(s.text('achievements.points.value'), {
    'quality': achievementQualityLabel(s, quality),
    'points': achievementQualityPoints(quality),
  });
}

class AchievementPointsLine extends StatelessWidget {
  const AchievementPointsLine({required this.presentation, super.key});
  final AchievementPresentation presentation;
  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final earned = presentation.earned;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: earned ? colors.accentSoft : null,
          border: Border.all(
            color: earned
                ? colors.accent
                : colors.textSecondary.withValues(alpha: .4),
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          child: Text(
            achievementPointsText(presentation),
            key: Key('achievement-points-${presentation.definition.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: earned ? colors.accent : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Text clamped to [lines]; when it does not fit, the ellipsis is followed by
/// a visible "details ›" hint (D207: never hide information silently).
class AchievementClampedText extends StatelessWidget {
  const AchievementClampedText(
    this.text, {
    required this.style,
    required this.width,
    required this.lines,
    super.key,
  });
  final String text;
  final TextStyle style;
  final double width;
  final int lines;
  @override
  Widget build(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      maxLines: lines,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width < 1 ? 1 : width);
    final cut = painter.didExceedMaxLines;
    painter.dispose();
    final body = Text(
      text,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!cut) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Text(
            AppStrings.of(context).text('achievements.points.more'),
            key: const Key('achievement-text-more'),
            style: TextStyle(fontSize: 11, color: context.tokens.colors.accent),
          ),
        ),
      ],
    );
  }
}

class AchievementProgress extends StatelessWidget {
  const AchievementProgress({
    required this.presentation,
    this.showStations = false,
    super.key,
  });
  final AchievementPresentation presentation;

  /// The reached-station list is detail-only; cards keep their height.
  final bool showStations;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (presentation.progressText case final text?)
        Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: context.tokens.colors.textSecondary,
          ),
        ),
      if (presentation.reachedStations case final names
          when showStations && names.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          presentation.strings
              .text('achievements.stationsVisited')
              .replaceAll(
                '{names}',
                names.join(
                  presentation.strings.text('achievements.stationsSeparator'),
                ),
              ),
          key: const Key('achievement-reached-stations'),
          style: TextStyle(
            fontSize: 12,
            color: context.tokens.colors.textSecondary,
          ),
        ),
      ],
      if (presentation.fraction case final value?) ...[
        const SizedBox(height: 5),
        LinearProgressIndicator(
          value: value,
          minHeight: 3,
          borderRadius: BorderRadius.circular(2),
        ),
      ],
    ],
  );
}

class AchievementRarityInfo extends StatelessWidget {
  const AchievementRarityInfo({required this.presentation, super.key});
  final AchievementPresentation presentation;
  @override
  Widget build(BuildContext context) {
    final text = presentation.rarityTextFor() ?? presentation.rarityStatusText;
    if (text == null) return const SizedBox.shrink();
    final label = presentation.rarityLabelFor();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: context.tokens.colors.textSecondary,
            ),
          ),
          if (label != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: context.tokens.colors.accentSoft,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.tokens.colors.accent,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AchievementSourceTag extends StatelessWidget {
  const AchievementSourceTag({super.key});
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: context.tokens.surfaces.panel.border),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Text(
        'SCM',
        style: TextStyle(
          fontSize: 11,
          color: context.tokens.colors.textSecondary,
        ),
      ),
    ),
  );
}

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_card_heading.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Title, one-line description and the current state as a badge.
class GameLogPanelHeading extends StatelessWidget {
  const GameLogPanelHeading({
    required this.title,
    required this.description,
    this.badge,
    this.color,
    super.key,
  });

  final String title;
  final String description;
  final String? badge;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    final heading = StarBridgeCardHeading(
      semantic: StarBridgeIconSemantic.account,
      title: title,
      subtitle: description,
    );
    final label = badge;
    if (label == null) return heading;
    final tone = color ?? t.colors.textSecondary;
    final chip = Container(
      key: const Key('game-log-state-badge'),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.sm,
        vertical: t.space.xs,
      ),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.1),
        border: Border.all(
          color: tone.withValues(alpha: 0.45),
          width: t.stroke.hairline,
        ),
        borderRadius: t.shape.small,
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.labelMedium?.copyWith(color: tone),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 560
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [heading],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                SizedBox(width: t.space.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: chip,
                ),
              ],
            ),
    );
  }
}

/// How the log was chosen and its full path, in one quiet row.
class GameLogSourceRow extends StatelessWidget {
  const GameLogSourceRow({required this.selection, this.path, super.key});

  final String selection;
  final String? path;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    return Wrap(
      spacing: t.space.sm,
      runSpacing: t.space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: t.space.xs,
            vertical: t.space.xxs,
          ),
          decoration: BoxDecoration(
            color: t.colors.accentSoft,
            borderRadius: t.shape.small,
          ),
          child: Text(
            selection,
            style: theme.labelSmall?.copyWith(color: t.colors.accent),
          ),
        ),
        if (path case final value?)
          SelectableText(
            value,
            style: theme.bodySmall?.copyWith(
              color: t.colors.textPrimary,
              fontFamily: t.typography.monoFamily,
            ),
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
      ],
    );
  }
}

/// The one-line conclusion: what the check found, tinted by outcome.
class GameLogVerdict extends StatelessWidget {
  const GameLogVerdict({
    required this.color,
    required this.text,
    this.icon,
    this.waiting,
    super.key,
  });

  final Color color;
  final String text;

  /// Outcome mark beside the text: match, mismatch or still waiting.
  final StarBridgeIconSemantic? icon;
  final Widget? waiting;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const Key('game-log-verdict'),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.sm,
        vertical: t.space.sm,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        border: BorderDirectional(
          start: BorderSide(color: color, width: t.stroke.strong),
        ),
      ),
      child: Row(
        children: [
          if (waiting case final spinner?) ...[
            SizedBox(width: 32, child: spinner),
            SizedBox(width: t.space.sm),
          ] else if (icon case final mark?) ...[
            StarBridgeIcon(mark, size: t.icons.medium, color: color),
            SizedBox(width: t.space.sm),
          ],
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Expected, detected and recent Handles side by side, each label above its
/// value, so the three can be compared at a glance.
class GameLogHandleTable extends StatelessWidget {
  const GameLogHandleTable({
    required this.cells,
    required this.matched,
    this.verdict,
    super.key,
  });

  final List<(String, String?)> cells;
  final bool matched;

  /// The conclusion, drawn as the head of the same block.
  final Widget? verdict;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    Widget cell((String, String?) entry) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.$1,
          style: theme.bodySmall?.copyWith(color: t.colors.textSecondary),
        ),
        SizedBox(height: t.space.xxs),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                entry.$2 ?? '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.titleSmall?.copyWith(
                  color: entry.$2 == null
                      ? t.colors.textDisabled
                      : t.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (matched && entry.$2 != null) ...[
              SizedBox(width: t.space.xxs),
              StarBridgeIcon(
                StarBridgeIconSemantic.connected,
                size: t.icons.small,
                color: t.colors.success,
              ),
            ],
          ],
        ),
      ],
    );
    final table = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.md,
        vertical: t.space.sm + t.space.xxs,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 420
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, entry) in cells.indexed) ...[
                    if (i > 0) SizedBox(height: t.space.sm),
                    cell(entry),
                  ],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, entry) in cells.indexed) ...[
                    if (i > 0) SizedBox(width: t.space.md),
                    Expanded(child: cell(entry)),
                  ],
                ],
              ),
      ),
    );
    return ClipRRect(
      key: const Key('game-log-handles'),
      borderRadius: t.shape.small,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.surfaces.ground.fill.withValues(alpha: 0.55),
          border: Border.all(
            color: t.surfaces.panel.border,
            width: t.stroke.hairline,
          ),
          borderRadius: t.shape.small,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [?verdict, table],
        ),
      ),
    );
  }
}

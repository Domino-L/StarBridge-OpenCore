import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_scope.dart';
import 'achievement_presentation.dart';

const achievementJourneyHall = 'bridge:journey';

const _journeyRewardIds = {
  'first-entry',
  'journey-lorville',
  'journey-area18',
  'journey-orison',
  'journey-new-babbage',
  'journey-stanton',
  'journey-grimhex',
  'journey-levski',
  'journey-pyro-majors',
  'journey-pyro-all',
};

bool journeyHallComplete(List<AchievementPresentation> entries) {
  final earned = {
    for (final entry in entries)
      if (entry.earned) entry.definition.id,
  };
  return earned.containsAll(_journeyRewardIds);
}

class AchievementHallCompletionFrame extends StatelessWidget {
  const AchievementHallCompletionFrame({
    required this.complete,
    required this.child,
    super.key,
  });

  final bool complete;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!complete) return child;
    const gold = AchievementHallPalette.gold;
    // A finished set: a gold rim with a warm halo, and a thin glint line
    // inside it so the edge reads as metal rather than a flat outline.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: gold.frame.withValues(alpha: .34), blurRadius: 22),
          BoxShadow(
            color: gold.glint.withValues(alpha: .12),
            blurRadius: 4,
            spreadRadius: 1,
          ),
        ],
      ),
      child: DecoratedBox(
        key: const Key('achievement-hall-completed-frame'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: gold.frame, width: 2),
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: gold.glint.withValues(alpha: .28)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class AchievementHallCompletion extends StatefulWidget {
  const AchievementHallCompletion({
    required this.title,
    required this.earned,
    required this.total,
    required this.complete,
    required this.primary,
    required this.secondary,
    this.showReward = false,
    this.wide = true,
    super.key,
  });

  /// Hall name, shown at the start of the header row (12-02: one compact header).
  final String title;

  /// Only halls with a full-set reward (the journey) show the reward plate.
  final bool showReward;

  /// Wide halls put everything on one line; narrow ones stack it.
  final bool wide;
  final int earned, total;
  final bool complete;
  final Color primary, secondary;

  @override
  State<AchievementHallCompletion> createState() =>
      _AchievementHallCompletionState();
}

class _AchievementHallCompletionState extends State<AchievementHallCompletion> {
  Future<int?> Function(String)? _readMilestone;
  Future<int?>? _amount;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final readMilestone = PointsScope.maybeOf(context)?.readMilestone;
    if (_readMilestone == readMilestone) return;
    _readMilestone = readMilestone;
    _amount = widget.showReward ? readMilestone?.call('journey') : null;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final textTheme = Theme.of(context).textTheme;
    const gold = AchievementHallPalette.gold;
    final complete = widget.complete;
    final accent = complete ? gold.frame : context.tokens.colors.stateAccent;
    final points = FutureBuilder<int?>(
      future: _amount,
      builder: (context, snapshot) => Text(
        snapshot.connectionState == ConnectionState.done &&
                snapshot.data != null
            ? strings
                  .text('achievements.hallCompletionPointsAmount')
                  .replaceAll('{amount}', '${snapshot.data}')
            : strings.text('achievements.hallCompletionPoints'),
      ),
    );
    final remaining = math.max(0, widget.total - widget.earned);
    final status = complete
        ? DecoratedBox(
            key: const Key('achievement-hall-reward-earned'),
            decoration: BoxDecoration(
              color: gold.frame.withValues(alpha: .18),
              border: Border.all(color: gold.frame.withValues(alpha: .7)),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Text(
                strings.text('achievements.hallCompletionRewardEarned'),
                style: textTheme.labelMedium?.copyWith(
                  color: gold.glint,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          )
        : Text(
            strings
                .text('achievements.hallCompletionRemaining')
                .replaceAll('{count}', '$remaining'),
            style: textTheme.labelMedium?.copyWith(color: widget.secondary),
          );
    // The reward is a plate of its own: icon, label above, what you get
    // below, and where you stand on the right.
    final reward = DecoratedBox(
      decoration: BoxDecoration(
        color: complete
            ? gold.frame.withValues(alpha: .10)
            : widget.secondary.withValues(alpha: .06),
        border: Border.all(
          color: complete
              ? gold.frame.withValues(alpha: .55)
              : widget.secondary.withValues(alpha: .28),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: complete ? .22 : .14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: StarBridgeIcon(
                  StarBridgeIconSemantic.celebration,
                  size: 20,
                  color: complete ? gold.glint : accent,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.text('achievements.hallCompletionReward'),
                    style: textTheme.labelSmall?.copyWith(
                      color: widget.secondary,
                      letterSpacing: .6,
                    ),
                  ),
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    style: textTheme.titleSmall?.copyWith(
                      color: complete ? gold.glint : widget.primary,
                      fontWeight: FontWeight.w600,
                    ),
                    child: points,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            status,
          ],
        ),
      ),
    );
    final count = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text:
                '${widget.earned} / ${widget.total} · ${widget.total == 0 ? 0 : widget.earned * 100 ~/ widget.total}%',
            style: textTheme.titleMedium?.copyWith(
              color: complete ? gold.glint : widget.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (complete)
            TextSpan(
              text: '   ${strings.text('achievements.hallCompletionDone')}',
              style: textTheme.labelLarge?.copyWith(
                color: gold.frame,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
    final bar = LinearProgressIndicator(
      value: widget.total == 0 ? 0 : widget.earned / widget.total,
      minHeight: 6,
      color: accent,
      backgroundColor: accent.withValues(alpha: .18),
      borderRadius: BorderRadius.circular(3),
    );
    final heading = Text(
      widget.title,
      style: textTheme.titleLarge?.copyWith(color: widget.primary),
    );
    return Padding(
      key: const Key('achievement-hall-completion'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Builder(
        builder: (context) {
          if (widget.wide) {
            // Title · count + full-width bar · reward, all on one line.
            return Row(
              children: [
                heading,
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [count, const SizedBox(height: 6), bar],
                  ),
                ),
                if (widget.showReward) ...[const SizedBox(width: 24), reward],
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Bound both labels so the percentage can wrap beside the title.
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: heading),
                  Flexible(flex: 2, child: count),
                ],
              ),
              const SizedBox(height: 8),
              bar,
              if (widget.showReward) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: reward,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

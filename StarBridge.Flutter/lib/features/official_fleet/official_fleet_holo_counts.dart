import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_passive_count.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_holo_deck.dart';
import 'official_fleet_holo_paint.dart';
import 'official_fleet_holo_readouts.dart';
import 'official_fleet_holo_timeline.dart';

/// The main-fleet header's readouts and counters (moved out of
/// official_fleet_holo_header.dart, which had reached the 800-line limit).
///
/// 0.7.4 TODO 42 (OrgPresenceMotion, user 11-20 "可以"): the first full entry
/// still counts each number up to its value; after that, live changes use the
/// passive count effect of the current interaction suite and never replay the
/// count-up.
class OfficialFleetHoloStats extends StatelessWidget {
  const OfficialFleetHoloStats({
    required this.stats,
    required this.readouts,
    required this.readoutsKey,
    required this.timeline,
    required this.narrow,
    super.key,
  });

  final List<OrganizationHoloStat> stats;
  final List<OrganizationHoloReadout> readouts;
  final Key? readoutsKey;
  final OfficialFleetHoloTimeline timeline;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final line = tokens.colors.textPrimary.withValues(alpha: .22);
    final label = text.labelMedium?.copyWith(
      color: tokens.colors.textSecondary,
    );
    // Readouts come first, so the counters keep the deck's right edge.
    final cells = <(Animation<double>, Widget)>[
      for (final item in readouts)
        (timeline.stat(0), OfficialFleetHoloReadout(item, label: label)),
      for (final (index, item) in stats.indexed)
        (
          timeline.stat(index),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.label, style: label),
              const SizedBox(height: 5),
              _HoloCount(
                item: item,
                entry: timeline.stat(index),
                countUp: timeline.countUp,
                style: text.headlineMedium?.copyWith(
                  fontFamily: tokens.typography.monoFamily,
                  fontFamilyFallback: tokens.typography.monoFallbacks,
                  fontWeight: FontWeight.w600,
                  fontSize: 30,
                  height: 1.05,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                  color: item.accent
                      ? tokens.colors.stateAccent
                      : tokens.colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
    ];
    final row = Wrap(
      key: stats.isEmpty ? null : const Key('official-fleet-holo-stats'),
      alignment: narrow ? WrapAlignment.start : WrapAlignment.end,
      // Labels share one top line; values and counters hang under them.
      crossAxisAlignment: WrapCrossAlignment.start,
      runSpacing: 10,
      children: [
        for (final (index, (animation, cell)) in cells.indexed)
          OfficialFleetSlideIn(
            animation: animation,
            dy: 14,
            child: IntrinsicHeight(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (index > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: OfficialFleetSkewedDivider(color: line),
                    ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: index == 0 ? 0 : 24,
                      end: index == cells.length - 1 ? 0 : 24,
                    ),
                    child: cell,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
    return readoutsKey == null
        ? row
        : KeyedSubtree(key: readoutsKey, child: row);
  }
}

/// One counter: the entry count-up while it runs, then the live passive
/// count (rail roll, scan brackets and an overlaid ▲/▼, glow), which shows
/// the real value immediately and only accompanies later changes.
class _HoloCount extends StatelessWidget {
  const _HoloCount({
    required this.item,
    required this.entry,
    required this.countUp,
    required this.style,
  });

  final OrganizationHoloStat item;
  final Animation<double> entry;
  final bool countUp;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: entry,
    builder: (context, _) {
      final value = item.value;
      if (value == null) return Text('—', style: style);
      if (countUp && entry.value < 1) {
        return Text(
          '${(value * entry.value.clamp(0.0, 1.0)).round()}',
          style: style,
        );
      }
      return StarBridgePassiveCount(
        value: value,
        style: style,
        markerOverlay: true,
      );
    },
  );
}

/// Opacity + offset entry used by every element of the timeline.
class OfficialFleetSlideIn extends StatelessWidget {
  const OfficialFleetSlideIn({
    required this.animation,
    required this.child,
    this.dx = 0,
    this.dy = 0,
    this.fade = true,
    super.key,
  });

  final Animation<double> animation;
  final double dx, dy;
  final bool fade;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final moved = Transform.translate(
        offset: Offset(dx, dy) * (1 - animation.value),
        child: child,
      );
      return fade
          ? Opacity(opacity: animation.value.clamp(0, 1), child: moved)
          : moved;
    },
  );
}

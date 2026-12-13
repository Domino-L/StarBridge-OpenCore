import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/icons/points_coin_mark.dart';
import 'points_shop_controller.dart';
import 'points_shop_deep_space.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

const pointsRailWidth = 316.0;

/// Right column on wide windows: balance, how to earn, recent records.
class PointsShopRail extends StatelessWidget {
  const PointsShopRail({
    required this.controller,
    required this.onAllRecords,
    super.key,
  });

  final PointsShopController controller;
  final ValueChanged<InteractionSource> onAllRecords;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: tokens.space.md,
      children: [
        PointsDeepRailPanel(
          first: true,
          child: PointsBalanceBlock(controller: controller),
        ),
        PointsDeepRailPanel(
          child: PointsEarnTable(catalog: controller.catalog),
        ),
        PointsDeepRailPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PanelTitle(shopText(context, 'recent')),
              SizedBox(height: tokens.space.xs),
              for (final entry in controller.entries.take(5))
                PointsEntryRow(entry: entry, compact: true),
              if (controller.entries.isEmpty)
                Text(
                  shopText(context, 'noRecords'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.colors.textSecondary),
                ),
              SizedBox(height: tokens.space.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StarBridgeActionButton(
                  controlKey: const ValueKey('points-all-records'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: onAllRecords,
                  child: Text(shopText(context, 'allRecords')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class PointsBalanceBlock extends StatelessWidget {
  const PointsBalanceBlock({required this.controller, super.key});

  final PointsShopController controller;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final summary = controller.summary;
    final dim = controller.stale || summary == null;
    final numberColor = dim
        ? tokens.colors.textSecondary
        : tokens.colors.textPrimary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelTitle(shopText(context, 'citizenPoints')),
        SizedBox(height: tokens.space.xs),
        Row(
          children: [
            PointsCoinMark(
              size: 26,
              color: dim ? tokens.colors.textSecondary : tokens.colors.accent,
            ),
            SizedBox(width: tokens.space.sm),
            Text(
              summary == null ? '—' : formatPoints(summary.balance),
              key: const ValueKey('points-shop-balance'),
              style: text.displaySmall?.copyWith(
                color: numberColor,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        if (summary != null) ...[
          SizedBox(height: tokens.space.xxs),
          Text(
            shopText(context, 'totals', {
              'earned': formatPoints(summary.earnedTotal),
              'spent': formatPoints(summary.spentTotal),
            }),
            style: text.bodySmall?.copyWith(color: tokens.colors.textSecondary),
          ),
        ],
        if (summary?.showBackfillNotice ?? false) ...[
          SizedBox(height: tokens.space.xxs),
          Text(
            shopText(context, 'backfill'),
            style: text.bodySmall?.copyWith(color: tokens.colors.info),
          ),
        ],
        if (controller.stale) ...[
          SizedBox(height: tokens.space.xxs),
          Text(
            shopText(context, 'staleBalance'),
            style: text.bodySmall?.copyWith(color: tokens.colors.warning),
          ),
        ],
      ],
    );
  }
}

/// How to earn. Numbers come from the catalog; the draw line only shows
/// numbers when the catalog view carries the draw rule.
class PointsEarnTable extends StatelessWidget {
  const PointsEarnTable({required this.catalog, super.key});

  final PointsCatalog? catalog;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final quality = catalog?.quality ?? const <String, int>{};
    final holiday = catalog?.milestones['scm-holiday'];
    final journey = catalog?.milestones['journey'];
    // Only rule 2 (quality base × fortune multiplier) is known to the client.
    final draw = catalog?.draw?.rule == 2 ? catalog!.draw : null;
    final qualityLine = [
      for (final entry in pointsQualityNames)
        if (quality[entry] != null)
          '${shopText(context, entry)} ${formatPoints(quality[entry]!)}',
    ].join(' · ');
    final rows = <(String, String)>[
      (
        shopText(context, 'achievement'),
        qualityLine.isEmpty
            ? shopText(context, 'achievementRate')
            : shopText(context, 'scmRate', {'rates': qualityLine}),
      ),
      if (holiday != null)
        (shopText(context, 'milestone'), formatPoints(holiday)),
      if (journey != null)
        (shopText(context, 'journeyMilestone'), formatPoints(journey)),
      if (draw == null)
        (shopText(context, 'fortune'), shopText(context, 'drawRate'))
      else ...[
        (
          shopText(context, 'fortune'),
          [
            for (final entry in pointsDrawQualityNames)
              if (draw.base[entry] != null)
                '${shopText(context, entry)} ${draw.base[entry]}',
          ].join(' · '),
        ),
        (shopText(context, 'fortuneRange'), _multiplierLine(context, draw)),
        (
          shopText(context, 'drawSeven'),
          shopText(context, 'bonus', {'value': formatPoints(draw.draw7Bonus)}),
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PanelTitle(shopText(context, 'earn')),
        SizedBox(height: tokens.space.xs),
        for (final (label, value) in rows)
          Padding(
            padding: EdgeInsets.symmetric(vertical: tokens.space.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 86,
                  child: Text(
                    label,
                    style: text.bodySmall?.copyWith(
                      color: tokens.colors.textSecondary,
                    ),
                  ),
                ),
                Expanded(child: Text(value, style: text.bodySmall)),
              ],
            ),
          ),
      ],
    );
  }

  static String _multiplierLine(BuildContext context, PointsDrawRule draw) {
    String range(String key, String name) {
      final value = draw.multipliers[key];
      if (value == null) return '';
      final (low, high) = value;
      String n(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
      return low == high ? '$name ×${n(low)}' : '$name ×${n(low)}–${n(high)}';
    }

    return [
      range('great-blessing', shopText(context, 'greatBlessing')),
      range('super-lucky', shopText(context, 'superLucky')),
      range('super-unlucky', shopText(context, 'superUnlucky')),
    ].where((part) => part.isNotEmpty).join(' · ');
  }
}

class PointsEntryRow extends StatelessWidget {
  const PointsEntryRow({required this.entry, this.compact = false, super.key});

  final PointsEntry entry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final strings = AppStrings.of(context);
    final positive = entry.delta > 0;
    final local = entry.createdAt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final when =
        '${local.month}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.space.xxs + 1),
      child: Row(
        children: [
          SizedBox(
            width: 70,
            child: Text(
              formatPointsDelta(entry.delta),
              style: text.bodyMedium?.copyWith(
                color: positive
                    ? tokens.colors.success
                    : tokens.colors.textSecondary,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Text(
              pointsEntryLabel(entry, strings),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall,
            ),
          ),
          Text(
            compact
                ? when
                : shopText(context, 'entryBalance', {
                    'when': when,
                    'value': formatPoints(entry.balanceAfter),
                  }),
            style: text.bodySmall?.copyWith(color: tokens.colors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _PanelTitle extends StatelessWidget {
  const _PanelTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: Theme.of(context).textTheme.labelLarge?.copyWith(
      color: context.tokens.colors.textSecondary,
      fontWeight: FontWeight.w600,
    ),
  );
}

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/icons/points_coin_mark.dart';
import 'points_shop_controller.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'points_shop_records_dialog.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

class PointsShopRail extends StatelessWidget {
  const PointsShopRail({
    required this.controller,
    required this.tabs,
    required this.horizontal,
    super.key,
  });
  final PointsShopController controller;
  final Widget tabs;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final balance = PointsBalanceBlock(controller: controller);
    final records = StarBridgeActionButton(
      controlKey: ValueKey(
        horizontal ? 'points-strip-records' : 'points-all-records',
      ),
      onActivate: (s) =>
          showPointsRecordsDialog(context, controller, source: s),
      child: Text(shopText(context, 'redemptionHistory')),
    );
    final earn = StarBridgeActionButton(
      controlKey: ValueKey(horizontal ? 'points-strip-earn' : 'points-earn'),
      onActivate: (s) => showStarBridgeDialog<void>(
        context,
        source: s,
        builder: (context) => StarBridgeAlertDialog(
          key: const ValueKey('points-earn-dialog'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: PointsEarnTable(catalog: controller.catalog),
            ),
          ),
          actions: [
            StarBridgeDialogAction.close(
              label: shopText(context, 'close'),
              autofocus: true,
            ),
          ],
        ),
      ),
      child: Text(shopText(context, 'earnPoints')),
    );
    return ColoredBox(
      color: t.surfaces.raised.fill.withValues(alpha: 0.6),
      child: SingleChildScrollView(
        primary: false,
        key: ValueKey(horizontal ? 'points-shop-strip' : 'points-shop-rail'),
        scrollDirection: horizontal ? Axis.horizontal : Axis.vertical,
        padding: horizontal
            ? EdgeInsets.all(t.space.sm)
            : EdgeInsets.symmetric(vertical: t.space.xl),
        child: horizontal
            ? Row(
                spacing: t.space.sm,
                children: [
                  SizedBox(width: 150, child: balance),
                  records,
                  earn,
                  tabs,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      t.space.md,
                      0,
                      t.space.md,
                      t.space.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: t.space.sm,
                      children: [balance, records, earn],
                    ),
                  ),
                  tabs,
                ],
              ),
      ),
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
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PointsCoinMark(
                size: 20,
                color: dim
                    ? tokens.colors.textSecondary
                    : tokens.colors.stateAccent,
              ),
              SizedBox(width: tokens.space.sm),
              Text(
                summary == null ? '—' : formatPoints(summary.balance),
                key: const ValueKey('points-shop-balance'),
                style: text.titleLarge?.copyWith(
                  color: numberColor,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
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

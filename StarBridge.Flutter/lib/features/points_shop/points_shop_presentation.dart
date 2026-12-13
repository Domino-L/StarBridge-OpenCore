import 'package:flutter/widgets.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/styles/points_shop_palette.dart';
import '../achievements/achievement_catalog.dart';
import 'points_shop_models.dart';

final class PointsItemPresentation {
  const PointsItemPresentation(
    this.name,
    this.blurb,
    this.useLabel, {
    this.tier,
  });

  final String name, blurb, useLabel;
  final String? tier;

  PointsItemPresentation localize(AppStrings strings) => PointsItemPresentation(
    pointsText(strings, name),
    pointsText(strings, blurb),
    pointsText(strings, useLabel),
    tier: tier,
  );

  static PointsItemPresentation forItem(
    PointsCatalogItem item,
    AppStrings strings,
  ) =>
      pointsItemPresentations[item.id]?.localize(strings) ??
      PointsItemPresentation(
        item.id,
        pointsText(strings, 'chatBubble'),
        pointsText(strings, 'equipBubble'),
      );
}

/// Client-side presentation for known catalog items.
const pointsItemPresentations = {
  'bubble.nightshade': PointsItemPresentation(
    'nightshade',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.verdict': PointsItemPresentation(
    'verdict',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.nightfall-signal': PointsItemPresentation(
    'nightfallSignal',
    'chatBubble',
    'equipBubble',
  ),
  // D427: new bubbles (static 3500, animated 5000).
  'bubble.carbon': PointsItemPresentation(
    'carbon',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.contour': PointsItemPresentation(
    'contourGold',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.contour-jade': PointsItemPresentation(
    'contourJade',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.contour-titanium': PointsItemPresentation(
    'contourTitanium',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.nebula': PointsItemPresentation(
    'nebula',
    'chatBubble',
    'equipBubble',
  ),
  'bubble.aurora': PointsItemPresentation(
    'aurora',
    'chatBubble',
    'equipBubble',
  ),
  'visor.nightfall-signal': PointsItemPresentation(
    'nightfallSignal',
    'nightfallSignalBlurb',
    'appearanceHub',
  ),
  'visor.verdict-v2': PointsItemPresentation(
    'verdict',
    'verdictBlurb',
    'appearanceHub',
    tier: 'advanced',
  ),
  'visor.nightshade-v2': PointsItemPresentation(
    'nightshade',
    'nightshadeBlurb',
    'appearanceHub',
  ),
  favoriteShowcaseSlotItemId: PointsItemPresentation(
    'showcase',
    'showcaseBlurb',
    'arrange',
  ),
  'celebration.g1': PointsItemPresentation(
    'glass',
    'glassBlurb',
    'viewAchievements',
  ),
};

/// D417: retired and delisted; an older server may still list them.
const pointsRetiredItems = {'bubble.cockpit', 'bubble.starchart'};

const pointsShelfOrder = [
  PointsItemKind.visor,
  PointsItemKind.chatBubble,
  PointsItemKind.slot,
  PointsItemKind.celebration,
  PointsItemKind.small,
];

String pointsText(
  AppStrings strings,
  String key, [
  Map<String, Object?> values = const {},
]) {
  return strings
      .text('points.shop.$key')
      .replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (match) => values[match[1]]?.toString() ?? match[0]!,
      );
}

String shopText(
  BuildContext context,
  String key, [
  Map<String, Object?> values = const {},
]) => pointsText(AppStrings.of(context), key, values);

String pointsDiscountPeriod(BuildContext context, PointsCatalogItem item) {
  final key = switch (item.discountLabelKey) {
    'discount' => 'discount',
    'discount.limited' => 'discountLimited',
    'discount.test-period' => 'discountTestPeriod',
    _ => switch (item.pricePeriod) {
      'testPeriod' => 'discountTestPeriod',
      'limited' => 'discountLimited',
      'bundle' => 'bundle',
      _ => 'discount',
    },
  };
  return shopText(context, key);
}

String pointsDiscountBadge(
  BuildContext context,
  PointsCatalogItem item, {
  int? bundleDiscount,
}) {
  if (item.price == 0) return shopText(context, 'discountFree');
  if (item.isBundleOffer) {
    return bundleDiscount == null
        ? shopText(context, 'bundle')
        : shopText(context, 'bundleDiscount', {'value': bundleDiscount});
  }
  return shopText(context, 'discountPercent', {'value': item.discountPercent});
}

String pointsShelfTitle(BuildContext context, PointsItemKind kind) =>
    kind == PointsItemKind.unknown ? '' : shopText(context, kind.name);

String formatPoints(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

String formatPointsDelta(int delta) =>
    delta > 0 ? '+${formatPoints(delta)}' : formatPoints(delta);

String pointsEntryLabel(PointsEntry entry, AppStrings strings) {
  String text(String key, [Map<String, Object?> values = const {}]) =>
      pointsText(strings, key, values);
  switch (entry.kind) {
    case 'achievement':
    case 'backfill' when entry.sourceKey.startsWith('own:'):
      final name =
          _achievementName(entry.sourceKey, strings) ?? text('achievement');
      // Backfilled lines read like normal ones (D317).
      return text('achievementEntry', {'name': name});
    case 'scm':
    case 'backfill':
      return text('scm');
    case 'draw':
      return text('fortune');
    case 'draw7':
      return text('drawSevenEntry');
    case 'milestone':
      return text(
        entry.sourceKey == 'milestone:journey'
            ? 'journeyMilestone'
            : 'milestone',
      );
    case 'redeem':
      final item = pointsItemPresentations[entry.itemId];
      return item == null
          ? text('redeem')
          : text('redeemEntry', {'name': text(item.name)});
    default:
      return text(entry.delta < 0 ? 'spent' : 'earned');
  }
}

String? _achievementName(String key, AppStrings strings) {
  if (!key.startsWith('own:')) return null;
  final parts = key.substring(4).split(':');
  for (final definition in achievementCatalog) {
    if (definition.id != parts.first) continue;
    final name = strings.text(definition.nameKey);
    if (parts.length > 1 && parts[1].startsWith('L')) {
      final level = int.tryParse(parts[1].substring(1));
      if (level != null) return '$name ${AchievementDefinition.roman(level)}';
    }
    return name;
  }
  return null;
}

const pointsQualityNames = ['steel', 'cyan', 'gold'];

const pointsDrawQualityNames = [
  'iron',
  'copper',
  'silver',
  'platinum',
  'gold',
  'quantum',
];

Color pointsTierColor(
  String? tier, {
  required Color accent,
  required Color muted,
}) => switch (tier) {
  'flagship' => PointsShopPalette.flagship,
  'advanced' => accent,
  _ => muted,
};

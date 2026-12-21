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
  achievementShowcaseSlotItemId: PointsItemPresentation(
    'achievementShowcase',
    'achievementShowcaseBlurb',
    'arrange',
  ),
  'wallpapers.new-babbage': PointsItemPresentation(
    'wallpapers.new-babbage',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.orison': PointsItemPresentation(
    'wallpapers.orison',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.area18': PointsItemPresentation(
    'wallpapers.area18',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.lorville': PointsItemPresentation(
    'wallpapers.lorville',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.stanton': PointsItemPresentation(
    'wallpapers.stanton',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.nyx-levski': PointsItemPresentation(
    'wallpapers.nyx-levski',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.nyx-space': PointsItemPresentation(
    'wallpapers.nyx-space',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.far-stars': PointsItemPresentation(
    'wallpapers.far-stars',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p09': PointsItemPresentation(
    'wallpapers.ship.p09',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p10': PointsItemPresentation(
    'wallpapers.ship.p10',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p11': PointsItemPresentation(
    'wallpapers.ship.p11',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p12': PointsItemPresentation(
    'wallpapers.ship.p12',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p13': PointsItemPresentation(
    'wallpapers.ship.p13',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p14': PointsItemPresentation(
    'wallpapers.ship.p14',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p15': PointsItemPresentation(
    'wallpapers.ship.p15',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p16': PointsItemPresentation(
    'wallpapers.ship.p16',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p17': PointsItemPresentation(
    'wallpapers.ship.p17',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p18': PointsItemPresentation(
    'wallpapers.ship.p18',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p19': PointsItemPresentation(
    'wallpapers.ship.p19',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p20': PointsItemPresentation(
    'wallpapers.ship.p20',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p21': PointsItemPresentation(
    'wallpapers.ship.p21',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p22': PointsItemPresentation(
    'wallpapers.ship.p22',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p23': PointsItemPresentation(
    'wallpapers.ship.p23',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p24': PointsItemPresentation(
    'wallpapers.ship.p24',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.p25': PointsItemPresentation(
    'wallpapers.ship.p25',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-liberator': PointsItemPresentation(
    'wallpapers.ship.v3-liberator',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-hornet': PointsItemPresentation(
    'wallpapers.ship.v3-hornet',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-hammerhead': PointsItemPresentation(
    'wallpapers.ship.v3-hammerhead',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-scorpius': PointsItemPresentation(
    'wallpapers.ship.v3-scorpius',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-corsair': PointsItemPresentation(
    'wallpapers.ship.v3-corsair',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-santokyai': PointsItemPresentation(
    'wallpapers.ship.v3-santokyai',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-tumbril': PointsItemPresentation(
    'wallpapers.ship.v3-tumbril',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-cutlass': PointsItemPresentation(
    'wallpapers.ship.v3-cutlass',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-eclipse': PointsItemPresentation(
    'wallpapers.ship.v3-eclipse',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-razor': PointsItemPresentation(
    'wallpapers.ship.v3-razor',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v3-ares': PointsItemPresentation(
    'wallpapers.ship.v3-ares',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v4-gladiator': PointsItemPresentation(
    'wallpapers.ship.v4-gladiator',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v4-hurricane': PointsItemPresentation(
    'wallpapers.ship.v4-hurricane',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v4-f8c': PointsItemPresentation(
    'wallpapers.ship.v4-f8c',
    'backgroundBlurb',
    'setBackground',
  ),
  'wallpapers.ship.v4-arrow': PointsItemPresentation(
    'wallpapers.ship.v4-arrow',
    'backgroundBlurb',
    'setBackground',
  ),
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
  'bubble.sky': PointsItemPresentation('sky', 'skyBlurb', 'equipBubble'),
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
  PointsItemKind.background,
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

String? pointsBackgroundHint(BuildContext context, PointsCatalogItem item) {
  final offer = item.discountCondition;
  if (offer == null) return null;
  if (offer.met) return shopText(context, 'metOffer');
  const places = {
    'journey-new-babbage',
    'journey-area18',
    'journey-orison',
    'journey-lorville',
    'journey-grimhex',
    'journey-levski',
    'journey-stanton',
  };
  final condition = switch (offer.kind) {
    'ship' => shopText(context, 'shipOffer'),
    'milestone' when offer.ids.contains('journey') => shopText(
      context,
      'journeyOffer',
    ),
    'achievement'
        when offer.ids.isNotEmpty && offer.ids.every(places.contains) =>
      shopText(context, 'visitOffer', {
        'place': offer.ids
            .map((id) => shopText(context, id))
            .join(shopText(context, 'either')),
      }),
    _ => null,
  };
  if (condition == null) return null;
  final chinese = AppStrings.of(context).locale.languageCode == 'zh';
  return shopText(context, 'offer', {
    'condition': condition,
    'rate': chinese
        ? (offer.rate / 10).toStringAsFixed(offer.rate % 10 == 0 ? 0 : 1)
        : offer.rate,
  });
}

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
  if (item.kind == PointsItemKind.background &&
      item.discountCondition?.met == true) {
    return shopText(context, 'metOffer');
  }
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

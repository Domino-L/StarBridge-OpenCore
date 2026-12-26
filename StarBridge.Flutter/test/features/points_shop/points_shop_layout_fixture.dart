import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import 'points_shop_fake_port.dart';

const sets = {
  'area18': ['w94', 'w101', 'w102'],
  'lorville': ['sc-22', 'sc-19', 'sc-23'],
  'far-stars': ['w02', 'w13', 'w28'],
  'new-babbage': ['w95', 'w96', 'w97'],
  'orison': ['w98', 'w99', 'w100'],
  'stanton': ['w01', 'w04', 'w05'],
  'nyx-levski': ['w115', 'w116', 'w117'],
  'nyx-space': ['w121', 'w122', 'w123'],
  'ship.p09': ['w31', 'w32', 'w33'],
  'ship.p10': ['w34', 'w35', 'w36'],
  'ship.p11': ['w37', 'w38', 'w39'],
};
final layoutItems = [
  const PointsCatalogItem(
    id: 'visor.nightfall-signal',
    kind: PointsItemKind.visor,
    price: 11000,
  ),
  const PointsCatalogItem(
    id: 'visor.nightshade-v2',
    kind: PointsItemKind.visor,
    price: 7000,
  ),
  verdict,
  for (final id in [
    'nightshade',
    'verdict',
    'nightfall-signal',
    'nebula',
    'aurora',
    'sky',
    'carbon',
    'contour',
    'contour-jade',
    'contour-titanium',
  ])
    PointsCatalogItem(
      id: 'bubble.$id',
      kind: PointsItemKind.chatBubble,
      price: id.startsWith('c') ? 3500 : 5000,
      motion: id.startsWith('c') ? 'static' : 'animated',
    ),
  for (final e in sets.entries)
    PointsCatalogItem(
      id: 'wallpapers.${e.key}',
      kind: PointsItemKind.background,
      price: 1800,
      wallpapers: e.value,
    ),
  showcase,
  const PointsCatalogItem(
    id: achievementShowcaseSlotItemId,
    kind: PointsItemKind.slot,
    free: 1,
    max: 5,
    priceSteps: [PointsPriceStep(2, 5, 600)],
  ),
];

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/solid_png.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

const _ships = [
  'Cutlass Black',
  'Avenger Titan',
  'C1 Spirit',
  'Carrack',
  'Freelancer MAX',
  'Gladius',
  'Cutlass Red',
  'Constellation Taurus',
  'Caterpillar',
  'Vulture',
  'Mercury Star Runner',
  'Reclaimer',
  'Prospector',
  'Cutlass Blue',
  'MOLE',
  'Vanguard Warden',
  'Vanguard Sentinel',
  'Vanguard Harbinger',
  'Eclipse',
  'Hammerhead',
  'Sabre',
  'Retaliator',
  'Redeemer',
  'Gladiator',
  'Arrow',
  'Hurricane',
  'F7C Hornet',
  'F7C-M Super Hornet',
  'F8C Lightning',
  'Hawk',
  'Terrapin',
  'Valkyrie',
  'Pisces C8X',
  'Pisces C8R',
  'Aurora MR',
  'Aurora LN',
  'Mustang Alpha',
  'Mustang Beta',
  'Nomad',
  'Constellation Andromeda',
  'Constellation Phoenix',
  'Constellation Aquila',
  'Scorpius',
  'Mantis',
  'Aurora ES',
  '100i',
  '125a',
  '135c',
  '300i',
  '315p',
  '325a',
  '350r',
  '400i',
  '600i Explorer',
  '890 Jump',
  'Corsair',
  'Cutter',
  'Buccaneer',
  'Herald',
  'Cutlass Steel',
  'C2 Hercules',
  'A2 Hercules',
];

String _shipId(String name) =>
    '$shipPackPrefix${name.toLowerCase().replaceAll(' ', '-')}';

const _zhShips = {
  'Cutlass Black': '弯刀 黑',
  'Cutlass Red': '弯刀 红',
  'Cutlass Blue': '弯刀 蓝',
  'Cutlass Steel': '弯刀 钢',
};

// Extra display names belong to this in-memory catalog only.
final _names = {
  for (final ship in _ships) _shipId(ship): ship,
  'wallpapers.crusader': '十字军星',
  'wallpapers.hurston': '赫斯顿',
  'wallpapers.microtech': '微技术星',
  'wallpapers.arccorp': '弧光星',
  'visor.dawn': '晨曦',
  'visor.frost': '霜影',
  'celebration.comet': '彗尾',
  'celebration.light': '极光',
  'small.orbit': '轨道徽章',
  'small.starlight': '星光挂件',
  'bubble.tide': '潮汐',
  'bubble.flare': '耀斑',
  'bubble.ice': '冰晶',
  'bubble.mist': '晨雾',
  'bubble.glow': '余晖',
};

/// No live reads. The comparison uses the client's existing 8 + 32 IDs.
/// Keep ships last in the projection so item 90 is deep in a lazy list.
List<PointsCatalogItem> capacityItems({bool current = false}) {
  final places = pointsItemPresentations.keys
      .where(
        (id) => id.startsWith('wallpapers.') && !id.startsWith(shipPackPrefix),
      )
      .take(8);
  final ships = current
      ? pointsItemPresentations.keys
            .where((id) => id.startsWith(shipPackPrefix))
            .take(32)
      : _ships.map(_shipId);
  final bubbles = pointsItemPresentations.keys
      .where((id) => id.startsWith('bubble.') && id != 'bubble.sky')
      .take(9);
  return [
    verdict,
    nightshade,
    const PointsCatalogItem(
      id: 'visor.nightfall-signal',
      kind: PointsItemKind.visor,
      price: 11000,
    ),
    showcase,
    const PointsCatalogItem(
      id: achievementShowcaseSlotItemId,
      kind: PointsItemKind.slot,
      free: 1,
      max: 5,
      priceSteps: [PointsPriceStep(2, 5, 1200)],
    ),
    const PointsCatalogItem(
      id: 'celebration.g1',
      kind: PointsItemKind.celebration,
      price: 1200,
    ),
    for (final id in bubbles)
      PointsCatalogItem(id: id, kind: PointsItemKind.chatBubble, price: 3500),
    if (!current)
      for (final id in _names.keys.where((id) => !id.startsWith('wallpapers.')))
        PointsCatalogItem(
          id: id,
          kind: switch (id.split('.').first) {
            'visor' => PointsItemKind.visor,
            'celebration' => PointsItemKind.celebration,
            'bubble' => PointsItemKind.chatBubble,
            _ => PointsItemKind.small,
          },
          price: 2400,
        ),
    for (final (i, id) in [
      ...places,
      if (!current)
        ..._names.keys.where(
          (id) =>
              id.startsWith('wallpapers.') && !id.startsWith(shipPackPrefix),
        ),
    ].indexed)
      PointsCatalogItem(
        id: id,
        kind: PointsItemKind.background,
        owned: i % 4 == 1,
        price: 1400 + i * 50,
        wallpapers: const ['w50', 'w52', 'w56'],
      ),
    for (final (i, id) in ships.indexed)
      PointsCatalogItem(
        id: id,
        kind: PointsItemKind.background,
        owned: i % 5 == 1,
        price: 800 + (i * 7 % 13) * 100,
        regularPrice: i % 4 == 0 ? 2400 : null,
        pricePeriod: i % 4 == 0 ? 'limited' : null,
        wallpapers: const ['w55', 'w56'],
      ),
  ];
}

class CapacityShop extends PointsShopController {
  CapacityShop(super.port);

  @override
  Map<PointsItemKind, List<PointsCatalogItem>> get shelves {
    final result = super.shelves;
    for (final item in catalog?.items ?? const <PointsCatalogItem>[]) {
      if (_names.containsKey(item.id) && !result[item.kind]!.contains(item)) {
        result[item.kind]!.add(item);
      }
    }
    return result;
  }

  @override
  PointsItemPresentation lookFor(PointsCatalogItem item, AppStrings strings) {
    final english = _names[item.id];
    if (english == null) return super.lookFor(item, strings);
    final name = strings.locale.languageCode == 'zh'
        ? _zhShips[english] ?? english
        : english;
    return PointsItemPresentation(
      name,
      '',
      pointsText(strings, 'appearanceHub'),
    );
  }
}

class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state =
      ValueNotifier<PointsBalanceState>(const PointsBalanceKnown(8450));
}

TestArtBundle shopArtBundle({AssetBundle? source}) => TestArtBundle(const {
  'assets/profile-wallpapers/formation-flight.jpg',
  'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
  'assets/overlay-appearances/Visor.png',
  'assets/points-shop/visor-hero-opening.png',
}, source: source);

typedef CapacityHarness = ({PointsShopController shop, PointsShopFocus focus});

Future<CapacityHarness> mountCapacity(
  WidgetTester tester,
  List<PointsCatalogItem> items, {
  Size window = const Size(1280, 900),
  bool light = false,
  PointsItemKind? tab,
}) async {
  size(tester, window);
  final base = exampleCatalog();
  final port = FakePointsShopPort()
    ..catalogRead = PointsReadOk(
      PointsCatalog(
        quality: base.quality,
        milestones: base.milestones,
        items: items,
      ),
    )
    ..ownedRead = const PointsReadOk([
      PointsOwnedItem(itemId: 'bubble.carbon', source: 'redeem'),
      PointsOwnedItem(
        itemId: favoriteShowcaseSlotItemId,
        source: 'redeem',
        total: 1,
      ),
    ]);
  final shop = CapacityShop(port)..lastTab = tab?.name;
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    shop.dispose();
    balance.state.dispose();
  });

  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: shopArtBundle(source: PrivateMediaBundle(present: false)),
      child: scopedApp(
        Scaffold(
          body: PointsScope(
            focus: focus,
            balance: balance,
            child: PointsShopPage(controller: shop, onUse: (_, _, _) {}),
          ),
        ),
        InteractionSuite.standard,
        reduce: true,
        light: light,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (shop: shop, focus: focus);
}

Finder shopKey(String id) => find.byKey(ValueKey('points-$id'));
Future<void> chooseFilter(
  WidgetTester tester,
  String group,
  String label,
) async {
  if (group == 'ownership') {
    await tester.tap(shopKey(label == '已拥有' ? 'tab-owned' : 'tab-unowned'));
    await tester.pumpAndSettle();
    return;
  }
  await tester.tap(
    find.descendant(of: shopKey('filter-$group'), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

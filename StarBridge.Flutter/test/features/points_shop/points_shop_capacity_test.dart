import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_search_field.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_band_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_filter_bar.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';

import 'points_shop_capacity_fixture.dart';

const _background = PointsItemKind.background;

List<PointsCatalogItem> _ships(int count) => capacityItems()
    .where((item) => item.id.startsWith(shipPackPrefix))
    .take(count)
    .toList();

List<PointsCatalogItem> _mountedShips(WidgetTester tester) => tester
    .widgetList<PointsShopBandCard>(find.byType(PointsShopBandCard))
    .map((tile) => tile.item)
    .toList();

void main() {
  test('fixture distribution and translated category actions', () {
    final current = capacityItems(current: true);
    expect(current, hasLength(55));
    expect(
      current.where((i) => i.id.startsWith(shipPackPrefix)),
      hasLength(32),
    );
    final items = capacityItems();
    expect(items.map((i) => i.id).toSet(), hasLength(100));
    expect(items.where((i) => i.id.startsWith(shipPackPrefix)), hasLength(62));
    expect(
      {
        for (final kind in pointsShelfOrder)
          kind: items.where((i) => i.kind == kind).length,
      },
      {
        PointsItemKind.visor: 5,
        PointsItemKind.celebration: 3,
        PointsItemKind.chatBubble: 14,
        PointsItemKind.small: 2,
        PointsItemKind.slot: 2,
        _background: 74,
      },
    );
    for (final locale in AppStrings.supportedLocales) {
      expect(
        pointsText(AppStrings.resolve(locale), 'viewAll', {'n': 62}),
        locale.languageCode == 'en' ? 'View all 62 items' : '查看全部 62 件',
      );
    }
  });

  testWidgets('one overview row resizes and opens the full category', (
    tester,
  ) async {
    final items = capacityItems()
        .where((i) => i.kind == PointsItemKind.chatBubble)
        .take(5)
        .toList();
    final harness = await mountCapacity(
      tester,
      items,
      window: const Size(1280, 1200),
    );
    expect(find.byType(PointsShopBandCard), findsNWidgets(4));
    tester.view.physicalSize = const Size(520, 1200);
    await tester.pumpAndSettle();
    expect(find.byType(PointsShopBandCard), findsNWidgets(2));
    await tester.tap(shopKey('view-all-chatBubble'));
    await tester.pumpAndSettle();
    expect(harness.shop.lastTab, 'chatBubble');
    expect(find.byType(PointsShopBandCard), findsNWidgets(5));
    expect(shopKey('view-all-chatBubble'), findsNothing);
  });

  testWidgets('view all keeps the name search and ownership filter', (
    tester,
  ) async {
    await mountCapacity(tester, _ships(62));
    await chooseFilter(tester, 'ownership', '未拥有');
    await tester.enterText(shopKey('filter-search'), '弯刀');
    await tester.pumpAndSettle();
    await tester.tap(shopKey('view-all-background'));
    await tester.pumpAndSettle();
    expect(find.text('弯刀 黑'), findsOneWidget);
    final filters = tester
        .widget<PointsShopFilterBar>(find.byType(PointsShopFilterBar))
        .filters;
    expect(filters.ownership, ShopOwnership.unowned);
    expect(filters.search.text, '弯刀');
  });

  for (final count in [23, 24, 25, 39, 40, 41]) {
    testWidgets('$count items use strict category thresholds', (tester) async {
      await mountCapacity(tester, _ships(count), tab: _background);
      expect(
        shopKey("filter-sort"),
        count > 24 ? findsOneWidget : findsNothing,
      );
      expect(find.byType(StarBridgeSearchField), findsOneWidget);
    });
  }

  testWidgets('ownership, price in both directions and catalog order', (
    tester,
  ) async {
    final items = _ships(62);
    await mountCapacity(tester, items, tab: _background);
    await chooseFilter(tester, 'ownership', '已拥有');
    expect(_mountedShips(tester), isNotEmpty);
    expect(_mountedShips(tester).every((i) => i.owned!), isTrue);
    await chooseFilter(tester, 'ownership', '未拥有');
    expect(_mountedShips(tester).every((i) => !i.owned!), isTrue);
    await chooseFilter(tester, 'ownership', '未拥有');
    for (final (label, direction) in [
      ('价格从低到高', 1),
      ('价格从高到低', -1),
      ('推荐', 0),
    ]) {
      await chooseFilter(tester, 'sort', label);
      final expected = [...items]
        ..sort((a, b) {
          final byPrice = direction * a.price!.compareTo(b.price!);
          return byPrice != 0
              ? byPrice
              : items.indexOf(a).compareTo(items.indexOf(b));
        });
      final visible = _mountedShips(tester);
      expect(visible, isNotEmpty);
      expect(visible, expected.take(visible.length));
    }
  });

  testWidgets('section, display name search, empty result and clear all', (
    tester,
  ) async {
    await mountCapacity(tester, capacityItems(), tab: _background);
    await chooseFilter(tester, 'section', '地点套');
    expect(
      _mountedShips(tester).every((i) => !i.id.startsWith(shipPackPrefix)),
      isTrue,
    );
    await chooseFilter(tester, 'section', '舰船包');
    await chooseFilter(tester, 'ownership', '未拥有');
    await chooseFilter(tester, 'sort', '价格从高到低');
    await tester.enterText(shopKey('filter-search'), '  cArRaCk ');
    await tester.pumpAndSettle();
    expect(find.text('Carrack'), findsOneWidget);
    for (final query in ['弯刀', ' 黑 ']) {
      await tester.enterText(shopKey('filter-search'), query);
      await tester.pumpAndSettle();
      expect(find.text('弯刀 黑'), findsOneWidget);
      for (final item in _mountedShips(tester)) {
        expect(item.owned, isFalse);
        expect(item.id, startsWith('wallpapers.ship.cutlass'));
      }
    }
    await tester.enterText(shopKey('filter-search'), 'wallpapers.ship');
    await tester.pumpAndSettle();
    expect(find.byType(PointsShopBandCard), findsNothing);
    expect(find.text('当前筛选范围内没有匹配此名称的商品。'), findsOneWidget);
    await tester.tap(shopKey('filter-clear'));
    await tester.pumpAndSettle();
    final filters = tester
        .widget<PointsShopFilterBar>(find.byType(PointsShopFilterBar))
        .filters;
    expect(filters.section, BackgroundSection.all);
    expect(filters.ownership, ShopOwnership.all);
    expect(filters.sort, ShopSort.recommended);
    expect(filters.search.text, isEmpty);
    expect(find.byType(PointsShopBandCard), findsWidgets);
    expect(shopKey('filter-clear'), findsNothing);
  });

  testWidgets(
    '100 items build a fraction and focus mounts item 90 outside the cache',
    (tester) async {
      final items = capacityItems();
      final harness = await mountCapacity(tester, items);
      final cards = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('points-card-'),
      );
      expect(cards.evaluate().length, inInclusiveRange(1, 30));
      await tester.tap(shopKey('tab-background'));
      await tester.pumpAndSettle();
      await chooseFilter(tester, 'section', '舰船包');
      expect(_mountedShips(tester).length, inInclusiveRange(1, 24));
      final id = items[89].id;
      expect(shopKey('card-$id'), findsNothing);
      await tester.enterText(shopKey('filter-search'), 'Cutlass');
      await tester.pumpAndSettle();
      harness.focus.value = id;
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(harness.focus.value, isNull);
      expect(shopKey('highlight-$id'), findsOneWidget);
      expect(
        tester
            .getRect(shopKey('shop-shelves'))
            .contains(tester.getCenter(shopKey('card-$id'))),
        isTrue,
      );
      expect(shopKey('shop-detail'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

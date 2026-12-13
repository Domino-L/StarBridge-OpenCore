import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_buy.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_grid.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

PointsCatalogItem _bubble(String id, {int price = 3500, int? regular}) =>
    PointsCatalogItem(
      id: id,
      kind: PointsItemKind.chatBubble,
      price: price,
      regularPrice: regular,
      pricePeriod: regular == null ? null : 'testPeriod',
      motion: 'static',
    );

/// Live-like shelf: three visors, the showcase slot, ten bubbles with a long
/// name and discount tags, no 小件 and no paid celebration.
final _catalog = PointsCatalog(
  quality: const {'steel': 250},
  milestones: const {},
  bundles: const {
    'verdict': ['visor.verdict-v2', 'bubble.verdict'],
  },
  items: [
    g1,
    verdict,
    nightshade,
    const PointsCatalogItem(
      id: 'visor.nightfall-signal',
      kind: PointsItemKind.visor,
      price: 11000,
    ),
    showcase,
    _bubble('bubble.verdict', price: 5000),
    _bubble('bubble.nightshade', price: 5000),
    _bubble('bubble.carbon', price: 2000, regular: 3500),
    _bubble('bubble.layout-review-an-extremely-long-experimental-name'),
    _bubble('bubble.contour'),
    _bubble('bubble.contour-jade'),
    _bubble('bubble.contour-titanium'),
    _bubble('bubble.nebula', price: 2000, regular: 5000),
    _bubble('bubble.aurora', price: 5000),
    _bubble('bubble.nightfall-signal', price: 5000),
  ],
);

Future<void> _mount(WidgetTester tester, Size window) async {
  size(tester, window);
  final port = FakePointsShopPort()
    ..catalogRead = PointsReadOk(_catalog)
    ..ownedRead = const PointsReadOk([]);
  final controller = PointsShopController(port);
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    controller.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: false),
      child: scopedApp(
        Scaffold(
          body: PointsScope(
            balance: balance,
            focus: focus,
            child: PointsShopPage(controller: controller, onUse: (_, _, _) {}),
          ),
        ),
        InteractionSuite.standard,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Rect _card(WidgetTester tester, String id) =>
    tester.getRect(find.byKey(ValueKey('points-card-$id')));

Rect _price(WidgetTester tester, String id) => tester.getRect(
  find
      .descendant(
        of: find.byKey(ValueKey('points-card-$id')),
        matching: find.byType(PointsBuyButton),
      )
      .first,
);

void main() {
  group('D489 column count follows the item count', () {
    int columns(int count, double width, double min, int max) =>
        PointsShopGrid.columnsFor(
          count: count,
          width: width,
          minWidth: min,
          maxColumns: max,
          gap: 24,
        );

    test('nine bubbles fill three rows of three, not 4 + 4 + 1', () {
      expect(columns(9, 1214, 250, 4), 3);
    });
    test('three cards share one row when they fit', () {
      expect(columns(3, 1214, 340, 3), 3);
      expect(columns(3, 860, 340, 3), 2);
    });
    test('never more columns than items, never fewer than one', () {
      expect(columns(2, 1214, 250, 4), 2);
      expect(columns(1, 200, 250, 4), 1);
      expect(columns(0, 1214, 250, 4), 1);
    });
  });

  for (final window in [const Size(1600, 1400), const Size(900, 1800)]) {
    testWithShowcaseArt('D489 rows line up at ${window.width.toInt()} wide', (
      tester,
    ) async {
      await _mount(tester, window);
      final shelf = tester.getRect(
        find.byKey(const ValueKey('points-shop-shelves')),
      );

      // Bubble rows: same top means same row; every card in it has the same
      // bottom edge and the price sits on that edge.
      final bubbles = [
        for (final item in _catalog.items)
          if (item.kind == PointsItemKind.chatBubble) item.id,
      ];
      final rows = <double, List<String>>{};
      for (final id in bubbles) {
        if (find.byKey(ValueKey('points-card-$id')).hitTestable().evaluate()
            case []) {
          await tester.ensureVisible(find.byKey(ValueKey('points-card-$id')));
          await tester.pumpAndSettle();
        }
      }
      for (final id in bubbles) {
        rows.putIfAbsent(_card(tester, id).top, () => []).add(id);
      }
      expect(rows.length, greaterThan(1));
      for (final row in rows.values) {
        final bottoms = {for (final id in row) _card(tester, id).bottom};
        expect(bottoms, hasLength(1), reason: 'row $row');
        final prices = {
          for (final id in row) _price(tester, id).bottom.roundToDouble(),
        };
        expect(prices, hasLength(1), reason: 'prices in $row');
      }
      // The last row is filled edge to edge.
      final last = rows.values.last;
      expect(
        _card(tester, last.last).right,
        moreOrLessEquals(shelf.right, epsilon: 1),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWithShowcaseArt('D489 one 即将上架 strip; 小件 only under its own tab', (tester) async {
    await _mount(tester, const Size(1600, 1400));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('points-coming-soon')),
      300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('points-shop-shelves')),
        matching: find.byType(Scrollable),
      ),
    );
    final strip = find.byKey(const ValueKey('points-coming-soon'));
    expect(strip, findsOneWidget);
    expect(
      find.descendant(of: strip, matching: find.textContaining('小件')),
      findsNothing,
    );

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('points-tab-small')),
      -300,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('points-shop-shelves')),
        matching: find.byType(Scrollable),
      ),
    );
    // The empty tab stays, greyed, saying 即将上架 instead of a 0.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('points-tab-small')),
        matching: find.textContaining('即将上架'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('points-tab-small')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('points-coming-soon')),
        matching: find.textContaining('小件'),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });
}

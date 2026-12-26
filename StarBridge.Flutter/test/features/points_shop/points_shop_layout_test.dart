import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_band_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_grid.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size, loadFonts;
import 'points_shop_capacity_fixture.dart';
import 'points_shop_layout_fixture.dart';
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
        matching: find.byType(PointsPriceLine),
      )
      .first,
);

void main() {
  group('D1210 Windows card names', () {
    setUpAll(loadFonts);
    for (final width in [1280, 1920, 2560]) {
      for (final kind in [
        PointsItemKind.chatBubble,
        PointsItemKind.background,
        PointsItemKind.visor,
      ]) {
        testWidgets('${kind.name} at $width', (tester) async {
          final items = layoutItems.where((item) => item.kind == kind).toList();
          await mountCapacity(
            tester,
            items,
            tab: kind,
            window: Size(width.toDouble(), width == 2560 ? 1440 : 1080),
          );
          if (kind == PointsItemKind.visor) {
            final cards = items.map((item) => _card(tester, item.id)).toList();
            expect(cards, hasLength(3));
            for (final card in cards) {
              expect(card.top, closeTo(cards.first.top, .01));
              expect(card.width, lessThanOrEqualTo(360.01));
            }
          }
          final scroll = tester
              .widget<CustomScrollView>(shopKey('shop-shelves'))
              .controller!;
          final checked = <String>{};
          Rect painted(RenderBox box) => MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          );
          while (true) {
            for (final card in tester.widgetList<PointsShopBandCard>(
              find.byType(PointsShopBandCard),
            )) {
              final id = card.item.id;
              final tile = shopKey('card-$id');
              final title = find.descendant(
                of: tile,
                matching: find.text(card.name),
              );
              final paragraph = tester.renderObject<RenderParagraph>(title);
              final bounds = painted(paragraph);
              final price = painted(
                tester.renderObject<RenderBox>(
                  find.descendant(
                    of: tile,
                    matching: find.byType(PointsPriceLine),
                  ),
                ),
              );
              expect(card.name, isNotEmpty, reason: id);
              expect(paragraph.didExceedMaxLines, isFalse, reason: id);
              expect(bounds.width, greaterThan(0), reason: id);
              expect(_card(tester, id).intersect(bounds), bounds, reason: id);
              expect(bounds.right, lessThanOrEqualTo(price.left), reason: id);
              checked.add(id);
            }
            final position = scroll.position;
            if (position.extentAfter <= 0) break;
            scroll.jumpTo(
              (position.pixels + position.viewportDimension * .7).clamp(
                0.0,
                position.maxScrollExtent,
              ),
            );
            await tester.pumpAndSettle();
          }
          expect(checked, unorderedEquals(items.map((item) => item.id)));
          expect(tester.takeException(), isNull);
        }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
      }
    }
  });

  test('D1210 column thresholds and wide layouts', () {
    for (final (kind, min, wide) in [
      (PointsItemKind.visor, 320, 6),
      (PointsItemKind.chatBubble, 220, 9),
      (PointsItemKind.background, 280, 7),
      (PointsItemKind.slot, 280, 7),
    ]) {
      expect(PointsShopGrid.columnsFor(kind, min * 2 + 13.0, 14), 1);
      expect(PointsShopGrid.columnsFor(kind, min * 2 + 14.0, 14), 2);
      expect(PointsShopGrid.columnsFor(kind, 2200, 14), wide);
    }
  });

  for (final window in [const Size(1600, 1400), const Size(900, 1800)]) {
    testWithShowcaseArt('D489 rows line up at ${window.width.toInt()} wide', (
      tester,
    ) async {
      await _mount(tester, window);
      await tester.tap(find.byKey(const ValueKey('points-tab-chatBubble')));
      await tester.pumpAndSettle();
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
          for (final id in row) _price(tester, id).center.dy.roundToDouble(),
        };
        expect(prices, hasLength(1), reason: 'prices in $row');
      }
      final last = rows.values.last;
      expect(
        _card(tester, last.last).right,
        lessThanOrEqualTo(shelf.right + 1),
      );
      expect(
        _card(tester, last.first).width,
        closeTo(_card(tester, rows.values.first.first).width, .01),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWithShowcaseArt('empty small category stays hidden', (tester) async {
    await _mount(tester, const Size(1600, 1400));
    expect(find.byKey(const ValueKey('points-tab-small')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

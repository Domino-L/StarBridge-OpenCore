import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_background_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import 'points_shop_capacity_fixture.dart';
import 'points_shop_live_catalog.dart';

void main() {
  late PointsCatalog catalog;
  setUp(() async => catalog = await readBridgeCatalog(liveCatalogReply()));

  test('every live background set has pictures, a condition and ownership', () {
    final sets = catalog.items
        .where((item) => item.kind == PointsItemKind.background)
        .toList();
    expect(sets, hasLength(40));
    for (final item in sets) {
      expect(item.wallpapers, isNotEmpty, reason: item.id);
      expect(item.discountCondition, isNotNull, reason: item.id);
      expect(item.owned, isNotNull, reason: item.id);
    }
  });

  testWidgets('the shop shows them on the card and in the detail', (
    tester,
  ) async {
    final items = [
      for (final id in ['new-babbage', 'orison', 'area18'])
        catalog.items.singleWhere((item) => item.id == 'wallpapers.$id'),
    ];
    await mountCapacity(tester, items, tab: PointsItemKind.background);
    Finder onCard(String id, Finder matching) =>
        find.descendant(of: shopKey('card-wallpapers.$id'), matching: matching);

    for (final item in items) {
      final covers = tester.widgetList<Image>(
        onCard(
          item.id.substring('wallpapers.'.length),
          find.descendant(
            of: find.byType(PointsBackgroundArt),
            matching: find.byWidgetPredicate(
              (widget) => widget is Image && widget.image is ResizeImage,
            ),
          ),
        ),
      );
      expect(
        // A checkout without the private thumbnails also builds fallbacks.
        {
          for (final image in covers)
            if ((image.image as ResizeImage).imageProvider
                case AssetImage(:final assetName)
                when assetName.contains('/thumbs/'))
              assetName,
        },
        {
          for (final id in item.wallpapers.take(3))
            'assets/profile-wallpapers/thumbs/$id.jpg',
        },
        reason: item.id,
      );
    }
    expect(onCard('orison', find.text('−30%')), findsOneWidget);
    expect(onCard('orison', find.text('1,400')), findsOneWidget);
    expect(onCard('area18', find.text('已拥有')), findsOneWidget);

    await tester.tap(shopKey('card-wallpapers.new-babbage'));
    await tester.pumpAndSettle();
    final detail = shopKey('shop-detail');
    for (final text in ['16 张', '到过新巴贝奇享 7 折']) {
      expect(
        find.descendant(of: detail, matching: find.textContaining(text)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: detail, matching: shopKey('wallpaper-w04')),
      findsOneWidget,
    );
    await tester.tap(shopKey('redeem-cancel'));
    await tester.pumpAndSettle();
    // Only a met condition says this instead of naming the condition.
    await tester.tap(shopKey('card-wallpapers.orison'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: detail, matching: find.text('折后价')),
      findsOneWidget,
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_details.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_publish.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';

import 'marketplace_slice4_test.dart' show ListingsFixture, preview;

void main() {
  testWidgets('unavailable own trading hours offer profile settings without claiming unset', (tester) async {
    final c = MarketplaceListingsController(ListingsFixture());
    var opened = false;
    await tester.pumpWidget(preview(ListingPublishDialog(
      c, ListingDraft(item: {'id': 1, 'name': 'Fixture'}), initialStep: 2,
      editProfile: () => opened = true,
    ), AppearanceMode.dark));
    await tester.pumpAndSettle();
    expect(find.text('请到 SCM 查看或设置交易时段'), findsOneWidget);
    expect(find.text('未设置'), findsNothing);
    await tester.ensureVisible(find.text('设置交易时段'));
    await tester.tap(find.text('设置交易时段'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
  test('grouped prices use the same parser for validation and submission', () {
    final draft = ListingDraft(
      item: {'id': 1},
      location: '1',
      price: '1,250,000',
    );
    expect(draft.validation, isNull);
    expect(draft.amount, 1250000);
    expect(draft.toInput()['price'], 1250000);
    for (final value in ['1,2', ',100', 'NaN', 'Infinity']) {
      draft.price = value;
      expect(draft.amount, isNull);
      expect(draft.validation, isNotNull);
    }
  });

  testWidgets('price step preserves quality and editable bounded quantity', (
    tester,
  ) async {
    final c = MarketplaceListingsController(ListingsFixture());
    final draft = ListingDraft(
      item: {'id': 1, 'name': 'Fixture'},
      quality: '702',
      price: '1,250,000',
    );
    await tester.pumpWidget(
      preview(
        ListingPublishDialog(c, draft, initialStep: 2),
        AppearanceMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MarketQualityBadge), findsOneWidget);
    final minus = tester.widget<IconButton>(
      find.byKey(const Key('market-publish-qty-dec')),
    );
    expect(minus.onPressed, isNull);
    await tester.tap(find.byKey(const Key('market-publish-qty-inc')));
    await tester.pump();
    expect(draft.quantity, '2');
    await tester.enterText(
      find.byKey(const ValueKey('publish-quantity')),
      '999999',
    );
    await tester.pump();
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('market-publish-qty-inc')))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('manifest barter confirmation identifies list and quantity', (
    tester,
  ) async {
    final c = MarketplaceListingsController(ListingsFixture())
      ..manifests = [
        {'id': 9, 'name': 'Fixture manifest'},
      ];
    final draft = ListingDraft(
      manifestId: 9,
      side: 'barter',
      quantity: '5',
      wanted: 'Wanted fixture',
      visible: false,
    );
    await tester.pumpWidget(
      preview(
        ListingPublishDialog(c, draft, initialStep: 3),
        AppearanceMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fixture manifest'), findsOneWidget);
    // A barter's quantity is how many trades are open (LS9 wording).
    expect(find.text('可以交易几次'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.text('发布后先不上架，可在“我的挂单”中上架。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('buy confirmation describes seller response and approval', (
    tester,
  ) async {
    final c = MarketplaceListingsController(ListingsFixture());
    final draft = ListingDraft(
      item: {'id': 1, 'name': 'Fixture'},
      side: 'buy',
      price: '10',
    );
    await tester.pumpWidget(
      preview(
        ListingPublishDialog(c, draft, initialStep: 3),
        AppearanceMode.light,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('发布后会出现在市场里，卖家响应后你会在“待我处理”里确认是否同意。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  // User 11-22: the review values form one left-aligned column, whatever
  // the label length (类型 vs 单价 × 数量 vs 交易时段).
  for (final side in ['sell', 'barter']) {
    testWidgets('confirmation values share one left edge ($side)', (
      tester,
    ) async {
      final c = MarketplaceListingsController(ListingsFixture());
      final draft = ListingDraft(
        item: {'id': 1, 'name': 'Fixture'},
        side: side,
        price: '100,000',
        wanted: 'Wanted fixture',
      );
      await tester.pumpWidget(
        preview(
          ListingPublishDialog(c, draft, initialStep: 3),
          AppearanceMode.dark,
        ),
      );
      await tester.pumpAndSettle();
      final values = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<(String, int)> &&
            (w.key! as ValueKey<(String, int)>).value.$1 ==
                'listing-confirm-value',
      );
      expect(values.evaluate().length, greaterThanOrEqualTo(6));
      final lefts = {
        for (final e in values.evaluate())
          tester.getTopLeft(find.byWidget(e.widget)).dx,
      };
      expect(lefts, hasLength(1), reason: 'every value starts at the same x');
      for (final e in values.evaluate()) {
        expect((e.widget as Text).textAlign, TextAlign.left);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }

  // SCM may be unable to take a quality right now; the message then tells the member to remove it.
  testWidgets('a quality can always be removed before publishing', (tester) async {
    final c = MarketplaceListingsController(ListingsFixture())
      ..items = [
        {'id': 1, 'name': 'Fixture ore', 'hasQuality': true},
        {'id': 2, 'name': 'Fixture helmet', 'hasQuality': false},
      ];
    final draft = ListingDraft(item: c.items.first, quality: '702', location: '1', price: '100');
    await tester.pumpWidget(preview(ListingPublishDialog(c, draft, initialStep: 3), AppearanceMode.dark));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(find.byKey(const Key('market-publish-back')));
      await tester.tap(find.byKey(const Key('market-publish-back')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextFormField), '');
    expect(draft.toInput().containsKey('quality'), isFalse);
    await tester.enterText(find.byType(TextFormField), '702');
    expect(draft.toInput()['quality'], '702');
    await tester.ensureVisible(find.text('Fixture helmet'));
    await tester.tap(find.text('Fixture helmet'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(draft.toInput().containsKey('quality'), isFalse, reason: 'no box is left to remove it with');
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  for (final (multiple, multiplied) in [(true, null), (true, false), (false, null), (true, true)]) {
    testWidgets('LS11 bundle publish hint only when SCM omits a quantity above 1 ($multiple, $multiplied)', (
      tester,
    ) async {
      final c = MarketplaceListingsController(ListingsFixture())
        ..manifests = [
          {'id': 9, 'name': 'Fixture manifest', 'bundlePriceMultiplied': ?multiplied, 'items': [
            {'itemId': 1, 'price': 100000, 'quantity': multiple ? 2 : 1},
            {'itemId': 2, 'price': 50000, 'quantity': 1},
          ]},
        ];
      final draft = ListingDraft(manifestId: 9, side: 'sell', quantity: '1');
      await tester.pumpWidget(
        preview(
          ListingPublishDialog(c, draft, initialStep: 3),
          AppearanceMode.dark,
        ),
      );
      await tester.pumpAndSettle();
      final hint = find.text(
        '清单里有数量大于 1 的物品。发布后 SCM 会按各行价格直接相加显示每套价格，没有乘数量，和这里的合计会不一样。',
      );
      expect(hint, multiple && multiplied != true ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }
}

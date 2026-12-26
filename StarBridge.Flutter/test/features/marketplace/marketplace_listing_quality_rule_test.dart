// SCM's quality rules (2026-12-25): the grades, range and required mark come
// from the server's own profile; the client holds no list of its own.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/bridge_marketplace_listings_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_category_tree.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_duplicate.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_errors.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_publish.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_publish_widgets.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_quality.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_quality_widgets.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_style.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_write_policy.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'marketplace_bridge_trade_test.dart' show Online;
import 'marketplace_listing_copy_test.dart' show localized;
import 'marketplace_slice4_test.dart' show ListingsFixture, preview;

const _rule = {'min': 0, 'max': 1000, 'required': false};
MarketRow _item(int id, String name, MarketRow? rule) =>
    listingPickable({'id': id, 'itemName': name, 'qualityInfo': '{"type":"material"}', 'qualityRule': ?rule});
final _gold = _item(1, 'Fixture gold', {..._rule, 'values': [0, 346, 700]});

ListingDraft _draft(MarketRow item, {String side = 'sell', String quality = ''}) =>
    ListingDraft(item: item, side: side, quality: quality, price: '10', location: '1');

/// An own listing as the Host projects it, for copying.
MarketRow _own(int quality, {MarketRow? rule, bool? hasQuality, String side = 'sell'}) => {
  'id': 'O1', 'itemId': 1, 'name': 'Fixture gold', 'side': side, 'price': 10, 'quantity': 1,
  'location': '1', 'displayType': 1, 'creatorType': side == 'buy' ? 0 : 1,
  'qualityData': '{"type":"material","${side == 'buy' ? 'qualityMin' : 'quality'}":$quality}',
  'qualityRule': ?rule, 'hasQuality': ?hasQuality,
};

void _nothing() {}

class _Refusing extends ListingsFixture {
  _Refusing(this.code);
  final String code;
  @override
  Future<void> write(String op, MarketRow input) async => throw MarketplaceTradeError(code);
}

void main() {
  Future<MarketplaceListingsController> open(WidgetTester tester, ListingDraft draft, {int step = 1}) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = MarketplaceListingsController(ListingsFixture())
      ..items = [_gold, _item(2, 'Fixture copper', {..._rule, 'values': [0, 500]}), _item(3, 'Fixture rice', {..._rule})];
    await tester.pumpWidget(preview(ListingPublishDialog(c, draft, initialStep: step), AppearanceMode.dark));
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder tier(Object value) => find.byKey(ValueKey('publish-quality-$value'));
  bool on(WidgetTester tester, Object value) => tester.widget<StarBridgeChoiceChip>(tier(value)).selected;
  final next = find.byKey(const Key('market-publish-next'));

  test('the draft follows the rule of the item, and an item without one keeps 0 to 1000', () {
    for (final (rule, side, quality, ok) in [
      (null, 'sell', '', true), (null, 'sell', '0', true), (null, 'sell', '922', true), (null, 'sell', '1001', false),
      ({..._rule, 'values': [0, 346]}, 'sell', '', true), ({..._rule, 'values': [0, 346]}, 'sell', '0', true),
      ({..._rule, 'values': [0, 346]}, 'sell', '922', false), ({..._rule, 'values': [0, 346]}, 'buy', '922', false),
      ({..._rule, 'values': [0, 346]}, 'buy', '346', true),
      ({..._rule, 'min': 200, 'max': 800}, 'sell', '199', false), ({..._rule, 'min': 200, 'max': 800}, 'buy', '801', false),
      ({..._rule, 'min': 200, 'max': 800}, 'sell', '200', true),
      ({..._rule, 'fixed': 500}, 'sell', '499', false), ({..._rule, 'fixed': 500}, 'sell', '500', true),
      ({..._rule, 'fixed': 500}, 'buy', '499', true), ({..._rule, 'fixed': 500}, 'buy', '501', false),
      ({..._rule, 'required': true}, 'sell', '', false), ({..._rule, 'required': true}, 'buy', '', false),
      ({..._rule, 'required': true}, 'sell', '0', true),
    ]) {
      expect(_draft(_item(1, 'x', rule), side: side, quality: quality).validation, ok ? isNull : isNotNull,
          reason: '$rule $side "$quality"');
    }
    expect(_draft(_gold, quality: '0').toInput()['quality'], '0');
    expect(_draft(_gold).toInput().containsKey('quality'), isFalse);
    expect(_draft({..._gold, 'tradable': false}).validation, isNotNull);
    final swap = _draft(_gold, side: 'barter')..wanted = '2'
      ..wantedItem = _item(2, 'y', {..._rule, 'required': true});
    expect(swap.validation, contains('SCM'), reason: 'the wizard has no box for the wanted quality');
  });

  testWidgets('grades are picked from the server list, none by default', (tester) async {
    final draft = _draft(_gold);
    final c = await open(tester, draft);
    expect(find.byType(TextFormField), findsNothing);
    expect([on(tester, 'none'), on(tester, 0), on(tester, 346), on(tester, 700)], [true, false, false, false]);
    await tap(tester, tier(0));
    expect((draft.quality, on(tester, 0), on(tester, 'none')), ('0', true, false));
    await tap(tester, tier('none'));
    expect(draft.toInput().containsKey('quality'), isFalse);
    await tap(tester, tier(700));
    await tap(tester, find.text('Fixture gold').first);
    expect(draft.quality, '700', reason: 'the same item keeps its grade');
    await tap(tester, find.text('Fixture copper'));
    expect((draft.quality, on(tester, 'none')), ('', true));
    expect(tier(700), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('a range is stated, and a wrong value stops at this step', (tester) async {
    final draft = _draft(_item(1, 'Fixture rice', {..._rule, 'min': 200, 'max': 800, 'required': true}));
    final c = await open(tester, draft);
    expect(find.textContaining('200～800'), findsOneWidget);
    expect(find.text('这件物品必须填写品质'), findsOneWidget);
    await tap(tester, next);
    expect(find.text('这件物品必须填写品质'), findsNWidgets(2), reason: 'said before anything is submitted');
    await tester.enterText(find.byType(TextFormField), '900');
    await tap(tester, next);
    expect(find.text('品质不在这件物品能填的范围内，请重新填写'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '200');
    await tap(tester, next);
    expect(find.text('交易地点'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  testWidgets('a copied quality that is no grade any more must be chosen again', (tester) async {
    final draft = await duplicateListing(_own(922, rule: {..._rule, 'values': [0, 346, 700]}, hasQuality: true), null);
    expect((draft.quality, draft.startStep), ('', 1));
    final c = await open(tester, draft, step: draft.startStep);
    expect(find.textContaining('922'), findsOneWidget);
    expect([on(tester, 'none'), on(tester, 700)], [false, false]);
    await tap(tester, next);
    expect(find.text('请重新选择品质'), findsOneWidget);
    expect(find.text('交易地点'), findsNothing);
    await tap(tester, tier('none'));
    expect(find.textContaining('922'), findsNothing);
    await tap(tester, next);
    expect(find.text('交易地点'), findsOneWidget);
    expect(draft.toInput().containsKey('quality'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });

  // 900 x 620 is the smallest window the runner allows.
  for (final size in const [Size(900, 620), Size(1280, 720)]) {
    for (final scale in [1.0, 2.0]) {
      for (final locale in const [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en')]) {
        final where = '${size.width.toInt()}x${size.height.toInt()} text $scale $locale';
        Future<void> show(WidgetTester tester, MarketplaceListingsController c, ListingDraft draft, int step) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(localized(ListingPublishDialog(c, draft, initialStep: step), locale));
          await tester.pumpAndSettle();
          expect(next.hitTestable(), findsOneWidget, reason: where);
        }

        testWidgets('a stale quality leaves the buttons in reach, $where', (tester) async {
          final draft = await duplicateListing(_own(922, rule: {..._rule, 'values': [0, 346, 700]}, hasQuality: true), null);
          final c = MarketplaceListingsController(ListingsFixture())..items = [_gold];
          await show(tester, c, draft, 1);
          await tester.tap(next);
          await tester.pumpAndSettle();
          expect(find.byType(TradeNoticeBox).hitTestable(), findsOneWidget);
          expect(next.hitTestable(), findsOneWidget);
          await tester.pumpWidget(const SizedBox.shrink());
          c.dispose();
        });

        testWidgets('each refusal is in view beside the buttons, $where', (tester) async {
          for (final code in marketQualityRejections) {
            final c = MarketplaceListingsController(_Refusing(code))..items = [_gold];
            await show(tester, c, _draft(_gold, quality: '700'), 3);
            await tester.tap(next);
            await tester.pumpAndSettle();
            final text = listingErrors[code]![locale.languageCode == 'en' ? 2 : locale.countryCode == 'TW' ? 1 : 0];
            expect(find.text(text).hitTestable(), findsOneWidget, reason: code);
            expect(next.hitTestable(), findsOneWidget, reason: code);
            await tester.pumpWidget(const SizedBox.shrink());
            c.dispose();
          }
        });
      }
    }
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('the choices come into view only when a quality is asked for, smallest window text $scale', (tester) async {
      Future<MarketplaceListingsController> show(ListingDraft draft) async {
        tester.view.physicalSize = const Size(900, 620);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final c = MarketplaceListingsController(ListingsFixture())..items = [_gold];
        await tester.pumpWidget(localized(ListingPublishDialog(c, draft, initialStep: 1), const Locale('zh', 'CN')));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        return c;
      }

      ScrollPosition position() => tester.state<ScrollableState>(find.descendant(
          of: find.byType(SingleChildScrollView).first, matching: find.byType(Scrollable)).first).position;

      // Nothing is asked of the member: the step opens, and stays, where they put it.
      final plain = await show(_draft(_gold));
      expect(position().pixels, 0);
      expect(position().maxScrollExtent, greaterThan(0));
      position().jumpTo(20);
      plain.notifyListeners();
      await tester.pumpAndSettle();
      expect(position().pixels, 20);
      await tester.pumpWidget(const SizedBox.shrink());
      plain.dispose();

      final draft = await duplicateListing(_own(922, rule: {..._rule, 'values': [0, 346, 700]}, hasQuality: true), null);
      final c = await show(draft);
      expect(tier('none').hitTestable(), findsOneWidget, reason: 'a stale quality is asked for at once');
      expect(find.textContaining('922').hitTestable(), findsOneWidget);
      position().jumpTo(0);
      await tester.pumpAndSettle();
      expect(position().pixels, 0, reason: 'the member may scroll away');
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(tier('none').hitTestable(), findsOneWidget, reason: 'asked for again');
      expect(find.text('请重新选择品质').hitTestable(), findsOneWidget);
      await tester.tap(tier('none'));
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('交易地点'), findsOneWidget);

      // Large text is not cut in the step dots or the category rows.
      await tester.pumpWidget(localized(const Column(children: [
        ListingWizardSteps(1),
        MarketCategoryTreeRow(name: '全部物品', id: 0, selected: true, onTap: _nothing),
      ]), const Locale('zh', 'CN')));
      await tester.pumpAndSettle();
      for (final text in ['3', '全部物品']) {
        final box = tester.renderObject<RenderBox>(find.text(text));
        expect(box.size.height, greaterThanOrEqualTo(box.getMinIntrinsicHeight(double.infinity)), reason: text);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }

  test('copying keeps what still fits, zero included', () async {
    for (final (rule, quality) in [({..._rule, 'values': [0, 346]}, 0), ({..._rule}, 922), (null, 922), (null, 0)]) {
      for (final side in ['sell', 'buy']) {
        final draft = await duplicateListing(_own(quality, rule: rule, side: side), null);
        expect((draft.quality, draft.startStep, draft.validation), ('$quality', 2, null), reason: '$rule $side');
      }
    }
    final gone = await duplicateListing(_own(500, hasQuality: false), null);
    expect((gone.quality, gone.startStep), ('', 2));
    expect(gone.startNotice, isNotNull, reason: 'a dropped quality is said');
  });

  testWidgets('zero is compared inside its own tier', (tester) async {
    await tester.pumpWidget(preview(Builder(builder: (context) => marketTierPriceDelta(context,
        tiers: MarketQualityTiers.from({'hasQuality': true, 'complete': true, 'tiers': [
          {'key': 'inferior', 'lowest': 100, 'quality': 10, 'count': 1}]}),
        price: 150, quality: 0)!), AppearanceMode.dark));
    await tester.pumpAndSettle();
    expect(find.text('比同档最低高 50（+50.0%）'), findsOneWidget);
    expect(find.textContaining('Infinity'), findsNothing);
  });

  test('only the item picker asks for tradable items', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1)
      ..acceptHostCapabilities(['marketplace.read']);
    final sent = <Object?>[];
    final subscription = pair.host.incoming.listen((request) {
      if (request.name == 'marketplace.read') sent.add((request.payload['operation'], '${request.payload['options']}'));
      unawaited(pair.host.send(BridgeEnvelope(
        protocolVersion: 1, messageType: 'response', name: request.name, correlationId: request.correlationId,
        sessionGeneration: 1, status: 'ok',
        accountContext: const BridgeAccountContext(environment: 'test', authority: 'scm-test', subject: 'fixture'),
        payload: request.name == 'account.getCurrent'
            ? {'schemaVersion': 1, 'state': 'signedIn'}
            : {'schemaVersion': 1, 'readAt': '2026-12-25T00:00:00Z', 'data': {'rows': <Object>[]}},
      )));
    });
    final mode = Online();
    final market = BridgeMarketplacePort(session, mode);
    try {
      await BridgeMarketplaceListingsPort(market).searchItems('gold');
      await BridgeMarketplaceListingsPort(market).readSection(ListingReadSection.items);
      await market.read('search', keyword: 'gold');
      expect(sent, [('search', '{scope: TRADABLE}'), ('search', '{scope: TRADABLE}'), ('search', 'null')]);
    } finally {
      market.dispose();
      mode.dispose();
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    }
  });

  test('every refusal about quality is definite and explained in three languages', () {
    for (final code in ['listing_not_tradable', 'listing_quality_invalid', 'listing_quality_warehouse', 'listing_quality_locked']) {
      expect(listingDefiniteRejection('marketplace.$code'), isTrue, reason: code);
      expect(marketUncertainTradeFailure('marketplace.$code'), isFalse, reason: code);
      expect(listingErrors['marketplace.$code'], hasLength(3), reason: code);
      expect(tradeError(MarketplaceTradeError('marketplace.$code'), writing: true), isNot(contains('没有收到结果')));
    }
  });
}

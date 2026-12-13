import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

import 'package:starbridge_flutter/features/marketplace/marketplace_banner.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_profile.dart';

import 'marketplace_slice4_test.dart' show ListingsFixture;
import 'marketplace_trade_profile_test.dart' show ProfilePort, fixtureProfile;

Widget _app(
  Widget child, [
  InteractionSuite suite = InteractionSuite.standard,
]) => scopedApp(Scaffold(body: child), suite);
Finder _key(String key) => find.byKey(Key(key));
Finder _select(Object? id) => find.ancestor(
  of: find.byKey(ValueKey<(String, Object?)>(('market-listing-select', id))),
  matching: find.byType(StarBridgeCheckboxTile),
);

class _BatchPort extends ListingsFixture {
  final gate = Completer<void>();
  @override
  Future<void> write(String operation, MarketRow input) async {
    await gate.future;
    if (operation != 'visibility') return super.write(operation, input);
    // This geometry case completes successfully. ListingsFixture deliberately
    // rejects its second row, which adds an error notice above the batch bar.
    calls.add('$operation:${input['id']}');
    rows.firstWhere((row) => row['id'] == input['id'])['visible'] =
        input['visible'];
  }
}

void main() {
  testWidgets(
    '1 cached hall refresh displays its busy reason without shifting settings',
    (tester) async {
      size(tester, const Size(1440, 1000));
      final c = MarketplaceController(ProfilePort())
        ..tradeProfile = fixtureProfile();
      addTearDown(c.dispose);
      Widget page(VoidCallback? refresh) => _app(
        MarketHallHead(c, search: const SizedBox.shrink(), onRefresh: refresh),
      );
      await tester.pumpWidget(page(() {}));
      await tester.pumpAndSettle();
      final settings = tester.getRect(_key('market-display-settings'));
      await tester.pumpWidget(page(null));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(MarketHallHead));
      expect(find.text(marketText(context, 'refreshing')), findsOneWidget);
      expect(tester.getRect(_key('market-display-settings')), settings);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final suite in InteractionSuite.values) {
    testWidgets(
      '2 ${suite.name}: multi-select explains copy and pending batch shows progress',
      (tester) async {
        size(tester, const Size(1440, 1000));
        final port = _BatchPort();
        final c = MarketplaceListingsController(port);
        addTearDown(c.dispose);
        await tester.pumpWidget(_app(MarketplaceListingsPage(c), suite));
        await tester.pumpAndSettle();
        await tester.tap(_select(port.rows[0]['id']));
        await tester.pumpAndSettle();
        expect(find.text('仅可复制一条'), findsNothing);
        expect(
          tester
              .widget<StarBridgeCheckboxTile>(_select(port.rows[0]['id']))
              .value,
          isTrue,
        );
        final clearRect = tester.getRect(
          _key('market-listings-clear-selection'),
        );
        final allRect = tester.getRect(_key('market-listings-select-all'));
        final batch = ['上架', '下架', '复制为新挂单'];
        Finder action(String text) => find.ancestor(
          of: find.text(text),
          matching: find.byType(StarBridgeActionButton),
        );
        final rects = {
          for (final text in batch) text: tester.getRect(action(text)),
        };
        await tester.tap(_select(port.rows[1]['id']));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<StarBridgeCheckboxTile>(_select(port.rows[1]['id']))
              .value,
          isTrue,
        );
        expect(find.text('仅可复制一条'), findsOneWidget);
        expect(
          tester.getRect(_key('market-listings-clear-selection')),
          clearRect,
        );
        expect(tester.getRect(_key('market-listings-select-all')), allRect);
        for (final text in batch) {
          expect(tester.getRect(action(text)), rects[text]);
        }
        final copy = find.ancestor(
          of: find.text('复制为新挂单'),
          matching: find.byType(StarBridgeActionButton),
        );
        expect(tester.widget<StarBridgeActionButton>(copy).onActivate, isNull);
        final pending = c.setVisibility(c.rows.take(2).toList(), false);
        await tester.pump();
        final context = tester.element(find.byType(MarketplaceListingsPage));
        expect(
          find.text(listingText(context, 'batchProcessing')),
          findsOneWidget,
        );
        expect(
          tester.getRect(_key('market-listings-clear-selection')),
          clearRect,
        );
        expect(tester.getRect(_key('market-listings-select-all')), allRect);
        for (final text in batch) {
          expect(tester.getRect(action(text)), rects[text]);
        }
        expect(c.pending, isTrue);
        for (final text in batch) {
          expect(
            tester.widget<StarBridgeActionButton>(action(text)).onActivate,
            isNull,
          );
        }
        port.gate.complete();
        final results = await pending;
        await tester.pumpAndSettle();
        expect(results, hasLength(2));
        expect(results.every((row) => row['success'] == true), isTrue);
        expect(port.calls, [
          for (final row in port.rows.take(2)) 'visibility:${row['id']}',
        ]);
        expect(c.rows.take(2).every((row) => row['visible'] == false), isTrue);
        expect(c.error, isNull);
        expect(c.uncertainWrites, isEmpty);
        expect(c.pending, isFalse);
        expect(
          find.text(listingText(context, 'batchProcessing')),
          findsNothing,
        );
        for (final text in batch) {
          expect(tester.getRect(action(text)), rects[text]);
        }
        expect(
          tester.getRect(_key('market-listings-clear-selection')),
          clearRect,
        );
        expect(tester.getRect(_key('market-listings-select-all')), allRect);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    '3 ongoing trade explains disabled listing deletion next to delete',
    (tester) async {
      size(tester, const Size(1280, 900));
      final port = ListingsFixture()
        ..rows.first['hasOngoingTransactions'] = true;
      final c = MarketplaceListingsController(port);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(MarketplaceListingsPage(c)));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          ValueKey<(String, Object?)>((
            'market-listing-edit',
            port.rows.first['id'],
          )),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('交易进行中，不能删除'), findsOneWidget);
      final button = find.descendant(
        of: _key('market-listing-delete'),
        matching: find.byType(StarBridgeActionButton),
      );
      expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNull);
      expect(
        tester.getRect(find.text('交易进行中，不能删除')).left,
        greaterThanOrEqualTo(
          tester.getRect(_key('market-listing-delete')).right,
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    '12 changed account asks to reopen trading profile beside disabled actions',
    (tester) async {
      size(tester, const Size(1280, 1000));
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        _app(
          ValueListenableBuilder<bool>(
            valueListenable: current,
            builder: (_, value, child) => TradeProfileForm(
              read: () async => fixtureProfile(),
              zones: () async => [
                {'id': 1, 'label': 'UTC', 'offsetMinutes': 0},
              ],
              current: () => current.value,
              write: (_) async => {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rect = tester.getRect(_key('market-trade-profile-save'));
      current.value = false;
      await tester.pumpAndSettle();
      expect(find.text('请重新打开交易资料'), findsOneWidget);
      for (final key in [
        'market-trade-profile-save',
        'market-trade-profile-reload',
      ]) {
        final button = find.descendant(
          of: _key(key),
          matching: find.byType(StarBridgeActionButton),
        );
        expect(
          tester.widget<StarBridgeActionButton>(button).onActivate,
          isNull,
        );
      }
      expect(tester.getRect(_key('market-trade-profile-save')), rect);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

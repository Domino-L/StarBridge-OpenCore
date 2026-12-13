import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../friends/social_layout_test.dart' show size;

import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';

import 'marketplace_trade_confirm_icons_motion_test.dart' show surface;
import 'marketplace_confirm_location_fixture.dart' show chooseConfirmLocation;
import 'marketplace_trades_test.dart' show TradesPort;

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets(
      '4 ${suite.name}: invalid freight explains the disabled send at the action area',
      (tester) async {
        size(tester, const Size(900, 1000));
        final port = TradesPort();
        final c = MarketplaceController(port);
        final trigger = FocusNode();
        addTearDown(c.dispose);
        addTearDown(trigger.dispose);
        await tester.pumpWidget(surface(c, suite, trigger));
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开确认'));
        await tester.pumpAndSettle();
        await chooseConfirmLocation(tester);
        final send = find.byKey(const Key('market-confirm-submit'));
        final rect = tester.getRect(send);
        final controls = [
          'market-confirm-close',
          'market-confirm-quantity-add',
          'market-confirm-quantity-remove',
          'market-confirm-delivery',
          'market-confirm-cancel',
          'market-confirm-details',
        ];
        final rects = {
          for (final key in controls) key: tester.getRect(find.byKey(Key(key))),
        };
        // One reserved feedback row: 10px padding + 40px text in this fixture.
        expect(
          tester
              .getSize(find.byKey(const Key('market-confirm-disabled-reason')))
              .height,
          50,
        );
        final button = find.descendant(
          of: send,
          matching: find.byType(StarBridgeActionButton),
        );
        for (final fee in ['-1', 'NaN', '1000000000000001', '']) {
          await tester.enterText(find.byType(TextField), fee);
          await tester.pumpAndSettle();
          final reason = find.text('请输入 0 至 1,000,000,000,000,000 UEC 的运费。');
          expect(reason, findsOneWidget);
          expect(
            tester.widget<StarBridgeActionButton>(button).onActivate,
            isNull,
          );
          expect(tester.getRect(send), rect);
          for (final key in controls) {
            expect(tester.getRect(find.byKey(Key(key))), rects[key]);
          }
          expect(tester.getRect(reason).bottom, lessThanOrEqualTo(rect.top));
          expect(rect.top - tester.getRect(reason).bottom, lessThan(60));
        }
        await tester.enterText(find.byType(TextField), '0');
        await tester.pumpAndSettle();
        expect(
          find.text('请输入 0 至 1,000,000,000,000,000 UEC 的运费。'),
          findsNothing,
        );
        expect(tester.getRect(send), rect);
        for (final key in controls) {
          expect(tester.getRect(find.byKey(Key(key))), rects[key]);
        }
        expect(port.writes, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      '4 ${suite.name}: changed account explains disabled send even with valid freight',
      (tester) async {
        size(tester, const Size(900, 1000));
        final port = TradesPort();
        final c = MarketplaceController(port);
        final trigger = FocusNode();
        addTearDown(c.dispose);
        addTearDown(trigger.dispose);
        await tester.pumpWidget(surface(c, suite, trigger));
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开确认'));
        await tester.pumpAndSettle();
        final keys = [
          'market-confirm-close',
          'market-confirm-quantity-add',
          'market-confirm-quantity-remove',
          'market-confirm-delivery',
          'market-confirm-cancel',
          'market-confirm-details',
          'market-confirm-submit',
        ];
        final rects = {
          for (final key in keys) key: tester.getRect(find.byKey(Key(key))),
        };
        c.contextChanged();
        await tester.pumpAndSettle();
        expect(find.text('账号已切换，请重新打开交易确认。'), findsOneWidget);
        final send = find.byKey(const Key('market-confirm-submit'));
        final button = find.descendant(
          of: send,
          matching: find.byType(StarBridgeActionButton),
        );
        expect(
          tester.widget<StarBridgeActionButton>(button).onActivate,
          isNull,
        );
        for (final key in keys) {
          expect(tester.getRect(find.byKey(Key(key))), rects[key]);
        }
        expect(port.writes, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

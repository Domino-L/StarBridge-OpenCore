import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_profile.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_trade_profile_test.dart' show ProfilePort;

Finder _action(String name) => find.byKey(Key('market-trade-profile-$name'));

ButtonStyleButton _button(WidgetTester tester, String name) =>
    tester.widget<ButtonStyleButton>(
      find.descendant(
        of: _action(name),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      ),
    );

bool _hasListeners(MarketplaceController market) {
  // The final controller cannot be subclassed to expose this lifecycle probe.
  // ignore: invalid_use_of_protected_member
  return market.hasListeners;
}

Widget _entry(MarketplaceController market) => scopedApp(
  Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => editTradeProfile(context, market),
        child: const Text('open-profile'),
      ),
    ),
  ),
  InteractionSuite.standard,
);

Future<void> _open(WidgetTester tester) async {
  // The localization delegate loads asynchronously; wait before tapping.
  await tester.pumpAndSettle();
  await tester.tap(find.text('open-profile'));
  await tester.pumpAndSettle();
  expect(find.byType(TradeProfileForm), findsOneWidget);
}

void main() {
  testWidgets(
    'profile entry reacts to account context changes without field interaction',
    (tester) async {
      size(tester, const Size(1280, 1000));
      final port = ProfilePort();
      final market = MarketplaceController(port);
      addTearDown(market.dispose);
      expect(_hasListeners(market), isFalse);
      await tester.pumpWidget(_entry(market));
      await _open(tester);
      expect(_hasListeners(market), isTrue);
      expect(find.text('请重新打开交易资料'), findsNothing);
      for (final name in ['save', 'reload']) {
        expect(_button(tester, name).onPressed, isNotNull);
      }
      final actions = ['close', 'reload', 'save'];
      final rects = {
        for (final name in actions) name: tester.getRect(_action(name)),
      };
      final formState = tester.state(find.byType(TradeProfileForm));
      final revision = market.contextRevision;

      // marketplace_feature's account/mode listener uses this same path.
      // No parent notifier, field edit, reload or save triggers the rebuild.
      market.contextChanged();
      expect(market.contextRevision, revision + 1);
      await tester.pump();
      expect(find.text('请重新打开交易资料'), findsOneWidget);
      expect(tester.state(find.byType(TradeProfileForm)), same(formState));
      for (final name in ['save', 'reload']) {
        expect(_button(tester, name).onPressed, isNull);
        final action = find.descendant(
          of: _action(name),
          matching: find.byType(StarBridgeActionButton),
        );
        expect(
          tester.widget<StarBridgeActionButton>(action).onActivate,
          isNull,
        );
      }
      for (final name in actions) {
        expect(tester.getRect(_action(name)), rects[name]);
      }
      expect(port.saves, 0);
      expect(tester.takeException(), isNull);

      await tester.tap(_action('close'));
      await tester.pumpAndSettle();
      expect(find.byType(TradeProfileForm), findsNothing);
      expect(_hasListeners(market), isFalse);

      // A newly opened dialog captures the new revision and is usable again.
      await _open(tester);
      expect(find.text('请重新打开交易资料'), findsNothing);
      expect(_button(tester, 'save').onPressed, isNotNull);
      expect(_button(tester, 'reload').onPressed, isNotNull);
      await tester.tap(_action('close'));
      await tester.pumpAndSettle();
      expect(_hasListeners(market), isFalse);
      market.contextChanged();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('profile entry removes its listener when the route is disposed', (
    tester,
  ) async {
    size(tester, const Size(1280, 1000));
    final market = MarketplaceController(ProfilePort());
    addTearDown(market.dispose);
    await tester.pumpWidget(_entry(market));
    await _open(tester);
    expect(_hasListeners(market), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(_hasListeners(market), isFalse);
    market.contextChanged();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

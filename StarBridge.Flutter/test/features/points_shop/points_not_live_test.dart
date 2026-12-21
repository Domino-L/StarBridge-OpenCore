import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_row.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart'
    as bridge;
import 'package:starbridge_flutter/features/points_shop/bridge_points_shop_port.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_balance_source.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

Finder _button(Key key) => find.byWidgetPredicate(
  (w) => w is StarBridgeActionButton && w.controlKey == key,
);
final _redeem = find.byKey(const Key('points-card-visor.verdict-v2'));
final _confirm = _button(const Key('points-redeem-confirm-action'));
bool _enabled(WidgetTester t, Finder f) => f == _redeem
    ? t.widget<GestureDetector>(f).onTap != null
    : t.widget<StarBridgeActionButton>(f).onActivate != null;

class _Shop {
  _Shop({this.source, this.inbox});

  final PointsBalanceSource? source;
  final NotificationInboxController? inbox;
  final port = FakePointsShopPort();
  final balance = _Balance();
  final focus = PointsShopFocus();
  late final controller = PointsShopController(port);

  Future<void> mount(WidgetTester t) async {
    size(t, Size(inbox == null ? 1440 : 2000, 1000));
    addTearDown(() {
      controller.dispose();
      balance.state.dispose();
      focus.dispose();
    });
    await t.pumpWidget(
      DefaultAssetBundle(
        bundle: PrivateMediaBundle(present: false),
        child: scopedApp(
          PointsScope(
            balance: source ?? balance,
            focus: focus,
            child: Scaffold(
              body: Row(
                children: [
                  Expanded(
                    child: PointsShopPage(
                      controller: controller,
                      onUse: (_, _, _) {},
                    ),
                  ),
                  if (inbox != null)
                    SizedBox(
                      width: 450,
                      child: NotificationInboxPage(controller: inbox!),
                    ),
                ],
              ),
            ),
          ),
          InteractionSuite.standard,
          reduce: true,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(_enabled(t, _redeem), isTrue);
  }

  void expectUnavailable(WidgetTester t) {
    expect(_redeem, findsOneWidget);
    expect(_enabled(t, _redeem), isFalse);
    final reason = shopText(t.element(_redeem), 'notLive');
    expect(find.text(reason), findsWidgets);
    for (final w in t.widgetList<StarBridgeActionButton>(
      find.byType(StarBridgeActionButton),
    )) {
      if (w.controlKey.toString().contains('points-redeem-')) {
        expect(w.onActivate, isNull);
      }
    }
  }
}

void main() {
  for (final failure in ['summary', 'catalog', 'redeem']) {
    testWithShowcaseArt(
      '$failure notLive hides every entry and same balance recovers',
      (t) async {
        var notLive = false;
        var reads = 0;
        final host = DailySignTestHost((_) {
          reads++;
          return notLive
              ? {'schemaVersion': 1, 'state': 'notLive'}
              : {'schemaVersion': 1, 'balance': 8450};
        });
        host.session.acceptHostCapabilities(['points.readSummary']);
        final source = BridgePointsBalanceSource(
          bridge.BridgePointsClient(host.session),
        );
        final inbox = NotificationInboxController(null)
          ..ready = true
          ..items = [
            InboxItem(
              'points',
              'system',
              'normal',
              'Points received',
              'Updated',
              DateTime(2026),
              true,
              'points_shop',
              '',
              true,
            ),
          ];
        addTearDown(host.close);
        addTearDown(source.dispose);
        addTearDown(inbox.dispose);
        final shop = _Shop(source: source, inbox: inbox);
        await shop.mount(t);
        final notice = _button(
          const ValueKey(('notification-destination', 'points')),
        );
        expect(pointsShopAvailable(t.element(_redeem)), isTrue);
        expect(_enabled(t, notice), isTrue);
        final readsBefore = reads;
        final loadedCatalog = shop.controller.catalog;
        notLive = true;
        if (failure == 'summary') {
          shop.port.summaryRead = const PointsNotLive();
          await shop.controller.refresh();
        } else if (failure == 'catalog') {
          shop.port.catalogRead = const PointsNotLive();
          await shop.controller.refresh();
        } else {
          shop.port.redeemAnswers.add(
            const PointsRedeemUnreachable(retryable: false, notLive: true),
          );
          await shop.controller.redeem(verdict, 7000);
        }
        await t.pumpAndSettle();
        expect(source.state.value, isA<PointsBalanceHidden>());
        expect(shop.controller.phase, PointsShopPhase.notLive);
        expect(shop.controller.catalog, same(loadedCatalog));
        expect(pointsShopAvailable(t.element(_redeem)), isFalse);
        expect(_enabled(t, notice), isFalse);
        shop.expectUnavailable(t);
        expect(reads, readsBefore + 1, reason: 'one recovery read, no polling');
        notLive = false;
        // Keep the loaded shelf: only the shared balance source recovers.
        // A catalog or redeem 404 is sticky until a capability signal.
        if (failure != 'summary') {
          host.session.acceptHostCapabilities([
            'points.readSummary',
            'points.readCatalog',
            'points.redeem',
          ]);
        } else {
          await source.refresh();
        }
        await t.pumpAndSettle();
        expect(source.state.value, const PointsBalanceKnown(8450));
        expect(pointsShopAvailable(t.element(_redeem)), isTrue);
        expect(_enabled(t, notice), isTrue);
        expect(_enabled(t, _redeem), isTrue);
      },
    );
  }

  test('a balance read alone cannot reopen a failed catalog', () async {
    var catalogLive = false;
    final host = DailySignTestHost(
      (request) => request.name == 'points.readCatalog' && !catalogLive
          ? {'schemaVersion': 1, 'state': 'notLive'}
          : {'schemaVersion': 1, 'balance': 8450},
    );
    host.session.acceptHostCapabilities([
      'points.readSummary',
      'points.readCatalog',
    ]);
    final source = BridgePointsBalanceSource(
      bridge.BridgePointsClient(host.session),
    );
    addTearDown(host.close);
    addTearDown(source.dispose);
    await source.refresh();
    expect(source.state.value, const PointsBalanceKnown(8450));

    source.reportNotLive(catalog: true);
    await source.refresh();
    expect(source.state.value, isA<PointsBalanceHidden>());
    // A recovery signal re-reads the catalog, which is still not live.
    host.session.acceptHostCapabilities([
      'points.readSummary',
      'points.readCatalog',
    ]);
    await source.refresh();
    expect(source.state.value, isA<PointsBalanceHidden>());

    catalogLive = true;
    await source.refresh();
    expect(source.state.value, const PointsBalanceKnown(8450));
  });

  for (final recovery in [
    'capabilitiesChanged',
    'generation',
    'account.changed',
    'resumed',
  ]) {
    testWithShowcaseArt(
      'redeem notLive survives successful summary until $recovery',
      (t) async {
        var summaryAvailable = true;
        final host = DailySignTestHost(
          (_) => summaryAvailable
              ? {'schemaVersion': 1, 'balance': 8450}
              : {'schemaVersion': 1},
        );
        host.session.acceptHostCapabilities(['points.readSummary']);
        final source = BridgePointsBalanceSource(
          bridge.BridgePointsClient(host.session),
        );
        addTearDown(host.close);
        addTearDown(source.dispose);
        final shop = _Shop(source: source);
        await shop.mount(t);
        shop.port.redeemAnswers.add(
          const PointsRedeemUnreachable(retryable: false, notLive: true),
        );
        await shop.controller.redeem(verdict, 7000);
        await t.pumpAndSettle();
        expect(source.state.value, isA<PointsBalanceHidden>());
        await source.refresh();
        await shop.controller.refresh();
        await t.pumpAndSettle();
        expect(source.state.value, isA<PointsBalanceHidden>());
        expect(pointsShopAvailable(t.element(_redeem)), isFalse);
        shop.expectUnavailable(t);
        // A failed read must also preserve Hidden instead of making the entry
        // available via PointsBalanceUnreadable.
        summaryAvailable = false;
        await source.refresh();
        expect(source.state.value, isA<PointsBalanceHidden>());
        summaryAvailable = true;
        switch (recovery) {
          case 'capabilitiesChanged':
            host.session.acceptHostCapabilities([
              'points.readSummary',
              'points.redeem',
            ]);
          case 'generation':
            host.session.advanceGeneration(2);
          case 'account.changed':
            await host.accountChanged(host.session.activeGeneration);
          case 'resumed':
            source.didChangeAppLifecycleState(AppLifecycleState.resumed);
        }
        await t.pumpAndSettle();
        expect(source.state.value, const PointsBalanceKnown(8450));
        expect(pointsShopAvailable(t.element(_redeem)), isTrue);
        expect(_enabled(t, _redeem), isTrue);
      },
    );
  }

  for (final change in ['generation', 'capability', 'signedOut']) {
    test('bridge blocks $change during final account read', () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities(['points.readSummary', 'points.redeem']);
      var accounts = 0;
      var writes = 0;
      final subscription = pair.host.incoming.listen((request) {
        if (request.name == 'bridge.cancel') return;
        final account = request.name == 'account.getCurrent';
        if (account) accounts++;
        if (request.name == 'points.redeem') writes++;
        final finalRead = account && accounts == 1;
        if (finalRead && change == 'capability') {
          session.acceptHostCapabilities(['points.readSummary']);
        }
        if (finalRead && change == 'generation') session.advanceGeneration(2);
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              status: 'ok',
              accountContext: account
                  ? BridgeAccountContext(
                      environment: 'test',
                      authority: 'synthetic',
                      subject: 'original',
                    )
                  : request.accountContext,
              payload: account
                  ? {
                      'schemaVersion': 1,
                      'state': finalRead && change == 'signedOut'
                          ? 'signedOut'
                          : 'signedIn',
                    }
                  : {'schemaVersion': 1, 'balance': 8000},
            ),
          ),
        );
      });
      try {
        final result = bridge.BridgePointsClient(session).redeem(
          requestId: 'synthetic-preflight',
          itemId: 'visor.verdict-v2',
          expectedPrice: 7000,
        );
        await expectLater(
          result,
          change == 'generation'
              ? throwsA(isA<BridgeStaleGenerationException>())
              : completion(
                  change == 'signedOut'
                      ? isA<bridge.PointsAccountSignedOut>()
                      : isA<bridge.PointsNotLive>(),
                ),
        );
        expect(accounts, 1);
        expect(writes, 0);
      } finally {
        await session.close();
        await subscription.cancel();
        await pair.host.close();
      }
    });
  }

  testWithShowcaseArt(
    'confirmation rechecks availability before the first redemption',
    (t) async {
      final shop = _Shop();
      await shop.mount(t);
      await t.tap(_redeem);
      await t.pumpAndSettle();
      shop.balance.state.value = const PointsBalanceHidden();
      await t.pumpAndSettle();
      expect(_enabled(t, _confirm), isFalse);
      expect(shop.port.redeemCalls, isEmpty);
      // The dialog's cancel stays enabled; the shelf button behind it is off.
      expect(_enabled(t, _redeem), isFalse);
    },
  );

  test('bridge stillAllowed false prevents the redeem request', () async {
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'state': 'notLive'},
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities([
      'points.readSummary',
      'points.redeem',
    ]);
    final result = await bridge.BridgePointsClient(host.session).redeem(
      requestId: 'test-preflight',
      itemId: 'visor.verdict-v2',
      expectedPrice: 7000,
      stillAllowed: () => false,
    );
    expect(result, isA<bridge.PointsNotLive>());
    expect(host.seen.where((r) => r.name == 'points.redeem'), isEmpty);
    expect(host.seen.where((r) => r.name == 'points.readSummary'), isEmpty);
  });

  test('bridge preserves notLive on a redemption reply', () async {
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'state': 'notLive'},
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities(['points.redeem']);
    final port = BridgePointsShopPort(bridge.BridgePointsClient(host.session));
    final result = await port.redeem(
      requestId: '3f0c539a-dc23-4cac-8f07-9226a4ac7a55',
      itemId: verdict.id,
      expectedPrice: 7000,
    );
    expect(
      result,
      isA<PointsRedeemUnreachable>()
          .having((r) => r.notLive, 'notLive', isTrue)
          .having((r) => r.retryable, 'retryable', isFalse),
    );
  });

  testWithShowcaseArt('open shelf disables on Hidden and restores on Known', (
    t,
  ) async {
    final shop = _Shop();
    await shop.mount(t);
    shop.balance.state.value = const PointsBalanceHidden();
    await t.pumpAndSettle();
    shop.expectUnavailable(t);
    await t.tap(_redeem);
    await t.pumpAndSettle();
    expect(_confirm, findsNothing);
    expect(shop.port.redeemCalls, isEmpty);
    shop.balance.state.value = const PointsBalanceKnown(8450);
    await t.pumpAndSettle();
    expect(_enabled(t, _redeem), isTrue);
  });

  testWithShowcaseArt(
    'summary notLive keeps the shelf disabled until a successful read',
    (t) async {
      final shop = _Shop();
      await shop.mount(t);
      final ready = shop.port.summaryRead;
      shop.port.summaryRead = const PointsNotLive();
      await shop.controller.refresh();
      await t.pumpAndSettle();
      shop.expectUnavailable(t);
      shop.port.summaryRead = ready;
      await shop.controller.refresh();
      await t.pumpAndSettle();
      expect(_enabled(t, _redeem), isTrue);
    },
  );

  testWithShowcaseArt(
    'redeem notLive disables all shelf buttons and does not retry',
    (t) async {
      final shop = _Shop();
      shop.port.redeemAnswers.add(
        const PointsRedeemUnreachable(retryable: false, notLive: true),
      );
      await shop.mount(t);
      await t.tap(_redeem);
      await t.pumpAndSettle();
      await t.tap(_confirm);
      await t.pumpAndSettle();
      shop.expectUnavailable(t);
      expect(shop.port.redeemCalls, hasLength(1));
      shop.balance.state.value = const PointsBalanceKnown(8450, stale: true);
      await t.pumpAndSettle();
      shop.expectUnavailable(t);
      await shop.controller.refresh();
      await t.pumpAndSettle();
      expect(_enabled(t, _redeem), isTrue);
    },
  );

  testWithShowcaseArt(
    'confirmation follows availability and rechecks immediately before submit',
    (t) async {
      final shop = _Shop();
      await shop.mount(t);
      await t.tap(_redeem);
      await t.pumpAndSettle();
      // Keep the old callback to exercise the final synchronous guard as well.
      final activate = t.widget<StarBridgeActionButton>(_confirm).onActivate!;
      shop.balance.state.value = const PointsBalanceHidden();
      activate(InteractionSource.pointer);
      await t.pumpAndSettle();
      expect(_confirm, findsOneWidget);
      expect(_enabled(t, _confirm), isFalse);
      expect(
        find.descendant(
          of: find.byKey(const Key("points-shop-detail")),
          matching: find.text(shopText(t.element(_confirm), 'notLive')),
        ),
        findsWidgets,
      );
      expect(shop.port.redeemCalls, isEmpty);
      shop.balance.state.value = const PointsBalanceKnown(8450);
      await t.pumpAndSettle();
      expect(_enabled(t, _confirm), isTrue);
      await t.tap(_button(const Key('points-redeem-cancel')));
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'points notice button and open menu follow Hidden and Known through openPointsShop',
    (t) async {
      size(t, const Size(1440, 1000));
      final balance = _Balance();
      final focus = PointsShopFocus();
      final c = NotificationInboxController(null)
        ..ready = true
        ..items = [
          InboxItem(
            'points',
            'system',
            'normal',
            'Points received',
            'Balance updated',
            DateTime(2026, 12, 2),
            true,
            'points_shop',
            '',
            true,
          ),
        ];
      addTearDown(() {
        c.dispose();
        balance.state.dispose();
        focus.dispose();
      });
      final opened = <String>[];
      await t.pumpWidget(
        Actions(
          actions: {
            OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
              onInvoke: (intent) => opened.add(intent.route),
            ),
          },
          child: scopedApp(
            PointsScope(
              balance: balance,
              focus: focus,
              child: Scaffold(body: NotificationInboxPage(controller: c)),
            ),
            InteractionSuite.standard,
            reduce: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      final button = _button(
        const ValueKey(('notification-destination', 'points')),
      );
      focus.value = 'must-be-cleared-by-openPointsShop';
      await t.tap(button);
      await t.pumpAndSettle();
      expect(opened, [pointsShopRoute]);
      expect(focus.value, isNull);
      final row = find.byType(NotificationInboxRow);
      Future<void> menu() async {
        final mouse = await t.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await mouse.addPointer(
          location: t.getTopRight(row) + const Offset(-6, 6),
        );
        await mouse.down(t.getTopRight(row) + const Offset(-6, 6));
        await mouse.up();
        await mouse.removePointer();
        await t.pumpAndSettle();
      }

      await menu();
      balance.state.value = const PointsBalanceHidden();
      await t.pumpAndSettle();
      expect(_enabled(t, button), isFalse);
      final reason = shopText(t.element(button), 'notLive');
      expect(find.textContaining(reason), findsWidgets);
      final menuItem = find.byKey(const Key('notification-menu-destination'));
      expect(menuItem, findsOneWidget);
      expect(t.widget<MenuItemButton>(menuItem).onPressed, isNull);
      expect(find.text(reason), findsOneWidget);
      await t.tap(menuItem);
      await t.pumpAndSettle();
      expect(opened, hasLength(1));
      // Dismiss the menu before checking the card click.
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      await t.tap(button);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(opened, hasLength(1));
      balance.state.value = const PointsBalanceKnown(8450);
      await t.pumpAndSettle();
      expect(_enabled(t, button), isTrue);
      focus.value = 'must-also-clear-from-menu';
      await menu();
      expect(t.widget<MenuItemButton>(menuItem).onPressed, isNotNull);
      await t.tap(menuItem);
      await t.pumpAndSettle();
      expect(opened, [pointsShopRoute, pointsShopRoute]);
      expect(focus.value, isNull);
      expect(t.takeException(), isNull);
    },
  );
}

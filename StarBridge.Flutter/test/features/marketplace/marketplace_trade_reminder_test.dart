// Trade reminders (CX-T23, user 10-28): clicking a trade card goes through the
// shared desktop-activation path, then opens 我的交易 and, with a ref, that
// transaction's sheet; a trade-chat card opens the conversation.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trades_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_unified.dart';
import 'package:starbridge_flutter/platform/host/desktop_notification_port.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../settings/desktop_notification_test.dart' show DesktopFake;
import '../friends/social_layout_test.dart' show loadFonts;
import 'marketplace_slice4_test.dart' show preview;
import 'marketplace_trades_test.dart' show TradesPort;

class _TradeDesktop extends DesktopFake
    implements
        DesktopNotificationActivationPort,
        DesktopNotificationDiagnostics,
        DesktopNotificationDestinationPort,
        DesktopNotificationTargetPort {
  final clicks = StreamController<DesktopReminderActivation>.broadcast();
  DesktopNotificationTarget? target;
  int consumed = 0;
  @override
  Stream<DesktopReminderActivation> get activations => clicks.stream;
  @override
  bool isCurrent(DesktopReminderActivation value) => value.generation == 1;
  @override
  Future<bool> consume(DesktopReminderActivation value) async => false;
  @override
  Future<String?> consumeDestination(DesktopReminderActivation value) async =>
      (await consumeTarget(value))?.destination;
  @override
  Future<DesktopNotificationTarget?> consumeTarget(
    DesktopReminderActivation value,
  ) async {
    consumed++;
    return target;
  }

  @override
  Future<DesktopNotificationTestResult> testDesktop() async =>
      const DesktopNotificationTestResult(false, 'doNotDisturb');
}

/// Trades whose detail can also be read by a reminder's opaque ref.
class _RefTrades extends TradesPort {
  final detailQueries = <MarketRow>[];
  bool refFails = false;

  MarketRow get completedTrade => {
    ...row,
    'transactionNumber': 'T7',
    'transactionStatus': 2,
  };

  @override
  Future<MarketRow> trade(String op, [MarketRow input = const {}]) {
    if (op == 'detail') {
      detailQueries.add(Map.of(input));
      if (input['transactionRef'] is String) {
        if (refFails) {
          return Future.error(
            const MarketplaceTradeError('marketplace.not_found'),
          );
        }
        return Future.value(completedTrade);
      }
      if (input['transactionNumber'] == 'T7') {
        return Future.value(completedTrade);
      }
    }
    return super.trade(op, input);
  }
}

List<MarketRow> _targets(_RefTrades port) => [
  for (final query in port.detailQueries) {...query}..remove('language'),
];

void main() {
  setUpAll(loadFonts);

  testWidgets('a trade card opens 我的交易 in the hall', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final desktop = _TradeDesktop()
      ..target = (destination: 'myTrades', ref: null);
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
      desktopNotifications: desktop,
      marketplacePortFactory: _RefTrades.new,
    );
    await tester.pumpWidget(StarBridgeApp(composition: composition));
    await tester.pumpAndSettle();
    desktop.clicks.add(DesktopReminderActivation('a' * 32, 1));
    await tester.pumpAndSettle();
    expect(desktop.consumed, 1, reason: 'consumed once through the shell');
    expect(find.byType(MarketplaceTradesPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await desktop.clicks.close();
  });

  testWidgets('a ref opens that transaction\'s sheet, once', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final port = _RefTrades();
    final c = MarketplaceController(port);
    addTearDown(c.dispose);
    await c.trades.refresh();
    await tester.pumpWidget(
      preview(Scaffold(body: MarketplaceTradesPage(c)), AppearanceMode.dark),
    );
    await tester.pumpAndSettle();
    c.trades.requestOpen('b' * 32);
    await tester.pumpAndSettle();
    // The controller also sends the reader's language; only the target matters here.
    expect(_targets(port), [
      {'transactionRef': 'b' * 32},
      {'transactionNumber': 'T7'},
    ]);
    expect(find.byType(TradeSheet), findsOneWidget);
    expect(c.trades.detail?['transactionNumber'], 'T7');
    expect(c.trades.detail?['transactionStatus'], 2);
    expect(c.trades.pendingRef, isNull, reason: 'taken once');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a ref that no longer resolves selects trade history', (
    tester,
  ) async {
    final port = _RefTrades()..refFails = true;
    final c = MarketplaceController(port);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      preview(Scaffold(body: MarketplaceTradesPage(c)), AppearanceMode.dark),
    );
    await tester.pumpAndSettle();
    c.trades.requestOpen('c' * 32);
    await tester.pumpAndSettle();
    expect(_targets(port), [
      {'transactionRef': 'c' * 32},
    ]);
    expect(find.byType(TradeSheet), findsNothing);
    final tabs = tester.widget<MarketSubTabs>(
      find.byKey(const Key('market-trades-history')),
    );
    expect(tabs.tabs.map((tab) => tab.selected), [false, false, true]);
    expect(tester.takeException(), isNull);
  });
}

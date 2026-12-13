import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

import 'package:starbridge_flutter/design_system/interaction/starbridge_native_icon_action.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_sheet.dart';

import 'marketplace_trade_chat_view_test.dart' show ChatPort;
import 'marketplace_trades_test.dart' show TradesPort;

Widget _app(Widget child) =>
    scopedApp(Scaffold(body: child), InteractionSuite.standard);

class _HistoryPort extends ChatPort {
  Completer<MarketRow>? older;
  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) {
    if (operation == 'history' && older != null) return older!.future;
    return super.chat(operation, input);
  }
}

// Keep a manual earlier-page entry available with the small existing fixture.
class _Chat extends MarketplaceChatController {
  _Chat(super.port);
  @override
  bool get threadEnd => false;
  @override
  bool get canAutoLoadOlder => false;
}

void main() {
  for (final invalid in [true, false]) {
    testWidgets('6 attachment card explains unavailable detail: $invalid', (
      tester,
    ) async {
      size(tester, const Size(1280, 900));
      var opens = 0;
      await tester.pumpWidget(
        _app(
          TradeChatOrderCard({
            'type': 'order',
            'orderNo': invalid ? 'invalid number' : 'SO88',
          }, openOrder: invalid ? (_) => opens++ : null),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(invalid ? '订单号无效，无法打开详情。' : '订单详情入口不可用。'),
        findsOneWidget,
      );
      final card = find.descendant(
        of: find.byType(TradeChatOrderCard),
        matching: find.byType(StarBridgeActionButton),
      );
      expect(tester.widget<StarBridgeActionButton>(card).onActivate, isNull);
      await tester.tap(find.byType(TradeChatOrderCard));
      expect(opens, 0);
    });
  }
  testWidgets(
    '7 load older names the busy state and preserves its key and bounds',
    (tester) async {
      size(tester, const Size(1280, 900));
      final port = _HistoryPort();
      final c = _Chat(port);
      addTearDown(c.dispose);
      addTearDown(port.pushes.close);
      await tester.pumpWidget(
        _app(MarketplaceTradeChatView(c, header: const SizedBox.shrink())),
      );
      await tester.pumpAndSettle();
      await c.open('p1');
      await tester.pumpAndSettle();
      final older = find.byKey(const Key('trade-chat-older'));
      final rect = tester.getRect(older);
      port.older = Completer<MarketRow>();
      await tester.tap(older);
      await tester.pump();
      expect(
        find.descendant(of: older, matching: find.text('正在加载消息')),
        findsOneWidget,
      );
      expect(tester.getRect(older), rect);
      final button = find.descendant(
        of: older,
        matching: find.byType(StarBridgeActionButton),
      );
      expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNull);
      port.older!.complete({'rows': <MarketRow>[]});
      await tester.pumpAndSettle();
      expect(find.text('正在加载消息'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('5 already blocked menu says blocked', (tester) async {
    size(tester, const Size(1280, 900));
    final port = TradesPort()..row['blockedByMe'] = true;
    final c = MarketplaceController(port);
    addTearDown(c.dispose);
    await c.trades.open('T1');
    await tester.pumpWidget(_app(TradeSheet(c)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('market-trade-sheet-more')));
    await tester.pumpAndSettle();
    final entry = find.byKey(const Key('market-trade-sheet-block'));
    expect(
      find.descendant(of: entry, matching: find.text('已屏蔽')),
      findsOneWidget,
    );
    expect(port.writes, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    '5 submitting shows reason beside disabled menu without shifting it',
    (tester) async {
      size(tester, const Size(1280, 900));
      final gate = Completer<MarketRow>();
      final port = TradesPort()..writeGate = gate;
      final c = MarketplaceController(port);
      addTearDown(c.dispose);
      await c.trades.open('T1');
      await tester.pumpWidget(_app(TradeSheet(c)));
      await tester.pumpAndSettle();
      final more = find.byKey(const Key('market-trade-sheet-more'));
      final rect = tester.getRect(more);
      final pending = c.trades.submit('block', {'transactionNumber': 'T1'});
      await tester.pump();
      expect(find.text('提交中…'), findsWidgets);
      expect(
        tester.widget<StarBridgeNativeIconAction>(more).onActivate,
        isNull,
      );
      expect(tester.getRect(more), rect);
      gate.complete({'confirmed': true});
      await pending;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

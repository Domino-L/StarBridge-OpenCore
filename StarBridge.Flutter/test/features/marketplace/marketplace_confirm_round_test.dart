import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'marketplace_trades_test.dart' show TradesPort;
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_confirm.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart' show scopedApp;
import 'marketplace_trades_round_test.dart' show settle;
import '../friends/social_layout_test.dart' show size;

class _Port extends TradesPort {
  final gate = Completer<MarketRead>();
  @override
  Future<MarketRead> read(String op, {int id = 0, String keyword = '', int category = 0,
    int side = 1, int page = 1, String language = 'CN', Map<String,String> options = const {}}) {
    if (op == 'locations' || op == 'order') return gate.future;
    return super.read(op, id: id, keyword: keyword, category: category,
      side: side, page: page, language: language, options: options);
  }
}

void main() {
  testWidgets('account change clears pending confirmation read and requests reopen', (tester) async {
    size(tester, const Size(900, 900));
    final p = _Port();
    final c = MarketplaceController(p);
    final trigger = FocusNode();
    addTearDown(() { c.dispose(); trigger.dispose(); });
    await tester.pumpWidget(scopedApp(Builder(builder: (context) => TextButton(
      focusNode: trigger,
      onPressed: () => confirmMarketTrade(context, c, {
        'orderNumber': 'O1', 'displayType': 2, 'availableQuantity': 3,
        'locationId': 1, 'creatorType': 1, 'unitPrice': 10,
      }), child: const Text('打开确认'))), InteractionSuite.standard));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开确认'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('读取中…'), findsOneWidget);
    c.contextChanged();
    p.gate.complete(MarketRead({'rows': [], 'total': 0}, DateTime(2026)));
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('读取中…'), findsNothing);
    expect(find.text('账号已切换，请重新打开交易确认。'), findsOneWidget);
    expect(p.writes, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

import 'package:starbridge_flutter/features/marketplace/marketplace_contract_detail.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contract_dialogs.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contract_publish.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_contracts_page_test.dart' show ContractsPort;

Widget _app(Widget child) =>
    scopedApp(Scaffold(body: child), InteractionSuite.standard);
Finder _key(String key) => find.byKey(Key(key));
Finder _action(String name) =>
    find.byKey(ValueKey(('market-contract-action', name)));

class _Port extends ContractsPort {
  Completer<MarketRow>? gate;
  @override
  Future<MarketRow> contracts(String operation, [MarketRow input = const {}]) {
    if (operation == 'create' || operation == 'start') return gate!.future;
    if (operation == 'detail') {
      return Future.value({
        'contract': {
          'id': 17,
          'title': '回归合约',
          'type': 'SERVICE',
          'status': 1,
          'mine': true,
          'slots': 3,
          'taken': 1,
          'rewardType': 'UEC',
          'rewardUec': 10,
        },
        'participants': {'rows': <MarketRow>[], 'total': 0},
      });
    }
    if (operation == 'list') {
      return Future.value({
        'rows': [
          {
            'id': 17,
            'title': '回归合约',
            'type': 'SERVICE',
            'status': 1,
            'rewardType': 'UEC',
            'rewardUec': 10,
          },
        ],
        'total': 1,
      });
    }
    return super.contracts(operation, input);
  }
}

void main() {
  testWidgets('8 publishing names the busy state and keeps submit bounds', (
    tester,
  ) async {
    size(tester, const Size(1440, 1000));
    final port = _Port()..gate = Completer<MarketRow>();
    final c = MarketplaceContractsController(port);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            key: const Key('hall3a-open-contract-publish'),
            onPressed: () => showContractPublish(context, c),
            child: const Text('打开发布合约'),
          ),
        ),
      ),
    );
    // Chinese localizations may finish loading after the first frame.
    await tester.pumpAndSettle();
    final open = _key('hall3a-open-contract-publish');
    expect(open, findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(_key('market-contract-publish-title'), findsOneWidget);
    await tester.enterText(_key('market-contract-publish-title'), '本地测试');
    await tester.enterText(_key('market-contract-publish-uec'), '100');
    final submit = _key('market-contract-publish-submit');
    final rect = tester.getRect(submit);
    await tester.tap(submit);
    await tester.pump();
    expect(
      find.descendant(of: submit, matching: find.text('发布中…')),
      findsOneWidget,
    );
    final button = find.descendant(
      of: submit,
      matching: find.byType(StarBridgeActionButton),
    );
    expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNull);
    expect(tester.getRect(submit), rect);
    port.gate!.completeError(
      const MarketplaceTradeError('marketplace.trade_rejected'),
    );
    await tester.pumpAndSettle();
    expect(find.text('发布中…'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('9 contract footer displays processing beside disabled actions', (
    tester,
  ) async {
    size(tester, const Size(1440, 1000));
    final port = _Port()..gate = Completer<MarketRow>();
    final c = MarketplaceContractsController(port);
    final market = MarketplaceController(port);
    addTearDown(c.dispose);
    addTearDown(market.dispose);
    await c.open(17);
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            key: const Key('hall3a-open-contract-detail'),
            onPressed: () => showContractDetail(context, market, c),
            child: const Text('打开合约详情'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final open = _key('hall3a-open-contract-detail');
    expect(open, findsOneWidget);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('合约详情'), findsOneWidget);
    final rect = tester.getRect(_action('start'));
    await tester.tap(_action('start'));
    await tester.pump();
    expect(find.text('处理中…'), findsOneWidget);
    for (final action in ['start', 'cancel']) {
      final button = find.descendant(
        of: _action(action),
        matching: find.byType(StarBridgeActionButton),
      );
      expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNull);
    }
    expect(tester.getRect(_action('start')), rect);
    port.gate!.completeError(
      const MarketplaceTradeError('marketplace.trade_rejected'),
    );
    await tester.pumpAndSettle();
    expect(find.text('处理中…'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('10 required contract reason names the field until valid input', (
    tester,
  ) async {
    size(tester, const Size(1280, 1000));
    await tester.pumpWidget(
      _app(
        const ContractTextDialog(title: '取消合约', hint: '原因（必填）', required: true),
      ),
    );
    await tester.pumpAndSettle();
    final submit = _key('market-contract-dialog-confirm');
    final rect = tester.getRect(submit);
    expect(find.text('请填写原因（必填）'), findsOneWidget);
    final button = find.descendant(
      of: submit,
      matching: find.byType(StarBridgeActionButton),
    );
    expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNull);
    await tester.enterText(_key('market-contract-input'), '   ');
    await tester.pump();
    expect(find.text('请填写原因（必填）'), findsOneWidget);
    await tester.enterText(_key('market-contract-input'), '时间不合适');
    await tester.pump();
    expect(find.text('请填写原因（必填）'), findsNothing);
    expect(tester.widget<StarBridgeActionButton>(button).onActivate, isNotNull);
    expect(tester.getRect(submit), rect);
    expect(tester.takeException(), isNull);
  });
  testWidgets('11 filtered last page explains why load more is disabled', (
    tester,
  ) async {
    size(tester, const Size(1440, 1000));
    final port = _Port();
    final market = MarketplaceController(port);
    addTearDown(market.dispose);
    await tester.pumpWidget(_app(MarketplaceContractsPage(market)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey(('market-contracts-filter', 'reward', 'ITEMS')),
      ),
    );
    await tester.pumpAndSettle();
    final more = _key('market-contracts-more');
    expect(
      find.descendant(of: more, matching: find.text('已到末页')),
      findsOneWidget,
    );
    // This existing entry is a native TextButton.
    expect(tester.widget<TextButton>(more).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

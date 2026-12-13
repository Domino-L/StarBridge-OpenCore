import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trades_controller.dart';
import 'marketplace_trades_test.dart' show TradesPort;

class _Port extends TradesPort {
  final gate = Completer<MarketRow>();
  bool blocked = false;
  @override
  Future<MarketRow> trade(String op, [MarketRow input = const {}]) {
    if (op == 'list' && input['status'] == 1 && blocked) return gate.future;
    return super.trade(op, input);
  }
}

class _SlowPages extends TradesPort {
  bool slow = false;
  @override
  Future<MarketRow> trade(String op, [MarketRow input = const {}]) async {
    if (slow && op == 'list' && input['status'] == null) {
      await Future<void>.delayed(const Duration(seconds: 8));
    }
    return super.trade(op, input);
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) { await tester.pump(); }
}

void main() {
  testWidgets('serial trade pages share 20s and keep cached unread pages', (tester) async {
    final p = _SlowPages();
    for (var i = 1; i <= 3; i++) {
      p.pages[i] = [{'transactionNumber': 'T$i', 'transactionStatus': 1}];
    }
    final c = MarketplaceTradesController(p);
    addTearDown(c.dispose);
    await c.refresh();
    await c.refresh(more: true);
    await c.refresh(more: true);
    p.slow = true;
    p.pages[1] = [{'transactionNumber': 'T1', 'transactionStatus': 1, 'itemsName': 'updated'}];
    unawaited(c.refresh());
    await settle(tester);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    }
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(c.loading, isFalse);
    expect(c.listFailed, isTrue);
    expect(c.errorCode, 'marketplace.read_timeout');
    expect(c.rows, hasLength(3));
    expect(c.rows.first['itemsName'], 'updated');
    p.slow = false;
    await c.refresh();
    final newer = List<MarketRow>.of(c.rows);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(c.rows, newer);
  });

  testWidgets('trade round stops at 20s and retains list before ongoing timeout', (tester) async {
    final p = _Port();
    final c = MarketplaceTradesController(p);
    addTearDown(c.dispose);
    await c.refresh();
    p.row = {...p.row, 'itemsName': 'updated'};
    p.blocked = true;
    unawaited(c.refresh());
    await settle(tester);
    await tester.pump(const Duration(seconds: 20));
    await settle(tester);
    expect(c.loading, isFalse);
    expect(c.rows.single['itemsName'], 'updated');
    expect(c.ongoing, isNotEmpty, reason: 'retain cached ongoing trades');
    expect(c.ongoingFailed, isTrue);
    expect(c.errorCode, 'marketplace.read_timeout');
    p.blocked = false;
    p.row = {...p.row, 'itemsName': 'newer'};
    await c.retryOngoing();
    p.gate.complete({'rows': [], 'total': 0});
    await settle(tester);
    expect(c.ongoing.single['itemsName'], 'newer');
  });
}

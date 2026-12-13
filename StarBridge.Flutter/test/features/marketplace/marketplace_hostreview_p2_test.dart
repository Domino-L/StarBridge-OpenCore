import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trades_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'marketplace_chat_recovering_test.dart' show RecoveringPort;
import 'marketplace_trades_test.dart' show TradesPort;
import 'marketplace_trades_round_test.dart' show settle;

class PagesPort extends TradesPort {
  Completer<MarketRow>? second;
  final requested = <int>[];
  @override
  Future<MarketRow> trade(String op, [MarketRow input = const {}]) {
    if (op == 'list' && input['status'] == null) {
      requested.add(input['page'] as int);
      if (input['page'] == 2 && second != null) return second!.future;
    }
    return super.trade(op, input);
  }
}

Future<MarketplaceTradesController> threePages(PagesPort port) async {
  for (var i = 1; i <= 3; i++) {
    port.pages[i] = [{'transactionNumber': 'T$i', 'transactionStatus': 2,
      'actorRole': 'buyer', 'deliveryStatus': 3}];
  }
  final controller = MarketplaceTradesController(port);
  await controller.refresh();
  await controller.refresh(more: true);
  await controller.refresh(more: true);
  port.requested.clear();
  return controller;
}

class BudgetPort extends RecoveringPort {
  String? blocked;
  bool slow = false;
  final gate = Completer<MarketRow>();
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == blocked) {
      calls.add(op);
      return gate.future;
    }
    if (slow && ['conversations', 'unread', 'history'].contains(op)) {
      await Future<void>.delayed(const Duration(seconds: 8));
    }
    return super.chat(op, input);
  }
}

void main() {
  testWidgets('P2.1 background interruption keeps partial scope until a full retry', (tester) async {
    final port = PagesPort();
    final controller = await threePages(port);
    addTearDown(controller.dispose);
    port.second = Completer<MarketRow>();
    final refresh = controller.checkUpdates(force: true);
    await settle(tester);
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    port.second!.complete({'rows': port.pages[2], 'total': 3});
    await refresh;
    expect(controller.listFailed, isTrue);
    expect(controller.currentRows, hasLength(1));
    expect(controller.rows, hasLength(3));
    expect(controller.reviewCountLabel, '—');
    port.second = null;
    port.requested.clear();
    await controller.refresh();
    expect(port.requested, [1, 2, 3]);
    expect(controller.currentRows, hasLength(3));
    expect(controller.listFailed, isFalse);
  });
  testWidgets('P2.5 explicit refresh queued during timeout is not dropped', (tester) async {
    final port = BudgetPort();
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    port.calls.clear();
    port.blocked = 'conversations';
    unawaited(chat.catchUp());
    await settle(tester);
    await chat.catchUp();
    port.blocked = null;
    await tester.pump(const Duration(seconds: 20));
    await settle(tester);
    expect(port.calls, ['conversations', 'conversations', 'unread', 'history']);
    expect(chat.loading, isFalse);
    expect(chat.failed, isFalse);
    port.gate.complete({'rows': [{'ref': 'late'}]});
    await settle(tester);
    expect(chat.conversations.single['ref'], 'p1');
  });
  for (final op in ['conversations', 'unread']) {
    for (final standalone in [false, true]) {
      testWidgets('P2.5 $op times out standalone=$standalone and ignores late data', (tester) async {
        final port = BudgetPort();
        final chat = MarketplaceChatController(port);
        addTearDown(chat.dispose);
        addTearDown(port.pushes.close);
        await chat.open('p1');
        port.blocked = op;
        var finished = false;
        final read = standalone
            ? (op == 'conversations' ? chat.loadConversations() : chat.loadUnread())
            : chat.catchUp();
        unawaited(read.then((_) => finished = true));
        await settle(tester);
        await tester.pump(const Duration(seconds: 20));
        await settle(tester);
        expect(finished, isTrue);
        expect(chat.loading, isFalse);
        port.blocked = null;
        await chat.catchUp();
        port.gate.complete({'rows': [{'ref': 'late'}], 'count': 999});
        await settle(tester);
        expect(chat.conversations.single['ref'], 'p1');
        expect(chat.serverUnread, isNot(999));
      });
    }
  }
  testWidgets('P2.5 conversations unread and history share one 20s budget', (tester) async {
    final port = BudgetPort();
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    port.slow = true;
    var finished = false;
    unawaited(chat.catchUp().then((_) => finished = true));
    await settle(tester);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    }
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(finished, isTrue);
    expect(chat.threadError, 'marketplace.read_timeout');
    expect(chat.threadLoading, isFalse);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
  });
  testWidgets('P2.4 catchUp consumes recovery before unread and history', (tester) async {
    final port = RecoveringPort();
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    port.calls.clear();
    chat.updateAccountPhase(TradeChatAccountPhase.recovering);
    port.listGate = Completer<MarketRow>();
    final refresh = chat.catchUp();
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    final gate = port.listGate!;
    port.listGate = null;
    gate.completeError(const MarketplaceTradeError('marketplace.sign_in_required'));
    await refresh;
    await settle(tester);
    expect(port.calls, ['conversations', 'conversations', 'unread', 'history']);
    expect(chat.failed, isFalse);
  });
  for (final queued in [false, true]) {
    for (final code in ['marketplace.forbidden', 'marketplace.reauthorize_required']) {
      testWidgets('P2.3 recovery preserves $code block queued=$queued', (tester) async {
        final port = RecoveringPort();
        final chat = MarketplaceChatController(port);
        addTearDown(chat.dispose);
        addTearDown(port.pushes.close);
        await chat.open('p1');
        chat.updateAccountPhase(TradeChatAccountPhase.recovering);
        Future<void>? pending;
        if (queued) {
          port.listGate = Completer<MarketRow>();
          pending = chat.loadConversations();
          chat.updateAccountPhase(TradeChatAccountPhase.ready);
        } else {
          port.errors['conversations'] = 'marketplace.sign_in_required';
          await chat.loadConversations();
        }
        port.errors['history'] = code;
        await chat.retryHistory();
        expect(chat.threadFailed, isTrue);
        final before = port.calls.length;
        if (queued) {
          port.listGate!.completeError(const MarketplaceTradeError('account.credential_temporarily_unavailable'));
          port.listGate = null;
          await pending;
        } else {
          chat.updateAccountPhase(TradeChatAccountPhase.ready);
        }
        await settle(tester);
        expect(port.calls.length, before);
        expect(chat.threadError, code);
      });
    }
  }
  testWidgets('P2.2 retry covers the original three-page range', (tester) async {
    final port = PagesPort();
    final controller = await threePages(port);
    addTearDown(controller.dispose);
    port.second = Completer<MarketRow>();
    unawaited(controller.refresh());
    await settle(tester);
    port.second!.completeError(const MarketplaceTradeError('marketplace.read_timeout'));
    await settle(tester);
    expect(controller.listFailed, isTrue);
    port.second = null;
    port.requested.clear();
    await controller.refresh();
    expect(port.requested, [1, 2, 3]);
    expect(controller.listFailed, isFalse);
    expect(controller.rows, hasLength(3));
  });
  testWidgets('P2.1 partial list is marked before the next page resolves', (tester) async {
    final port = PagesPort();
    final controller = await threePages(port);
    addTearDown(controller.dispose);
    port.second = Completer<MarketRow>();
    unawaited(controller.refresh());
    await settle(tester);
    expect(controller.rows, hasLength(3));
    expect(controller.listFailed, isTrue);
    expect(controller.reviewCountLabel, '—');
    expect(controller.reviewsTodo, hasLength(1));
    expect(controller.errorCode, 'marketplace.partial_read');
    port.second!.completeError(const MarketplaceTradeError('marketplace.read_timeout'));
    await settle(tester);
  });
}

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

class _InterruptedPort extends CatchUpPort {
  bool interrupt = false;
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (interrupt && op == 'history' && input['before'] == 42) {
      calls.add((op, input));
      throw StateError('fixture interrupted catch-up');
    }
    return super.chat(op, input);
  }
}

class _ReadOnlyPort extends CatchUpPort {
  bool refuseHistory = false;
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'focus' || op == 'history' && refuseHistory) {
      calls.add((op, input));
      throw const MarketplaceTradeError('marketplace.reauthorize_required');
    }
    return super.chat(op, input);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
  }
}

void main() {
  test('continuity is per conversation and only history joins it', () {
    final logs = TradeChatThreadLogs();
    final a = logs.obtain('A')
      ..apply([
        for (var id = 6; id <= 25; id++) {'id': id},
      ]);
    final b = logs.obtain('B')
      ..apply([
        {'id': 10},
      ]);
    logs.markStale();
    a.merge({'id': 61});
    b.merge({'id': 99});
    expect(a.covered.last.hi, 25);
    expect(b.covered.last.hi, 10);
    a.apply([
      for (var id = 42; id <= 61; id++) {'id': id},
    ]);
    expect(a.hasGap, isTrue);
    a.apply([
      for (var id = 22; id <= 41; id++) {'id': id},
    ], before: 42);
    expect(a.hasGap, isFalse);
    expect(a.covered.last.hi, 61);
    expect(b.stale, isTrue);
    logs.clear();
    expect(logs['A'], isNull);
    expect(logs['B'], isNull);
  });

  testWidgets('another outage invalidates an in-flight history proof', (
    tester,
  ) async {
    final port = CatchUpPort()..addThrough(25);
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    port.addThrough(60);
    final gate = port.historyGate = Completer<MarketRow>();
    final pending = chat.catchUp();
    await _settle(tester);
    port.pushes.add({'kind': 'resync'});
    port.failure = 'fixture.history_failed';
    port.historyGate = null;
    gate.complete(port.page());
    await pending;
    await _settle(tester);
    expect(chat.thread.last['id'], 25);
    expect(chat.failed, isTrue);
    port.failure = null;
    port.addThrough(61);
    await chat.catchUp();
    expect(chat.hasGap, isFalse);
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 6; id <= 61; id++) id,
    ]);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'P1E resync live older switch and reopen cannot silently lose 26..41',
    (tester) async {
      final port = _InterruptedPort()..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(port.pushes.close);
      await chat.loadConversations();
      await chat.open('p1');
      final gate = port.listGate = Completer<MarketRow>();
      port.addThrough(60);
      port.pushes.add({'kind': 'resync'});
      port.addThrough(61);
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': port.messages.last,
      });
      port.interrupt = true;
      await chat.loadOlder();
      expect(chat.hasGap, isTrue);
      expect(chat.thread.any((m) => m['id'] == chat.gapStartId), isTrue);
      port.interrupt = false;
      await chat.open('B');
      await chat.open('p1');
      expect(
        chat.hasGap ||
            chat.thread.map((m) => m['id']).toSet().containsAll([
              for (var id = 26; id <= 61; id++) id,
            ]),
        isTrue,
      );
      port.listGate = null;
      gate.complete({
        'rows': [
          {'ref': 'p1', 'unread': 0},
        ],
      });
      await _settle(tester);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'closed thread keeps its pre-resync target despite a later push',
    (tester) async {
      final port = CatchUpPort()..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(port.pushes.close);
      await chat.loadConversations();
      await chat.open('p1');
      await chat.close();
      port.addThrough(60);
      port.pushes.add({'kind': 'resync'});
      port.addThrough(61);
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': port.messages.last,
      });
      await _settle(tester);
      await chat.open('p1');
      expect(
        chat.thread.map((m) => m['id']).toSet().containsAll([
          for (var id = 26; id <= 61; id++) id,
        ]),
        isTrue,
      );
      expect(chat.hasGap, isFalse);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'P2 read-only periodic history follows visibility and read refusal',
    (tester) async {
      final port = _ReadOnlyPort()..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(port.pushes.close);
      chat.setVisible(true);
      await chat.loadConversations();
      await chat.open('p1');
      expect(chat.focusReadError, 'marketplace.reauthorize_required');
      chat.setVisible(true);
      port.addThrough(30);
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      expect(chat.thread.last['id'], 30);
      expect(port.count('focus'), 1);
      chat.setVisible(false);
      final hidden = port.count('history');
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      expect(port.count('history'), hidden);
      chat.setVisible(true);
      chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      expect(port.count('history'), hidden);
      port.refuseHistory = true;
      chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await _settle(tester);
      expect(chat.threadFailed, isTrue);
      final blocked = port.calls.length;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      expect(port.calls.length, blocked);
      chat.setVisible(false);
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

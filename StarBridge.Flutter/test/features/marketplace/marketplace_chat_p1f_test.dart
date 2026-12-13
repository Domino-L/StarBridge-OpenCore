import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

class _Port extends CatchUpPort {
  _Port(this.focusFailure);
  final String focusFailure;
  bool failHistory = false;
  bool failFocus = true;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'focus' && failFocus || op == 'history' && failHistory) {
      calls.add((op, input));
      throw MarketplaceTradeError(
        op == 'focus'
            ? focusFailure
            : 'account.credential_temporarily_unavailable',
      );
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
  for (final failure in [
    'marketplace.reauthorize_required',
    'account.credential_temporarily_unavailable',
  ]) {
    testWidgets('periodic $failure preserves partial gap cursor', (
      tester,
    ) async {
      final port = _Port(failure)..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(port.pushes.close);
      // A pending focus makes ticks read the newest page first (covered by
      // the p2fix3 tests); this test is about the gap cursor only.
      port.failFocus = false;
      chat.setVisible(true);
      await chat.open('p1');
      port.addThrough(250);
      await chat.catchUp();
      expect(chat.hasGap, isTrue);
      expect(chat.gapStartId, 51);
      final start = port.calls.length;
      final gate = port.historyGate = Completer<MarketRow>();
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      expect(chat.threadLoading, isTrue);
      expect(chat.gapStartId, 51);
      expect(
        port.calls
            .skip(start)
            .where((c) => c.$1 == 'history')
            .single
            .$2['before'],
        51,
      );
      port.historyGate = null;
      gate.complete(port.page(51));
      await _settle(tester);
      expect(chat.gapStartId, isNull);
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      expect(chat.hasGap, isFalse);
      expect(chat.thread.map((m) => m['id']), [
        for (var id = 6; id <= 250; id++) id,
      ]);
      chat.setVisible(false); // Stop the periodic timer.
    });

    testWidgets('periodic $failure does not invalidate an admitted run', (
      tester,
    ) async {
      final port = _Port(failure)..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(port.pushes.close);
      await chat.open('p1');
      chat.setVisible(true);
      await tester.pump(const Duration(seconds: 119));
      port.addThrough(30);
      final gate = port.historyGate = Completer<MarketRow>();
      final pending = chat.catchUp();
      expect(chat.hasGap, isFalse);
      expect(chat.gapStartId, isNull);
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(chat.gapStartId, isNull);
      chat.setVisible(true); // Repeated visibility is not another outage.
      port.historyGate = null;
      final settledGaps = <bool>[];
      chat.addListener(() {
        if (!chat.threadLoading) settledGaps.add(chat.hasGap);
      });
      gate.complete(port.page());
      await pending;
      await _settle(tester);
      expect(chat.hasGap, isFalse);
      expect(chat.thread.last['id'], 30);
      expect(settledGaps, isNotEmpty);
      expect(settledGaps, everyElement(isFalse));
      chat.setVisible(false); // Stop the periodic timer.
    });
  }

  testWidgets('threadRecovering tick resumes partial gap without refreezing', (
    tester,
  ) async {
    final port = _Port('marketplace.reauthorize_required')..addThrough(25);
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    chat.setVisible(true);
    port.addThrough(250);
    await chat.catchUp();
    port.failHistory = true;
    await chat.loadOlder();
    expect(chat.threadRecovering, isTrue);
    expect(chat.gapStartId, 51);
    port.failHistory = false;
    final start = port.calls.length;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    final reads = port.calls
        .skip(start)
        .where((c) => c.$1 == 'history')
        .toList();
    expect(reads.first.$2['before'], 51);
    expect(reads, hasLength(2)); // One round fills the remaining proven gap.
    expect(chat.gapStartId, isNull);
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(chat.hasGap, isFalse);
    chat.setVisible(false); // Stop the periodic timer.
  });

  testWidgets('queued reopen hides fallback until failed history stops', (
    tester,
  ) async {
    final port = CatchUpPort()..addThrough(25);
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    await chat.open('p1');
    final gate = port.listGate = Completer<MarketRow>();
    final pending = chat.catchUp();
    expect(chat.hasGap, isFalse);
    expect(chat.threadLoading, isFalse);
    expect(chat.gapStartId, isNull);
    port.failure = 'fixture.history_failed';
    gate.complete({'rows': []});
    await pending;
    expect(chat.threadLoading, isFalse);
    expect(chat.hasGap, isFalse);
    expect(chat.gapStartId, isNull);
    expect(chat.threadFailed, isTrue);
    port.failure = null;
    port.listGate = null;
    await chat.close();
    final history = port.historyGate = Completer<MarketRow>();
    final reopened = chat.open('p1');
    expect(chat.gapStartId, isNull);
    history.complete(port.page());
    await reopened;
    expect(chat.hasGap, isFalse);
  });
}

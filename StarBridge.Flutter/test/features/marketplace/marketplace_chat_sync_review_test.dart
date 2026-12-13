import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

class _Port extends CatchUpPort {
  bool readOnly = false, unavailable = false;
  bool emptyOlder = false, emptyLatest = false;
  Completer<MarketRow>? unreadGate;
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'history' &&
        (input['before'] == null ? emptyLatest : emptyOlder)) {
      calls.add((op, input));
      return {'rows': <MarketRow>[]};
    }
    if (op == 'unread' && unreadGate != null) {
      calls.add((op, input));
      final gate = unreadGate!;
      unreadGate = null;
      return gate.future;
    }
    if (readOnly && op == 'focus' || unavailable && op == 'history') {
      calls.add((op, input));
      throw MarketplaceTradeError(
        readOnly && op == 'focus'
            ? 'marketplace.reauthorize_required'
            : 'account.credential_temporarily_unavailable',
      );
    }
    return super.chat(op, input);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump();
  }
}

MarketplaceChatController _chat(_Port port) {
  final chat = MarketplaceChatController(port);
  addTearDown(chat.dispose);
  addTearDown(port.pushes.close);
  return chat;
}

void _push(_Port port) => port.pushes.add({
  'kind': 'message',
  'ref': 'p1',
  'message': port.messages.last,
});

void _all(MarketplaceChatController chat, int lo, int hi) {
  expect(
    chat.thread.map((m) => m['id']).toSet().containsAll([
      for (var id = lo; id <= hi; id++) id,
    ]),
    isTrue,
    reason: 'No message in $lo..$hi may be lost',
  );
  expect(chat.hasGap, isFalse);
}

void main() {
  testWidgets('1 queued catch-up plus live push loses no messages', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.loadConversations();
    await chat.open('p1');
    final gate = port.listGate = Completer<MarketRow>();
    port.addThrough(70);
    port.pushes.add({'kind': 'resync'});
    port.addThrough(71);
    _push(port);
    port.listGate = null;
    gate.complete({
      'rows': [
        {'ref': 'p1', 'unread': 0},
      ],
    });
    await _settle(tester);
    _all(chat, 6, 71);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('2 late unread login refusal cannot block recovered reads', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.updateAccountPhase(TradeChatAccountPhase.recovering);
    await chat.open('p1');
    final gate = port.unreadGate = Completer<MarketRow>();
    final pending = chat.loadUnread();
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    await _settle(tester);
    gate.completeError(
      const MarketplaceTradeError('marketplace.sign_in_required'),
    );
    await pending;
    port.addThrough(70);
    final lists = port.count('conversations');
    await chat.catchUp();
    expect(port.count('conversations'), lists + 1);
    _all(chat, 6, 70);
  });

  testWidgets('3 same account recovery retains and catches up its thread', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    await chat.loadConversations();
    await chat.open('p1');
    chat.updateAccountPhase(TradeChatAccountPhase.recovering);
    expect(chat.openRef, 'p1');
    expect(chat.thread, hasLength(20));
    expect(chat.conversations, isNotEmpty);
    port.addThrough(70);
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    await _settle(tester);
    _all(chat, 6, 70);
  });

  testWidgets('4 background resync then push still catches up on return', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.loadConversations();
    await chat.open('p1');
    chat.setVisible(true);
    chat.didChangeAppLifecycleState(AppLifecycleState.paused);
    port.addThrough(70);
    port.pushes.add({'kind': 'resync'});
    port.addThrough(71);
    _push(port);
    chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await _settle(tester);
    _all(chat, 6, 71);
    chat.setVisible(false);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('5 older load before catch-up and reopen loses no messages', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.loadConversations();
    await chat.open('p1');
    final gate = port.listGate = Completer<MarketRow>();
    port.addThrough(60);
    port.pushes.add({'kind': 'resync'});
    port.addThrough(61);
    _push(port);
    await chat.loadOlder();
    await chat.open('other');
    await chat.open('p1');
    port.listGate = null;
    gate.complete({
      'rows': [
        {'ref': 'p1', 'unread': 0},
      ],
    });
    await _settle(tester);
    _all(chat, 6, 61);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    '6 read-only old paging across background and failure cannot exhaust a new gap',
    (tester) async {
      final port = _Port()
        ..readOnly = true
        ..addThrough(25);
      final chat = _chat(port);
      await chat.loadConversations();
      await chat.open('p1');
      chat.setVisible(true);
      port.addThrough(250);
      await chat.catchUp();
      final oldPage = port.page(51);
      final gate = port.historyGate = Completer<MarketRow>();
      final pending = chat.loadOlder();
      chat.didChangeAppLifecycleState(AppLifecycleState.paused);
      port.addThrough(500);
      port.pushes.add({'kind': 'resync'});
      port.unavailable = true;
      chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await _settle(tester);
      port.historyGate = null;
      gate.complete(oldPage);
      await pending;
      await _settle(tester);
      expect(
        chat.thread.any((m) => m['id'] == 31),
        isFalse,
        reason: 'The old paging response crossed an interruption',
      );
      port.unavailable = false;
      await chat.retryHistory();
      for (var i = 0; i < 40 && chat.hasGap; i++) {
        await chat.loadOlder();
      }
      _all(chat, 6, 500);
      chat.setVisible(false);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('7 unconfirmed empty thread pages all 25 offline messages', (
    tester,
  ) async {
    final port = _Port();
    final chat = _chat(port);
    await chat.open('p1');
    expect(chat.thread, isEmpty);
    expect(chat.threadEnd, isFalse);
    expect(chat.threadFailed, isFalse);
    port.addThrough(25);
    await chat.catchUp();
    expect(chat.threadEnd, isFalse);
    await chat.loadOlder();
    _all(chat, 1, 25);
    expect(chat.threadEnd, isTrue);
  });

  testWidgets('8 empty older gap page is not proof and retries next tick', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.open('p1');
    chat.setVisible(true);
    port.addThrough(70);
    port.emptyOlder = true;
    final started = port.count('history');
    await chat.catchUp();
    expect(port.count('history'), started + 2);
    expect(chat.hasGap, isTrue);
    expect(chat.gapStartId, 51);
    expect(chat.threadEnd, isFalse);
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(port.count('history'), started + 2);
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(port.count('history'), started + 3);
    expect(chat.gapStartId, 51);
    port.emptyOlder = false;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    // The tick after an empty page reads one older page; the next tick finishes.
    expect(port.count('history'), started + 4);
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    _all(chat, 6, 70);
    chat.setVisible(false);
  });

  testWidgets('9 empty latest preserves gap and stale until normal response', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.open('p1');
    chat.setVisible(true);
    port.addThrough(70);
    port.emptyOlder = true;
    await chat.catchUp();
    port.emptyOlder = false;
    port.emptyLatest = true;
    await chat.catchUp();
    expect(chat.hasGap, isTrue);
    expect(chat.gapStartId, 51);
    expect(chat.threadEnd, isFalse);
    expect(chat.threadFailed, isTrue);
    expect(chat.thread, hasLength(40));
    final started = port.count('history');
    await tester.pump();
    expect(port.count('history'), started);
    // A tick must still request latest: the empty response did not clear stale.
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(port.count('history'), started + 1);
    expect(
      port.calls.where((c) => c.$1 == 'history').last.$2['before'],
      isNull,
    );
    expect(chat.threadFailed, isTrue);
    port.emptyLatest = false;
    await chat.retryHistory();
    expect(port.count('history'), started + 4);
    expect(
      port.calls
          .where((c) => c.$1 == 'history')
          .toList()[started + 1]
          .$2['before'],
      isNull,
    );
    _all(chat, 6, 70);
    expect(chat.threadFailed, isFalse);
    chat.setVisible(false);
  });

  testWidgets('empty gap pauses automatic paging but manual paging can retry', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.open('p1');
    port.addThrough(70);
    port.emptyOlder = true;
    await chat.catchUp();
    final started = port.count('history');
    expect(chat.canAutoLoadOlder, isFalse);
    for (var i = 0; i < 3; i++) {
      await chat.loadOlder(automatic: true);
    }
    expect(port.count('history'), started);
    expect(chat.gapStartId, 51);
    port.emptyOlder = false;
    await chat.loadOlder();
    expect(port.count('history'), started + 1);
    expect(chat.gapStartId, 31);
    expect(chat.canAutoLoadOlder, isTrue);
    await chat.loadOlder();
    _all(chat, 6, 70);
  });

  testWidgets(
    'empty older single interval pauses scroll but manual retry keeps cursor',
    (tester) async {
      final port = _Port()..addThrough(25);
      final chat = _chat(port);
      await chat.open('p1');
      chat.setVisible(true);
      port.emptyOlder = true;
      await chat.loadOlder();
      expect(chat.threadEnd, isFalse);
      expect(chat.canAutoLoadOlder, isFalse);
      expect(chat.thread, hasLength(20));
      final started = port.count('history');
      await chat.loadOlder();
      expect(port.count('history'), started + 1);
      expect(port.calls.where((c) => c.$1 == 'history').last.$2['before'], 6);
      await chat.loadOlder(automatic: true);
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      // The tick is the newest-page check, not a retry of the empty older page.
      expect(port.count('history'), started + 2);
      expect(
        port.calls.where((c) => c.$1 == 'history').last.$2['before'],
        isNull,
      );
      await chat.catchUp();
      expect(chat.threadEnd, isFalse);
      await chat.loadOlder();
      expect(chat.threadEnd, isFalse);
      expect(chat.canAutoLoadOlder, isFalse);
      await chat.close();
      await chat.open('p1');
      expect(chat.threadEnd, isFalse);
      port.emptyOlder = false;
      await chat.loadOlder();
      _all(chat, 1, 25);
      expect(chat.threadEnd, isTrue);
      chat.setVisible(false);
    },
  );

  testWidgets('first empty latest stays stale after push and retries on tick', (
    tester,
  ) async {
    final port = _Port()
      ..addThrough(70)
      ..emptyLatest = true;
    final chat = _chat(port);
    await chat.loadConversations();
    chat.setVisible(true);
    await chat.open('p1');
    expect(chat.thread, isEmpty);
    expect(chat.threadFailed, isFalse);
    expect(chat.threadEnd, isFalse);
    port.addThrough(71);
    _push(port);
    final started = port.count('history');
    await _settle(tester);
    expect(port.count('history'), started, reason: 'No immediate retry loop');
    port.emptyLatest = false;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(port.count('history'), started + 1);
    expect(
      port.calls.where((c) => c.$1 == 'history').last.$2['before'],
      isNull,
    );
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 52; id <= 71; id++) id,
    ]);
    expect(chat.threadEnd, isFalse);
    for (var i = 0; i < 4 && !chat.threadEnd; i++) {
      await chat.loadOlder();
    }
    _all(chat, 1, 71);
    expect(chat.threadEnd, isTrue);
    chat.setVisible(false);
  });

  testWidgets('truly empty latest retries once per tick without error', (
    tester,
  ) async {
    final port = _Port();
    final chat = _chat(port);
    await chat.loadConversations();
    chat.setVisible(true);
    await chat.open('p1');
    final started = port.count('history');
    await _settle(tester);
    expect(port.count('history'), started);
    for (var tick = 1; tick <= 2; tick++) {
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      expect(port.count('history'), started + tick);
      expect(chat.thread, isEmpty);
      expect(chat.threadFailed, isFalse);
      expect(chat.threadEnd, isFalse);
    }
    await chat.loadOlder();
    expect(port.count('history'), started + 3);
    expect(chat.threadFailed, isFalse);
    chat.setVisible(false);
  });

  testWidgets('unopened cached push returns only when its history is paged', (
    tester,
  ) async {
    final port = _Port()..addThrough(1);
    final chat = _chat(port);
    await chat.loadConversations();
    _push(port);
    port.addThrough(70);
    final gate = port.historyGate = Completer<MarketRow>();
    final pending = chat.open('p1');
    await _settle(tester);
    port.addThrough(71);
    _push(port);
    port.historyGate = null;
    gate.complete(port.page(71));
    await pending;
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 51; id <= 71; id++) id,
    ]);
    expect(chat.threadEnd, isFalse);
    for (var i = 0; i < 3; i++) {
      await chat.loadOlder();
    }
    _all(chat, 1, 71);
  });

  testWidgets('three intervals expose every gap and prune only unproven rows', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.open('p1');
    port.addThrough(70);
    port.emptyOlder = true;
    await chat.catchUp();
    port.addThrough(121);
    // Freeze a third newest page at 120; the newer push must survive it.
    final gate = port.historyGate = Completer<MarketRow>();
    final pending = chat.catchUp();
    await _settle(tester);
    for (final id in [40, 90, 121]) {
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': port.messages[id - 1],
      });
    }
    port.historyGate = null;
    gate.complete(port.page(121));
    await pending;
    expect(chat.gapStartIds, {51, 101});
    expect(chat.gapStartId, 101);
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 6; id <= 25; id++) id,
      for (var id = 51; id <= 70; id++) id,
      for (var id = 101; id <= 121; id++) id,
    ]);
    port.emptyOlder = false;
    await chat.loadOlder();
    expect(chat.gapStartIds, {51, 81});
    await chat.loadOlder();
    expect(chat.gapStartIds, {51});
    await chat.loadOlder();
    expect(chat.gapStartIds, {31});
    await chat.loadOlder();
    expect(chat.gapStartIds, isEmpty);
    _all(chat, 6, 121);
  });
}

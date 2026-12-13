import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_periodic_test.dart' show PeriodicPort;

class _UnreadPort extends PeriodicPort {
  int unread = 3;
  String? focusFailure;
  bool failNewestHistory = false;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    // Keep failure scoped to history so directory/unread reconciliation still
    // succeeds and cannot mask an erroneous pre-history focus/read.
    if (op == 'history') {
      if (failNewestHistory && input['before'] == null) {
        calls.add((op, input));
        throw MarketplaceTradeError('marketplace.network_error');
      }
      return super.chat(op, input);
    }
    calls.add((op, input));
    if (op == 'focus' && focusFailure != null) {
      throw MarketplaceTradeError(focusFailure!);
    }
    if (op == 'conversations') {
      return {
        'rows': [
          {'ref': 'p1', 'name': 'Fixture', 'unread': unread},
        ],
      };
    }
    if (op == 'unread') return {'count': unread};
    if (op == 'read') {
      unread = 0;
      return {'confirmed': true};
    }
    return {};
  }
}

void main() {
  Future<void> tick(WidgetTester tester) async {
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
  }

  MarketplaceChatController controller(PeriodicPort port) {
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(() => unawaited(port.pushes.close()));
    addTearDown(() => chat.setVisible(false));
    return chat;
  }

  testWidgets('stale empty-page cursor cannot skip a new real gap', (
    tester,
  ) async {
    final port = PeriodicPort()..addThrough(20);
    final chat = controller(port)..setVisible(true);
    await chat.open('p1');
    expect(chat.thread.map((row) => row['id']), [
      for (var id = 1; id <= 20; id++) id,
    ]);
    port.emptyOlder = true;
    await chat.loadOlder();
    expect(port.cursors, [null, 1]);
    expect(chat.canAutoLoadOlder, isFalse);
    expect(chat.threadEnd, isFalse);

    port.emptyOlder = false;
    port.addThrough(60);
    await tick(tester);
    expect(port.cursors, [null, 1, null]);
    expect(chat.hasGap, isTrue);
    final currentGapCursor = chat.threadSegments.last.messages.first['id'];
    expect(currentGapCursor, 41);
    expect(chat.gapStartId, currentGapCursor);

    // Bound the loop so a regression fails instead of ticking indefinitely.
    for (var i = 0; i < 10 && chat.hasGap; i++) {
      final gapCursor = chat.gapStartId;
      final start = port.cursors.length;
      await tick(tester);
      expect(port.cursors[start], gapCursor);
    }
    expect(port.cursors, [null, 1, null, 41]);
    expect(chat.hasGap, isFalse);
    expect(chat.gapStartId, isNull);
    expect(chat.thread.map((row) => row['id']), [
      for (var id = 1; id <= 60; id++) id,
    ]);
    chat.setVisible(false);
  });

  testWidgets('T3 reopen waits for new history despite cached coverage', (
    tester,
  ) async {
    final port = _UnreadPort()..addThrough(20);
    final chat = controller(port)..setVisible(true);
    await chat.loadConversations();
    await chat.loadUnread();
    await chat.open('p1');
    expect(chat.thread, hasLength(20));
    expect(chat.threadUnconfirmed, isFalse);
    expect(port.count('read'), 0);
    chat.activity.userActivity();
    await tester.pumpAndSettle();
    expect(chat.unread, 0);
    await chat.close();

    // Only the server receives this message; no push reaches the client.
    port.addThrough(21);
    port.unread = 1;
    await chat.loadConversations();
    await chat.loadUnread();
    expect(chat.conversations.single['unread'], 1);
    final focusBefore = port.count('focus'); // Includes close's focus clear.
    final readBefore = port.count('read');
    port.failure = 'marketplace.network_error';
    await chat.open('p1');
    expect(chat.thread, hasLength(20));
    expect(chat.thread.any((row) => row['id'] == 21), isFalse);
    expect(chat.threadFailed, isTrue);
    expect(port.count('focus'), focusBefore);
    expect(port.count('read'), readBefore);
    expect(chat.unread, 1);
    expect(chat.openConversation?['unread'], 1);
    for (var i = 0; i < 2; i++) {
      final historyBefore = port.count('history');
      await tick(tester);
      expect(port.count('history'), historyBefore + 1);
      expect(port.cursors.last, isNull);
      expect(chat.threadFailed, isTrue);
      expect(port.count('focus'), focusBefore);
      expect(port.count('read'), readBefore);
      expect(chat.unread, 1);
      expect(chat.openConversation?['unread'], 1);
    }

    final recoveryStart = port.calls.length;
    port.failure = null;
    await tick(tester);
    expect(chat.threadFailed, isFalse);
    expect(chat.thread.last['id'], 21);
    expect(port.calls.skip(recoveryStart).map((call) => call.$1), [
      'conversations',
      'unread',
      'history',
      'focus',
    ]);
    expect(port.count('focus'), focusBefore + 1);
    expect(port.count('read'), readBefore);
    expect(chat.unread, 1);
    chat.activity.userActivity();
    await tester.pumpAndSettle();
    expect(port.count('read'), readBefore + 1);
    expect(chat.unread, 0);
    expect(chat.openConversation?['unread'], 0);
    await tick(tester);
    expect(port.count('focus'), focusBefore + 1);
    expect(port.count('read'), readBefore + 1);
    chat.setVisible(false);
  });

  testWidgets(
    'T4 a successful gap-only page cannot release pending read marks',
    (tester) async {
      final port = _UnreadPort()
        ..addThrough(25)
        ..focusFailure = 'account.credential_temporarily_unavailable';
      final chat = controller(port)..setVisible(true);
      await chat.loadConversations();
      await chat.loadUnread();
      await chat.open('p1');
      port.addThrough(250);
      await chat.catchUp();
      expect(chat.hasGap, isTrue);
      expect(chat.gapStartId, 51);
      expect(port.count('read'), 0);

      // Pause this gap so periodic repair alternates newest and older pages.
      port.emptyOlder = true;
      await chat.loadOlder();
      expect(port.cursors.last, 51);
      port.focusFailure = null;
      port.failNewestHistory = true;
      final focusBefore = port.count('focus');
      await tick(tester);
      expect(port.cursors.last, isNull);
      expect(chat.threadFailed, isTrue);
      expect(port.count('focus'), focusBefore);
      expect(port.count('read'), 0);
      expect(chat.unread, 3);
      expect(chat.openConversation?['unread'], 3);

      port.emptyOlder = false;
      final olderStart = port.calls.length;
      await chat.loadOlder();
      expect(port.calls.skip(olderStart).map((call) => call.$1), ['history']);
      expect(port.cursors.last, 51);
      expect(chat.threadFailed, isFalse);
      expect(chat.gapStartId, 31); // The older page really was applied.
      expect(port.count('focus'), focusBefore);
      expect(port.count('read'), 0);
      expect(chat.unread, 3);
      expect(chat.openConversation?['unread'], 3);
      chat.setVisible(false);
    },
  );

  testWidgets(
    'T5 accepted empty first page focuses; only real input clears unread',
    (tester) async {
      final port = _UnreadPort();
      final chat = controller(port)..setVisible(true);
      await chat.loadConversations();
      await chat.loadUnread();
      expect(chat.unread, 3);
      final start = port.calls.length;
      await chat.open('p1');
      expect(port.cursors, [null]);
      expect(chat.thread, isEmpty);
      expect(chat.threadFailed, isFalse);
      expect(port.calls.skip(start).map((call) => call.$1), [
        'history',
        'focus',
      ]);
      expect(port.count('focus'), 1);
      expect(port.count('read'), 0);
      chat.activity.userActivity();
      await tester.pumpAndSettle();
      expect(port.count('read'), 1);
      expect(chat.unread, 0);
      expect(chat.openConversation?['unread'], 0);
      chat.setVisible(false);
    },
  );

  testWidgets('ticks preserve unread until the first successful history', (
    tester,
  ) async {
    final port = _UnreadPort()
      ..addThrough(20)
      ..failure = 'marketplace.network_error';
    final chat = controller(port);
    await chat.loadConversations();
    await chat.loadUnread();
    await chat.open('p1');
    expect(chat.threadFailed, isTrue);
    expect(chat.thread, isEmpty);
    expect(chat.threadUnconfirmed, isTrue);
    expect(chat.unread, 3);
    final focusBefore = port.count('focus');
    final readBefore = port.count('read');
    expect(focusBefore, 0);
    expect(readBefore, 0);

    // The open controller is initially hidden, with focus still pending.
    final callsBeforeHiddenTick = port.calls.length;
    await tick(tester);
    expect(port.calls, hasLength(callsBeforeHiddenTick));
    expect(port.count('focus'), focusBefore);
    expect(port.count('read'), readBefore);
    expect(chat.unread, 3);

    chat.setVisible(true);
    await tick(tester);
    expect(port.cursors, [null, null]);
    expect(chat.threadFailed, isTrue);
    expect(chat.thread, isEmpty);
    expect(port.count('focus'), focusBefore);
    expect(port.count('read'), readBefore);
    expect(chat.unread, 3);
    expect(chat.openConversation?['unread'], 3);

    final recoveryStart = port.calls.length;
    port.failure = null;
    await tick(tester);
    expect(chat.threadFailed, isFalse);
    expect(chat.threadUnconfirmed, isFalse);
    expect(chat.thread, hasLength(20));
    expect(port.count('focus'), focusBefore + 1);
    expect(port.count('read'), readBefore);
    expect(port.calls.skip(recoveryStart).map((call) => call.$1), [
      'conversations',
      'unread',
      'history',
      'focus',
    ]);
    expect(chat.unread, 3);
    chat.activity.userActivity();
    await tester.pumpAndSettle();
    expect(port.count('read'), readBefore + 1);
    expect(chat.unread, 0);
    expect(chat.openConversation?['unread'], 0);

    await tick(tester);
    expect(port.count('focus'), focusBefore + 1);
    expect(port.count('read'), readBefore + 1);
    expect(chat.unread, 0);
    chat.setVisible(false);
  });
}

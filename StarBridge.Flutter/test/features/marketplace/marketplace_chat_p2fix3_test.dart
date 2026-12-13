import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_periodic_test.dart' show PeriodicPort;

class _Port extends PeriodicPort {
  int unread = 3, temporaryFocusErrors = 0;
  bool failOlder = false;
  Completer<MarketRow>? focusGate;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'history') {
      if (failOlder && input['before'] != null) {
        calls.add((op, input));
        throw const MarketplaceTradeError('marketplace.network_error');
      }
      return super.chat(op, input);
    }
    calls.add((op, input));
    if (op == 'focus' && input['ref'] != null) {
      if (temporaryFocusErrors > 0) {
        temporaryFocusErrors--;
        throw const MarketplaceTradeError(
          'account.credential_temporarily_unavailable',
        );
      }
      if (focusGate case final gate?) return gate.future;
    }
    if (op == 'conversations') return listGate?.future ?? directory();
    if (op == 'unread') return {'count': unread};
    if (op == 'read') {
      unread = 0;
      return {'confirmed': true};
    }
    return {};
  }

  MarketRow directory() => {
    'rows': [
      {'ref': 'p1', 'unread': unread},
      {'ref': 'p2', 'unread': unread},
    ],
  };
  List<Object?> get focuses => [
    for (final call in calls)
      if (call.$1 == 'focus') call.$2['ref'],
  ];
}

void main() {
  MarketplaceChatController controller(_Port port) {
    final chat = MarketplaceChatController(port)..setVisible(true);
    addTearDown(chat.dispose);
    addTearDown(() => unawaited(port.pushes.close()));
    addTearDown(() => chat.setVisible(false));
    return chat;
  }

  testWidgets('pending focus gets newest before a repeatedly failing gap', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = controller(port);
    await chat.open('p1');
    await chat.close();
    port.addThrough(250);
    port.temporaryFocusErrors = 1;
    port.failOlder = true;
    await chat.loadConversations();
    await chat.open('p1');
    expect(chat.hasGap, isTrue);
    expect(port.count('read'), 0);
    final cursor = port.cursors.last;
    expect(cursor, isNotNull);
    final start = port.calls.length;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
    final calls = port.calls.skip(start).toList();
    expect(calls.where((c) => c.$1 == 'history').map((c) => c.$2['before']), [
      null,
      cursor,
    ]);
    expect(calls.map((c) => c.$1), [
      'conversations',
      'unread',
      'history',
      'focus',
      'history',
    ]);
    expect(port.count('read'), 0);
    expect(chat.openConversation?['unread'], 3);
    chat.activity.userActivity();
    await tester.pumpAndSettle();
    expect(chat.openConversation?['unread'], 0);
    expect(chat.hasGap, isTrue);
    chat.setVisible(false);
  });

  for (final inFlight in [false, true]) {
    testWidgets('switch releases A before gated B (in flight: $inFlight)', (
      tester,
    ) async {
      final port = _Port()..addThrough(1);
      final chat = controller(port);
      if (inFlight) port.focusGate = Completer();
      final a = chat.open('p1');
      await tester.pump();
      expect(port.focuses, ['p1']);
      port.historyGate = Completer();
      final b = chat.open('p2');
      await tester.pump();
      if (inFlight) {
        // The release must wait for the transport, then precede B's focus.
        expect(port.focuses, ['p1']);
        port.focusGate!.complete({});
        port.focusGate = null;
      }
      await a;
      await tester.pump();
      expect(port.focuses, ['p1', null]);
      expect(chat.openRef, 'p2');
      port.historyGate!.complete(port.page());
      await b;
      expect(port.focuses, ['p1', null, 'p2']);
      chat.setVisible(false);
    });
  }

  for (final duringFocus in [false, true]) {
    testWidgets(
      'pause during ${duringFocus ? 'focus' : 'history'} keeps subscription only',
      (tester) async {
        final port = _Port()..addThrough(1);
        final chat = controller(port);
        await chat.loadConversations();
        final gate = Completer<MarketRow>();
        if (duringFocus) {
          port.focusGate = gate;
        } else {
          port.historyGate = gate;
        }
        final opening = chat.open('p1');
        await tester.pump();
        expect(port.count('focus'), duringFocus ? 1 : 0);
        chat.didChangeAppLifecycleState(AppLifecycleState.paused);
        port.focusGate = port.historyGate = null;
        gate.complete(duringFocus ? {} : port.page());
        await opening;
        expect(port.count('focus'), duringFocus ? 1 : 0);
        expect(port.count('read'), 0);
        final start = port.calls.length;
        chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(port.calls.skip(start).map((c) => c.$1), [
          'conversations',
          'unread',
          'history',
          'focus',
        ]);
        expect(port.cursors.last, isNull);
        expect(port.count('read'), 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.count('read'), 1);
        expect(chat.openConversation?['unread'], 0);
        chat.setVisible(false);
      },
    );
  }

  for (final empty in [false, true]) {
    testWidgets(
      'late list never authorizes read without input (empty: $empty)',
      (tester) async {
        final port = _Port();
        if (!empty) port.addThrough(1);
        final chat = controller(port);
        port.listGate = Completer();
        final listing = chat.loadConversations();
        await chat.open('p1');
        expect(port.focuses, ['p1']);
        expect(chat.openConversation, isNull);
        expect(port.count('read'), 0);
        port.listGate!.complete(port.directory());
        await listing;
        await tester.pump();
        expect(port.count('read'), 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.count('read'), 1);
        expect(chat.openConversation?['unread'], 0);
        port.listGate = null;
        await chat.loadConversations();
        expect(port.count('read'), 1);
        expect(port.focuses, ['p1']);
        chat.setVisible(false);
      },
    );
  }
}

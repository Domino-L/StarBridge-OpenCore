import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

class _WriteRefusedPort extends CatchUpPort {
  _WriteRefusedPort(
    this.refusedOperation, {
    this.code = 'marketplace.reauthorize_required',
  });
  final String refusedOperation;
  final String code;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == refusedOperation) {
      calls.add((op, input));
      throw MarketplaceTradeError(code);
    }
    if (op == 'conversations' &&
        refusedOperation == 'read' &&
        failure == null) {
      calls.add((op, input));
      return {
        'rows': [
          {'ref': 'p1', 'name': 'Fixture', 'unread': 3},
        ],
      };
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
  testWidgets('mark-read forbidden preserves paging and manual retry timer', (
    tester,
  ) async {
    final port = _WriteRefusedPort('read', code: 'marketplace.forbidden')
      ..addThrough(25);
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(() => chat.setVisible(false));
    addTearDown(() => unawaited(port.pushes.close()));
    chat.setVisible(true);
    await chat.loadConversations();
    await chat.open('p1');
    expect(port.count('read'), 0);
    chat.activity.userActivity();
    await _settle(tester);
    expect(chat.focusReadError, 'marketplace.forbidden');
    await chat.loadOlder();
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 1; id <= 25; id++) id,
    ]);
    chat.setVisible(true);
    port.failure = 'marketplace.forbidden';
    await chat.catchUp();
    final blocked = port.calls.length;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    expect(port.calls.length, blocked);
    port.failure = null;
    await chat.retryHistory();
    port.addThrough(30);
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await _settle(tester);
    expect(chat.thread.last['id'], 30);
    expect(port.count('read'), 1);
    chat.setVisible(false);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'P1D resync while unfocused freezes anchor until resume catch-up',
    (tester) async {
      final port = CatchUpPort()..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(() => chat.setVisible(false));
      addTearDown(() => unawaited(port.pushes.close()));

      await chat.loadConversations();
      await chat.open('p1');
      chat.setVisible(true);
      chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
      final calls = port.calls.length;
      port.addThrough(70);
      port.pushes.add({'kind': 'resync'});
      port.addThrough(71);
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': port.messages.last,
      });
      await _settle(tester);
      expect(port.calls.skip(calls).where((c) => c.$1 != 'unread'), isEmpty);
      chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await _settle(tester);
      expect(chat.thread.map((m) => m['id']), [
        for (var id = 6; id <= 71; id++) id,
      ]);
      expect(chat.hasGap, isFalse);
      expect(port.count('history'), 4); // Initial page + three catch-up pages.
      chat.setVisible(false);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('P1D focus/read write refusal shows hint and preserves reads', (
    tester,
  ) async {
    for (final operation in ['focus', 'read']) {
      final port = _WriteRefusedPort(operation)..addThrough(25);
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(() => chat.setVisible(false));
      addTearDown(() => unawaited(port.pushes.close()));
      chat.setVisible(true);
      await chat.loadConversations();
      await chat.open('p1');
      if (operation == 'read') {
        expect(port.count('read'), 0);
        chat.activity.userActivity();
        await _settle(tester);
      }
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: MarketplaceTradeChatView(chat, header: const Text('Chat')),
          ),
          InteractionSuite.scan,
        ),
      );
      await _settle(tester);
      expect(chat.focusReadError, 'marketplace.reauthorize_required');
      expect(find.text('交易消息需要 SCM 授权更新后才能使用。'), findsOneWidget);
      expect(chat.threadFailed, isFalse);
      final lists = port.count('conversations');
      final unread = port.count('unread');
      port.addThrough(30);
      // A periodic round still reads the directory and unread count.
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      expect(port.count('conversations'), lists + 1);
      expect(port.count('unread'), unread + 1);
      await chat.catchUp();
      expect(chat.thread.last['id'], 30);
      expect(port.count(operation), 1);
      expect(port.count('focus'), 1);
      // An actual read refusal must still block subsequent automatic work.
      port.failure = 'marketplace.reauthorize_required';
      await chat.catchUp();
      final refused = port.calls.length;
      await chat.catchUp();
      expect(port.calls.length, refused);
      expect(chat.failed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

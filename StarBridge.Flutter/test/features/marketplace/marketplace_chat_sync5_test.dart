import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_chat_catchup_test.dart' show CatchUpPort;
import 'marketplace_chat_thread_log_test.dart' show page;

MarketplaceChatController _controller(CatchUpPort port) {
  final chat = MarketplaceChatController(port);
  addTearDown(chat.dispose);
  addTearDown(port.pushes.close);
  return chat;
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
  }
}

Future<void> _tick(WidgetTester tester) async {
  await tester.pump(MarketplaceChatController.reconciliationInterval);
  await _flush(tester);
}

void main() {
  test(
    'push above a short history stays visible without covering lost rows',
    () {
      final log = TradeChatThreadLog()..apply(page(1, 5));
      log.merge({'id': 8});
      expect(log.covered, [(lo: 0, hi: 5)]);
      expect(log.messages.map((row) => row['id']), [1, 2, 3, 4, 5, 8]);
      expect(log.end, isTrue);
      expect(log.hasGap, isFalse); // An ID jump alone is not a gap.
      log.apply(page(1, 8));
      expect(log.covered, [(lo: 0, hi: 8)]);
      expect(log.messages.map((row) => row['id']), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(log.hasGap, isFalse);
      expect(log.stale, isFalse);
    },
  );

  testWidgets(
    'tick repairs lost rows even after a live push on an ended thread',
    (tester) async {
      final port = CatchUpPort()..addThrough(5);
      final chat = _controller(port);
      await chat.loadConversations();
      await chat.open('p1');
      chat.setVisible(true);
      final started = port.count('history');
      port.addThrough(8);
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': port.messages.last,
      });
      expect(chat.thread.map((row) => row['id']), [1, 2, 3, 4, 5, 8]);
      expect(chat.threadEnd, isTrue);
      await _tick(tester);
      expect(port.count('history'), started + 1);
      expect(
        port.calls.where((c) => c.$1 == 'history').last.$2['before'],
        isNull,
      );
      expect(chat.thread.map((row) => row['id']), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(chat.hasGap, isFalse);
      expect(chat.threadEnd, isTrue);
      chat.setVisible(false);
    },
  );

  testWidgets('each tick reads one page and fills a disjoint burst by cursor', (
    tester,
  ) async {
    final port = CatchUpPort()..addThrough(5);
    final chat = _controller(port);
    await chat.loadConversations();
    await chat.open('p1');
    chat.setVisible(true);
    final started = port.count('history');
    port.addThrough(50);
    port.pushes.add({
      'kind': 'message',
      'ref': 'p1',
      'message': port.messages.last,
    });
    expect(chat.hasGap, isFalse);
    await _tick(tester);
    expect(port.count('history'), started + 1);
    expect(chat.hasGap, isTrue);
    expect(chat.gapStartIds, {31});
    expect(chat.threadEnd, isFalse);
    // A thread with a gap repairs along the cursor in one bounded batch.
    await _tick(tester);
    expect(port.count('history'), started + 3);
    expect(port.calls.where((c) => c.$1 == 'history').last.$2['before'], 11);
    expect(chat.hasGap, isFalse);
    expect(chat.threadEnd, isTrue);
    expect(chat.thread.map((row) => row['id']), [
      for (var id = 1; id <= 50; id++) id,
    ]);
    chat.setVisible(false);
  });

  testWidgets('newest-page tick runs only while visible and foreground', (
    tester,
  ) async {
    final port = CatchUpPort()..addThrough(5);
    final chat = _controller(port);
    await chat.loadConversations();
    await chat.open('p1');
    final started = port.calls.length;
    await _tick(tester);
    expect(port.calls.length, started);
    chat.setVisible(true);
    await _tick(tester);
    expect(port.count('history'), 2);
    chat.didChangeAppLifecycleState(AppLifecycleState.paused);
    final paused = port.calls.length;
    await _tick(tester);
    expect(port.calls.length, paused);
    chat.setVisible(false);
    chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await _flush(tester);
    final hidden = port.calls.length;
    await _tick(tester);
    expect(port.calls.length, hidden);
  });

  testWidgets(
    'hidden earlier cached rows show a hint beside the older button',
    (tester) async {
      size(tester, const Size(1280, 12000));
      final port = CatchUpPort()..addThrough(70);
      final chat = _controller(port);
      await chat.loadConversations();
      await chat.open('p1');
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: MarketplaceTradeChatView(
              chat,
              header: const SizedBox.shrink(),
            ),
          ),
          InteractionSuite.scan,
        ),
      );
      await tester.pumpAndSettle();
      final hint = find.byKey(const Key('trade-chat-hidden-earlier'));
      expect(hint, findsNothing);
      port.pushes.add({
        'kind': 'message',
        'ref': 'p1',
        'message': {'id': 40, 'content': 'hidden push'},
      });
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);
      expect(find.text('更早的消息尚未同步，请向上滚动加载。'), findsOneWidget);
      expect(find.byKey(const Key('trade-chat-older')), findsOneWidget);
      expect(chat.thread.any((row) => row['id'] == 40), isFalse);
      await chat.loadOlder();
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      chat.mergeChatSend('p1', {
        'id': 21,
        'mine': true,
        'content': 'hidden receipt',
      });
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);
      expect(chat.thread.any((row) => row['id'] == 21), isFalse);
      await chat.loadOlder();
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

MarketRow _message(int id, {Object? time, bool mine = false}) => {
  'id': id,
  'content': 'm$id',
  'time': time,
  'mine': mine,
};

List<MarketRow> _page(int lo, int hi) => [
  for (var id = lo; id <= hi; id++)
    _message(id, time: id == 52 ? 0 : id * 1000),
];

void _push(CatchUpPort port, String reference, MarketRow message) =>
    port.pushes.add({'kind': 'message', 'ref': reference, 'message': message});

class _SendPort extends CatchUpPort {
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'send') {
      calls.add((op, input));
      return {'status': 'sent', 'message': _message(1, mine: true)};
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
  test(
    'flat timeline preserves interval order despite inverted timestamps',
    () {
      final log = TradeChatThreadLog()
        ..apply(_page(1, 20))
        ..apply(_page(51, 70))
        ..merge(_message(71, time: -1000));
      expect(log.covered, [(lo: 1, hi: 20), (lo: 51, hi: 70)]);
      expect(log.messages.map((row) => row['id']), [
        for (var id = 1; id <= 20; id++) id,
        71, // Above the highest hi belongs to that segment, even with old time.
        52,
        51,
        for (var id = 53; id <= 70; id++) id,
      ]);
    },
  );

  testWidgets('gap line precedes the entire upper segment including 52', (
    tester,
  ) async {
    size(tester, const Size(1200, 800));
    final port = CatchUpPort()..messages.addAll(_page(1, 20));
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(() => chat.setVisible(false));
    addTearDown(() => unawaited(port.pushes.close()));
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: MarketplaceTradeChatView(chat, header: const Text('Chat')),
        ),
        InteractionSuite.scan,
      ),
    );
    await tester.pump();
    await chat.open('p1');
    port.messages
      ..clear()
      ..addAll(_page(51, 70));
    await chat.catchUp();
    await _settle(tester);
    expect(chat.hasGap, isTrue);
    final list = tester.widget<ListView>(
      find.byWidgetPredicate((w) => w is ListView && w.controller != null),
    );
    final children =
        (list.childrenDelegate as SliverChildListDelegate).children;
    final timeline = <Object>[];
    for (final child in children.whereType<Padding>()) {
      var body = child.child;
      // Exposure measurement wraps bubbles; inspect every list entry, including
      // lazy children outside the viewport, without counting the wrapper.
      while (body is SingleChildRenderObjectWidget) {
        body = body.child;
      }
      if (body is TradeChatBubble) timeline.add(body.key!);
      if (body is Column &&
          body.children.any(
            (w) => w.key == const Key('trade-chat-history-gap'),
          )) {
        timeline.add('gap');
      }
    }
    final gap = timeline.indexOf('gap');
    expect(gap, 20);
    expect(
      timeline[gap - 1],
      const ValueKey<(String, Object?)>(('trade-chat-message', 20)),
    );
    expect(
      timeline[gap + 1],
      const ValueKey<(String, Object?)>(('trade-chat-message', 52)),
    );
    expect(
      timeline[gap + 2],
      const ValueKey<(String, Object?)>(('trade-chat-message', 51)),
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final timeMode in ['different', 'equal', 'unknown']) {
    test(
      'late message preserves summary and list order with $timeMode time',
      () {
        final port = CatchUpPort();
        final chat = MarketplaceChatController(port);
        addTearDown(chat.dispose);
        addTearDown(() => chat.setVisible(false));
        addTearDown(() => unawaited(port.pushes.close()));
        MarketRow message(int id, {bool mine = false}) => _message(
          id,
          time: timeMode == 'unknown'
              ? null
              : timeMode == 'equal'
              ? 1000
              : id * 1000,
          mine: mine,
        );
        _push(port, 'p1', message(70));
        _push(port, 'p2', message(80));
        _push(port, 'p1', message(40));
        _push(port, 'p1', message(40));
        expect(chat.conversations.map((row) => row['ref']), ['p2', 'p1']);
        expect(chat.conversations.last['lastMessage'], 'm70');
        expect(chat.conversations.last['lastTime'], message(70)['time']);
        expect(chat.conversations.last['unread'], 2);
        // List responses do not carry the controller's private summary ID.
        chat.captureRelayedConversations()({
          'rows': [
            for (final row in chat.conversations)
              {...row}..remove('_lastMessageId'),
          ],
        });
        chat.mergeChatSend('p1', message(41, mine: true));
        expect(chat.conversations.map((row) => row['ref']), ['p2', 'p1']);
        expect(chat.conversations.last['lastMessage'], 'm70');
        expect(chat.conversations.last['unread'], 2);
        _push(port, 'p1', message(71));
        expect(chat.conversations.map((row) => row['ref']), ['p1', 'p2']);
        expect(chat.conversations.first['lastMessage'], 'm71');
        expect(chat.conversations.first['unread'], 3);
      },
    );
  }

  for (final source in ['push', 'send']) {
    testWidgets('first $source races empty snapshot without a read error', (
      tester,
    ) async {
      final port = _SendPort();
      final gate = port.historyGate = Completer<MarketRow>();
      final chat = MarketplaceChatController(port);
      addTearDown(chat.dispose);
      addTearDown(() => chat.setVisible(false));
      addTearDown(() => unawaited(port.pushes.close()));
      chat.conversations = [
        {'ref': 'p1', 'unread': 1},
      ];
      chat.setVisible(true);
      final opened = chat.open('p1');
      await _settle(tester);
      expect(port.count('history'), 1);
      if (source == 'push') {
        _push(port, 'p1', _message(1));
      } else {
        await chat.send('first');
      }
      gate.complete({'rows': <MarketRow>[]});
      await opened;
      expect(chat.threadFailed, isFalse);
      expect(chat.thread.single['id'], 1);
      expect(chat.threadUnconfirmed, isTrue);
      expect(port.count('focus'), 1);
      expect(port.count('read'), 0);
      chat.activity.userActivity();
      await _settle(tester);
      expect(port.count('read'), 1);
      port.historyGate = null;
      port.messages.add(_message(1));
      final start = port.calls.length;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await _settle(tester);
      final reads = port.calls
          .skip(start)
          .where((call) => call.$1 == 'history');
      expect(reads, hasLength(1));
      expect(reads.single.$2.containsKey('before'), isFalse);
      expect(chat.threadFailed, isFalse);
      expect(chat.threadUnconfirmed, isFalse);
      chat.setVisible(false);
    });
  }
}

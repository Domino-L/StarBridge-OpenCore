import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

class _PushPort implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final calls = <(String, MarketRow)>[];
  final unread = <String, int>{'a': 0, 'b': 0};
  final messages = <String, List<MarketRow>>{'a': [], 'b': []};
  Completer<MarketRow>? historyGate, focusGate, readGate;
  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  void push(String ref, int id, {bool mine = false}) {
    final message = <String, Object?>{
      'id': id,
      'content': 'fixture $id',
      'mine': mine,
    };
    messages[ref]!.add(message);
    if (!mine) unread[ref] = unread[ref]! + 1;
    pushes.add({'kind': 'message', 'ref': ref, 'message': message});
  }

  int reads(String ref) =>
      calls.where((c) => c.$1 == 'read' && c.$2['ref'] == ref).length;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    calls.add((op, input));
    final ref = input['ref'] as String?;
    switch (op) {
      case 'conversations':
        return {
          'rows': [
            for (final entry in unread.entries)
              {'ref': entry.key, 'unread': entry.value},
          ],
        };
      case 'history':
        if (historyGate != null) return historyGate!.future;
        return {
          'rows': input['before'] == null
              ? messages[ref]!.reversed.toList()
              : <MarketRow>[],
        };
      case 'focus':
        if (ref == 'a' && focusGate != null) return focusGate!.future;
        return {};
      case 'read':
        final gate = readGate;
        readGate = null;
        if (gate != null) await gate.future;
        unread[ref!] = 0;
        return {'confirmed': true};
      case 'unread':
        return {'count': unread.values.fold<int>(0, (a, b) => a + b)};
      default:
        return {};
    }
  }
}

void main() {
  Future<void> clean(
    MarketplaceChatController chat,
    _PushPort port,
    WidgetTester tester,
  ) async {
    chat.setVisible(false);
    chat.dispose();
    // Stream close may wait forever under testWidgets' fake clock.
    unawaited(port.pushes.close());
    await tester.pump();
  }

  testWidgets('foreground push stays unread until rendered or real input', (
    tester,
  ) async {
    final port = _PushPort();
    final chat = MarketplaceChatController(port)..setVisible(true);
    try {
      await chat.loadConversations();
      await chat.open('a');
      port.push('a', 1);
      expect(chat.thread.single['id'], 1);
      await tester.pumpAndSettle();
      expect(port.reads('a'), 0);
      expect(chat.openConversation?['unread'], 1);
      expect(chat.unreadValue.value, 1);
      port.pushes.add({
        'kind': 'message',
        'ref': 'a',
        'message': messagesDuplicate,
      });
      port.push('a', 2, mine: true);
      await tester.pumpAndSettle();
      expect(port.reads('a'), 0);
      await chat.open('a');
      expect(port.reads('a'), 0);
      chat.activity.userActivity();
      await tester.pumpAndSettle();
      expect(port.reads('a'), 1);
      expect(chat.openConversation?['unread'], 0);
    } finally {
      await clean(chat, port, tester);
    }
  });

  testWidgets('push during action read keeps unread without follow-up read', (
    tester,
  ) async {
    final port = _PushPort();
    final chat = MarketplaceChatController(port)..setVisible(true);
    try {
      await chat.loadConversations();
      await chat.open('a');
      port.push('a', 1);
      final gate = port.readGate = Completer<MarketRow>();
      chat.activity.userActivity();
      await tester.pumpAndSettle();
      expect(port.reads('a'), 1);
      port.push('a', 2);
      expect(chat.openConversation?['unread'], 2);
      gate.complete({});
      await tester.pumpAndSettle();
      expect(port.reads('a'), 1);
      expect(
        port.unread['a'],
        0,
        reason: 'Delayed SCM write clears both messages',
      );
      await chat.loadConversations();
      await chat.loadUnread();
      expect(chat.openConversation?['unread'], 1);
      expect(chat.unreadValue.value, 1);
      await chat.open('a');
      expect(port.reads('a'), 1);
      chat.activity.userActivity();
      await tester.pumpAndSettle();
      expect(port.reads('a'), 2);
      expect(chat.openConversation?['unread'], 0);
    } finally {
      await clean(chat, port, tester);
    }
  });

  for (final lifecycle in [false, true]) {
    testWidgets(
      '${lifecycle ? 'background' : 'hidden'} resume only syncs; real input reads',
      (tester) async {
        final port = _PushPort();
        final chat = MarketplaceChatController(port)..setVisible(true);
        try {
          await chat.loadConversations();
          await chat.open('a');
          if (lifecycle) {
            chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
          } else {
            chat.setVisible(false);
          }
          port.push('a', 1);
          await tester.pumpAndSettle();
          expect(port.reads('a'), 0);
          expect(chat.openConversation?['unread'], 1);
          final gate = port.historyGate = Completer<MarketRow>();
          final start = port.calls.length;
          if (lifecycle) {
            chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
          } else {
            chat.setVisible(true);
          }
          await tester.pumpAndSettle();
          expect(
            port.calls
                .skip(start)
                .where((c) => c.$1 == 'history')
                .single
                .$2['before'],
            isNull,
          );
          port.push('a', 2);
          await tester.pumpAndSettle();
          expect(port.reads('a'), 0);
          expect(chat.openConversation?['unread'], 2);
          port.historyGate = null;
          gate.complete({'rows': _messagesFor(port, 'a')});
          await tester.pumpAndSettle();
          expect(port.reads('a'), 0);
          chat.activity.userActivity();
          await tester.pumpAndSettle();
          expect(port.reads('a'), 1);
          final ops = port.calls.skip(start).map((c) => c.$1).toList();
          expect(ops.indexOf('history'), lessThan(ops.indexOf('read')));
          expect(chat.openConversation?['unread'], 0);
          // Another minimize/restore with no unread does not add a write.
          chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
          chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
          await tester.pumpAndSettle();
          expect(port.reads('a'), 1);
        } finally {
          await clean(chat, port, tester);
        }
      },
    );
  }

  testWidgets('switch to B with A focus in flight keeps A push unread', (
    tester,
  ) async {
    final port = _PushPort()..focusGate = Completer<MarketRow>();
    final chat = MarketplaceChatController(port)..setVisible(true);
    try {
      await chat.loadConversations();
      final opening = chat.open('a');
      await tester.pumpAndSettle();
      final switching = chat.open('b');
      port.push('a', 1);
      await tester.pumpAndSettle();
      expect(port.reads('a'), 0);
      expect(
        chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
        1,
      );
      port.focusGate!.complete({});
      port.focusGate = null;
      await opening;
      await switching;
      await tester.pumpAndSettle();
      expect(port.reads('a'), 0);
      expect(port.reads('b'), 0);
      expect(
        chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
        1,
      );
      await chat.open('a');
      expect(port.reads('a'), 0);
      chat.activity.userActivity();
      await tester.pumpAndSettle();
      expect(port.reads('a'), 1);
    } finally {
      await clean(chat, port, tester);
    }
  });
}

const messagesDuplicate = <String, Object?>{
  'id': 1,
  'content': 'fixture 1',
  'mine': false,
};
List<MarketRow> _messagesFor(_PushPort port, String ref) =>
    port.messages[ref]!.reversed.toList();

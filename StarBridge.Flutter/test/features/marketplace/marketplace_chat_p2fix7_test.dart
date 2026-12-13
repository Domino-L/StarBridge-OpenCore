import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import '../../app/social_windows/social_window_test.dart' show Port, native;

class _ActivityPort implements MarketplaceChatPort, MarketplaceChatReadPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final unread = <String, int>{'a': 0, 'b': 0};
  final messages = <String, List<MarketRow>>{'a': [], 'b': []};
  final reads = <String>[];
  Completer<void>? readGate, lookupGate;
  int _id = 0;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  void push([String ref = 'a']) {
    final message = <String, Object?>{
      'id': ++_id,
      'content': 'fixture $_id',
      'mine': false,
    };
    messages[ref]!.add(message);
    unread[ref] = unread[ref]! + 1;
    pushes.add({'kind': 'message', 'ref': ref, 'message': message});
  }

  MarketRow snapshot() => {
    'rows': [
      for (final ref in unread.keys)
        {'ref': ref, 'name': 'Fixture $ref', 'unread': unread[ref]},
    ],
  };

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async =>
      switch (op) {
        'conversations' => snapshot(),
        'history' => {
          'rows': input['before'] == null
              ? messages[input['ref']]!.reversed.take(25).toList()
              : <MarketRow>[],
        },
        'unread' => {'count': unread.values.fold<int>(0, (a, b) => a + b)},
        'displayed' => throw StateError('Display must stay in Flutter'),
        _ => {},
      };

  @override
  Future<MarketRow> readChat(MarketRow input, bool Function() admitted) async {
    if (lookupGate case final gate?) await gate.future;
    if (!admitted()) return {'confirmed': false};
    final ref = input['ref'] as String;
    reads.add(ref);
    if (readGate case final gate?) await gate.future;
    unread[ref] = 0;
    return {'confirmed': true};
  }
}

class _Fixture {
  final port = _ActivityPort();
  late final chat = MarketplaceChatController(port);

  Future<void> open(WidgetTester tester) async {
    chat.setVisible(true);
    await chat.loadConversations();
    await chat.open('a');
    await tester.pump();
  }

  void render() => chat.activity.captureRender(chat.thread)();

  Future<void> clean(WidgetTester tester, {bool widget = false}) async {
    chat.setVisible(false);
    if (widget) await tester.pumpWidget(const SizedBox());
    chat.dispose();
    unawaited(port.pushes.close());
    await tester.pump();
  }
}

void main() {
  testWidgets(
    'FIX7 foreground push hides row badge; only activity reads once',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        await f.chat.loadUnread();
        f.port.push();
        await t.pumpAndSettle();
        expect(f.chat.thread.single['content'], 'fixture 1');
        expect(f.chat.unread, 1, reason: 'No view has acknowledged a message');
        f.render();
        expect(f.chat.openConversation?['unread'], 0);
        expect(f.chat.unread, 1);
        expect(
          f.chat.unreadValue.value,
          1,
          reason: 'Completed scalar total cannot confirm old push proof',
        );
        expect(f.port.reads, isEmpty);
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX7 in-flight activity coalesces; later push needs next operation',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        final gate = f.port.readGate = Completer<void>();
        f.chat.activity.userActivity();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        f.port.push(); // Invalidates the old read's local clear.
        f.chat.activity.userActivity();
        expect(f.port.reads, ['a']);
        f.port.readGate = null;
        gate.complete();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        expect(
          f.port.unread['a'],
          0,
          reason: 'SCM clears the later arrival too',
        );
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(
          f.chat.unread,
          1,
          reason: 'Later unseen ID survives server zero',
        );
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a']);
        f.port.push(); // A new push after the reply also needs an operation.
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a']);
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a', 'a']);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets('FIX7 caller timeout does not release an unfinished write', (
    t,
  ) async {
    final f = _Fixture();
    try {
      await f.open(t);
      f.port.push();
      final gate = f.port.readGate = Completer<void>();
      f.chat.activity.userActivity();
      await t.pump(const Duration(seconds: 21));
      f.chat.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a']);
      f.port.readGate = null;
      gate.complete();
      await t.pumpAndSettle();
    } finally {
      await f.clean(t);
    }
  });

  for (final leave in ['hide', 'switch', 'close', 'inactive']) {
    testWidgets('FIX7 $leave flushes rendered messages exactly once', (
      t,
    ) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        f.render();
        expect(f.port.reads, isEmpty);
        switch (leave) {
          case 'hide':
            f.chat.setVisible(false);
          case 'switch':
            await f.chat.open('b');
          case 'close':
            await f.chat.close();
          case 'inactive':
            f.chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
        }
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        expect(f.chat.unread, 0);
        f.port.push();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        expect(
          f.chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
          1,
        );
      } finally {
        await f.clean(t);
      }
    });

    testWidgets(
      'FIX7 $leave skips flush after new push; old and fresh lists keep only unseen',
      (t) async {
        final f = _Fixture();
        try {
          await f.open(t);
          f.port.push();
          final oldSnapshot = f.port.snapshot();
          final oldApply = f.chat.captureRelayedConversations();
          final frame = f.chat.activity.captureRender(f.chat.thread);
          f.port.push(); // Arrives after the captured frame's contents.
          frame();
          switch (leave) {
            case 'hide':
              f.chat.setVisible(false);
            case 'switch':
              await f.chat.open('b');
            case 'close':
              await f.chat.close();
            case 'inactive':
              f.chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
          }
          await t.pumpAndSettle();
          expect(f.port.reads, isEmpty);
          void onlyNew([int count = 1]) {
            expect(
              f.chat.conversations.singleWhere(
                (r) => r['ref'] == 'a',
              )['unread'],
              count,
            );
            expect(f.chat.unread, 2);
            expect(
              f.chat.unreadValue.value,
              2,
              reason: 'Fresh total retains both without current ID proof',
            );
          }

          onlyNew();
          oldApply(oldSnapshot);
          onlyNew();
          await f.chat.loadConversations();
          await f.chat.loadUnread();
          onlyNew(2); // Counts-only fresh snapshot cannot prove the old batch.
          // No retained operation owns a write while the old thread is hidden.
          f.chat.activity.userActivity();
          await t.pumpAndSettle();
          expect(f.port.reads, isEmpty);
        } finally {
          await f.clean(t);
        }
      },
    );
  }

  for (final change in ['hide', 'switch', 'account']) {
    testWidgets(
      'FIX7 delayed send admission rejects $change and keeps new unread',
      (t) async {
        final f = _Fixture();
        try {
          await f.open(t);
          f.port.push();
          f.render();
          final gate = f.port.lookupGate = Completer<void>();
          f.chat.activity.userActivity();
          if (change == 'hide') f.chat.setVisible(false);
          if (change == 'switch') await f.chat.open('b');
          if (change == 'account') f.chat.reset();
          gate.complete();
          f.port.lookupGate = null;
          await t.pumpAndSettle();
          expect(f.port.reads, isEmpty);
          f.port.push();
          await t.pumpAndSettle();
          expect(f.port.reads, isEmpty);
        } finally {
          await f.clean(t);
        }
      },
    );
  }

  testWidgets('FIX7 resume never reads until a new user operation', (t) async {
    final f = _Fixture();
    try {
      await f.open(t);
      f.chat.activity.userActivity(); // No unread: nothing to remember.
      f.chat.setVisible(false);
      f.port.push();
      await t.pumpAndSettle();
      expect(f.port.reads, isEmpty);
      f.chat.setVisible(true);
      await t.pumpAndSettle();
      expect(f.port.reads, isEmpty);
      f.chat.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a']);
    } finally {
      await f.clean(t);
    }
  });

  testWidgets(
    'FIX7 confirmed leave read beats old and fresh directory and total snapshots',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        f.render();
        final old = f.port.snapshot();
        final apply = f.chat.captureRelayedConversations();
        final total = f.chat.captureUnreadQuery();
        f.chat.setVisible(false);
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        apply(old);
        total(1);
        expect(f.chat.unread, 0);
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(f.chat.unread, 0);
        expect(f.chat.conversations.first['unread'], 0);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX7 old rendered callback cannot cross a successful read or account reset',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        final oldFrame = f.chat.activity.captureRender(f.chat.thread);
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        oldFrame();
        f.port.push();
        f.chat.setVisible(false);
        expect(f.chat.unread, 1);
        expect(f.port.reads, ['a']);
        f.chat.reset();
        oldFrame();
        expect(f.chat.unread, 0);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX7 stale positive list without new messages cannot rearm activity',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        f.port.unread['a'] = 1; // Stale count, no newer ID or received message.
        await f.chat.loadConversations();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        f.port.push();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a']);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX7 known new push survives a server counter drop after local display',
    (t) async {
      final f = _Fixture();
      try {
        await f.open(t);
        f.port.push();
        f.render();
        f.port.push();
        f.chat.setVisible(false); // Newer push prevents a leave read.
        f.port.unread['a'] = 0; // Another client reads the old server batch.
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(f.chat.unread, 0);
        f.port.push();
        expect(f.chat.unread, 1);
        expect(f.chat.conversations.first['unread'], 1);
        expect(f.port.reads, isEmpty);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX7 window display relay updates primary total without server read',
    (t) async {
      final f = _Fixture();
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'show' ? true : null,
      );
      final dm = Port(), inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: dm,
        inbox: inbox,
        navigate: (_) async {},
        tradeChat: f.chat,
        channel: channel,
      );
      Map<String, Object?> args() => {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
      };
      final window = WindowTradeChatPort(
        (op, input) =>
            native(channel.name, 'rpc', {...args(), 'op': op, ...input}),
      );
      final child = MarketplaceChatController(window);
      try {
        await f.open(t);
        f.chat.setVisible(false);
        await binding.open();
        await native(channel.name, 'viewportActive', {
          ...args(),
          'active': true,
        });
        await native(channel.name, 'rpc', {
          ...args(),
          'op': 'viewport',
          'tradeRef': 'a',
        });
        window.accept(<Object?>[]); // Establish the replay baseline.
        child.setVisible(true);
        await child.loadConversations();
        await child.open('a');
        f.port.push();
        expect(f.chat.unread, 1);
        window.accept([
          {
            'serial': 1,
            'push': {
              'kind': 'message',
              'ref': 'a',
              'message': f.port.messages['a']!.last,
            },
          },
        ]);
        await t.pumpAndSettle();
        child.activity.captureRender(child.thread)();
        await t.pumpAndSettle();
        expect(child.openConversation?['unread'], 0);
        expect(
          f.chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
          0,
          reason: 'Primary still accepts the exact displayed ID',
        );
        expect(child.unread, 1);
        expect(f.chat.unread, 1);
        expect(
          f.chat.unreadValue.value,
          1,
          reason: 'Display does not renew proof for a completed total',
        );
        expect(f.port.reads, isEmpty);
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(f.chat.unread, 1, reason: 'Fresh count has no batch ID');
        f.port.unread['a'] = 0;
        f.chat.captureRead('a')();
        f.port.push();
        await window.displayed({
          'ref': 'a',
          'frameSequence': 100,
          'count': 1,
          'ids': [1],
        });
        expect(
          f.chat.unread,
          1,
          reason: 'Old IDs cannot cover a post-read message',
        );
        await native(channel.name, 'viewportActive', {
          ...args(),
          'active': false,
        });
        await window.displayed({
          'ref': 'a',
          'frameSequence': 101,
          'count': 1,
          'ids': [2],
        });
        expect(f.chat.unread, 1, reason: 'Inactive relay is refused');
        expect(f.port.reads, isEmpty);
      } finally {
        child.setVisible(false);
        child.dispose();
        binding.dispose();
        inbox.dispose();
        unawaited(dm.close());
        messenger.setMockMethodCallHandler(channel, null);
        unawaited(window.close());
        await f.clean(t);
      }
    },
  );

  testWidgets('FIX7 keyboard outside the chat focus region never reads', (
    t,
  ) async {
    size(t, const Size(1100, 760));
    final f = _Fixture();
    final outside = FocusNode();
    try {
      await t.pumpWidget(
        scopedApp(
          Column(
            children: [
              TextField(focusNode: outside),
              Expanded(
                child: MarketplaceTradeChatView(
                  f.chat,
                  header: const Text('Fixture header'),
                ),
              ),
            ],
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pumpAndSettle();
      await f.chat.open('a');
      outside.requestFocus();
      await t.pumpAndSettle();
      f.port.push();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(f.port.reads, isEmpty);
    } finally {
      await f.clean(t, widget: true);
      outside.dispose();
    }
  });

  for (final operation in ['tap', 'scroll', 'focus', 'text', 'key']) {
    testWidgets(
      'FIX7 view $operation authorizes only real input; push never reads',
      (t) async {
        size(t, const Size(1100, 760));
        final f = _Fixture();
        try {
          // History is already read on the server; provide enough rows to scroll.
          for (var i = 1; i <= 24; i++) {
            f.port.messages['a']!.add({
              'id': 100 + i,
              'content': 'history $i',
              'mine': true,
            });
          }
          f.port._id = 124;
          await t.pumpWidget(
            scopedApp(
              MarketplaceTradeChatView(
                f.chat,
                header: const Text('Fixture header'),
              ),
              InteractionSuite.standard,
            ),
          );
          await t.pumpAndSettle();
          await f.chat.open('a');
          await t.pumpAndSettle();
          final input = find.byKey(const Key('trade-chat-input'));
          // Locate the message list by its explicit ScrollController, without
          // relying on an off-screen row being built or hit-testable.
          final messages = find.byWidgetPredicate(
            (w) => w is ListView && w.controller != null,
          );
          final scrollable = find
              .descendant(of: messages, matching: find.byType(Scrollable))
              .first;
          if (operation == 'scroll') {
            await t.drag(messages, const Offset(0, 1200));
            await t.pumpAndSettle();
            expect(
              t.state<ScrollableState>(scrollable).position.extentAfter,
              greaterThan(24),
            );
          }
          if (operation == 'text' || operation == 'key') {
            (t.widget<TextField>(input).focusNode!).requestFocus();
            await t.pumpAndSettle();
          }
          f.port.push();
          await t.pumpAndSettle();
          expect(
            f.port.reads,
            isEmpty,
            reason: 'Push, frame acknowledgement and follow are passive',
          );
          expect(
            f.chat.unread,
            1,
            reason: 'Fresh total has no per-ID batch proof',
          );
          switch (operation) {
            case 'tap':
              await t.tapAt(t.getTopLeft(messages) + const Offset(8, 8));
            case 'scroll':
              // Wheel input has no pointer-down: this specifically tests the
              // bottom-scroll path rather than accidentally testing clicks.
              await t.sendEventToBinding(
                PointerScrollEvent(
                  position: t.getCenter(messages),
                  scrollDelta: const Offset(0, 6000),
                ),
              );
            case 'focus':
              t.widget<TextField>(input).focusNode!.requestFocus();
            case 'text':
              await t.enterText(input, 'fixture text');
            case 'key':
              await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          }
          await t.pumpAndSettle();
          if (operation == 'scroll') {
            expect(
              t.state<ScrollableState>(scrollable).position.extentAfter,
              lessThanOrEqualTo(24),
            );
          }
          expect(f.port.reads, operation == 'focus' ? isEmpty : ['a']);
          f.chat.activity.userActivity();
          await t.pumpAndSettle();
          expect(f.port.reads, ['a']);
        } finally {
          await f.clean(t, widget: true);
        }
      },
    );
  }
}

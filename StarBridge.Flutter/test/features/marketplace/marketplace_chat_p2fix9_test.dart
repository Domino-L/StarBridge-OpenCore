import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import '../../app/social_windows/social_window_test.dart' show Port, native;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

// FIX8's memory-only SCM, extended to two conversations. A read clears ALL
// unread present at gate release, rather than a request-time ID cutoff.
class _Port implements MarketplaceChatPort, MarketplaceChatReadPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final messages = <String, List<MarketRow>>{'a': [], 'b': []};
  final pending = <String, int>{'a': 0, 'b': 0};
  final reads = <String>[];
  int id = 0;
  bool existingB = true, failQueries = false;
  Completer<void>? readGate, queryGate;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  MarketRow push({String ref = 'a', bool notify = true}) {
    final m = <String, Object?>{
      'id': ++id,
      'mine': false,
      'content': 'fixture $id',
      'time': '2026-01-01T00:00:00Z',
    };
    messages[ref]!.add(m);
    pending[ref] = pending[ref]! + 1;
    if (notify) pushes.add({'kind': 'message', 'ref': ref, 'message': m});
    return m;
  }

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    switch (op) {
      case 'conversations':
        return {
          'rows': [
            for (final ref in messages.keys)
              if (ref == 'a' || existingB || messages[ref]!.isNotEmpty)
                {
                  'ref': ref,
                  'name': 'Fixture $ref',
                  'unread': pending[ref],
                  'lastMessageId': messages[ref]!.lastOrNull?['id'],
                },
          ],
        };
      case 'history':
        return {
          'rows': input['before'] == null
              ? messages[input['ref']]!.reversed.take(25).toList()
              : <MarketRow>[],
        };
      case 'unread':
        if (failQueries) throw const MarketplaceTradeError('unavailable');
        final count = pending.values.fold<int>(0, (a, b) => a + b);
        if (queryGate case final gate?) await gate.future;
        return {'count': count};
      default:
        return {};
    }
  }

  @override
  Future<MarketRow> readChat(MarketRow input, bool Function() admitted) async {
    if (!admitted()) return {'confirmed': false};
    final ref = input['ref'] as String;
    reads.add(ref);
    if (readGate case final gate?) await gate.future;
    pending[ref] = 0;
    return {'confirmed': true};
  }
}

class _Fixture {
  final port = _Port();
  late final chat = MarketplaceChatController(port);

  Future<void> open() async {
    chat.setVisible(true);
    await chat.loadConversations();
    await chat.loadUnread();
    await chat.open('a');
  }

  Future<void> view(WidgetTester t) async {
    size(t, const Size(600, 760));
    for (var i = 0; i < 25; i++) {
      port.messages['a']!.add({
        'id': ++port.id,
        'mine': true,
        'content': 'history ${port.id}',
      });
    }
    await t.pumpWidget(
      scopedApp(
        MarketplaceTradeChatView(chat, header: const Text('Fixture header')),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    await chat.open('a');
    await t.pumpAndSettle();
    final list = find.byWidgetPredicate(
      (w) => w is ListView && w.controller != null,
    );
    final scroll = t.widget<ListView>(list).controller!;
    scroll.jumpTo(0);
    await t.pumpAndSettle();
    expect(scroll.position.extentAfter, greaterThan(80));
    port.push();
    await t.pumpAndSettle();
    expect(chat.openConversation?['unread'], 1);
    expect(port.reads, isEmpty);
  }

  Future<void> clean(WidgetTester t, {bool widget = false}) async {
    chat.setVisible(false);
    if (widget) await t.pumpWidget(const SizedBox());
    chat.dispose();
    unawaited(port.pushes.close());
    await t.pump();
  }
}

void main() {
  testWidgets('FIX9 narrow back pointer down never authorizes offscreen read', (
    t,
  ) async {
    final f = _Fixture();
    try {
      await f.view(t);
      final gesture = await t.startGesture(
        t.getCenter(find.byKey(const Key('trade-chat-back'))),
      );
      await t.pumpAndSettle();
      expect(f.chat.openRef, 'a', reason: 'Pointer is still held down');
      expect(f.port.reads, isEmpty);
      expect(f.chat.openConversation?['unread'], 1);
      await gesture.up();
      await t.pumpAndSettle();
      expect(f.chat.openRef, isNull);
      expect(f.port.reads, isEmpty);
      expect(f.chat.unreadValue.value, 1);
    } finally {
      await f.clean(t, widget: true);
    }
  });

  testWidgets('FIX9 narrow keyboard back avoids generic read authorization', (
    t,
  ) async {
    final f = _Fixture();
    try {
      await f.view(t);
      final back = find.byWidgetPredicate(
        (w) =>
            w is StarBridgeActionButton &&
            w.controlKey == const Key('trade-chat-back'),
      );
      t.widget<StarBridgeActionButton>(back).focusNode!.requestFocus();
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(f.port.reads, isEmpty);
      await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(f.port.reads, isEmpty);
      expect(f.chat.unreadValue.value, 1);
    } finally {
      await f.clean(t, widget: true);
    }
  });

  for (final target in ['input', 'list']) {
    testWidgets('FIX9 narrow $target pointer still authorizes read', (t) async {
      final f = _Fixture();
      try {
        await f.view(t);
        final hit = target == 'input'
            ? find.byKey(const Key('trade-chat-input'))
            : find.byWidgetPredicate(
                (w) => w is ListView && w.controller != null,
              );
        await t.tapAt(t.getCenter(hit));
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        expect(f.chat.openConversation?['unread'], 0);
      } finally {
        await f.clean(t, widget: true);
      }
    });
  }

  testWidgets('FIX9 shown A and C cannot deduct missed unread B', (t) async {
    final f = _Fixture();
    try {
      await f.open();
      f.port.push(); // A
      f.chat.activity.captureRender(f.chat.thread)();
      await t.pumpAndSettle();
      f.port.pending['a'] = 0; // Another client read A.
      f.port.push(notify: false); // B never arrived locally.
      await f.chat.loadConversations();
      await f.chat.loadUnread();
      expect(f.chat.openConversation?['unread'], 1);
      final gate = f.port.queryGate = Completer<void>();
      final c = f.port.push();
      f.chat.activity.captureRender([c])(); // Only C enters the viewport.
      expect(f.chat.openConversation?['unread'], 1);
      expect(f.chat.unreadValue.value, 1);
      gate.complete();
      f.port.queryGate = null;
      await t.pumpAndSettle();
      expect(f.chat.openConversation?['unread'], 1);
      expect(f.chat.serverUnread, 2);
      expect(
        f.chat.unreadValue.value,
        2,
        reason: 'Fresh scalar total cannot prove C is still its unread ID',
      );
      expect(f.port.reads, isEmpty);
    } finally {
      await f.clean(t);
    }
  });

  for (final existing in [false, true]) {
    testWidgets('FIX9 fresh total retires A deduction; existing B $existing', (
      t,
    ) async {
      final f = _Fixture();
      f.port.existingB = existing;
      try {
        await f.open();
        f.port.failQueries = true;
        f.port.push();
        f.chat.activity.captureRender(f.chat.thread)();
        await t.pumpAndSettle();
        expect(f.chat.unreadValue.value, 0);
        f.port.pending['a'] = 0;
        f.port.failQueries = false;
        f.port.push(ref: 'b');
        await t.pumpAndSettle(); // Before new-conversation reconciliation.
        expect(f.chat.serverUnread, 1);
        expect(f.chat.unreadValue.value, 1);
        expect(
          f.chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
          0,
          reason: 'Old local row remains; it must not consume B total',
        );
        f.chat.activity.captureRender(f.chat.thread)();
        expect(
          f.chat.unreadValue.value,
          1,
          reason: 'Rendering old A cannot renew its total proof',
        );
        expect(f.port.reads, isEmpty);
      } finally {
        await f.clean(t);
      }
    });
  }

  testWidgets('FIX9 controller switch then arrival then whole-thread clear', (
    t,
  ) async {
    final f = _Fixture();
    try {
      await f.open();
      f.port.push();
      final gate = f.port.readGate = Completer<void>();
      f.chat.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a']);
      await f.chat.open('b');
      f.port.push(); // AFTER the viewport switched, BEFORE SCM executes.
      await t.pumpAndSettle();
      expect(f.port.pending['a'], 2);
      gate.complete();
      f.port.readGate = null;
      await t.pumpAndSettle();
      expect(f.port.pending['a'], 0);
      await f.chat.loadConversations();
      await f.chat.loadUnread();
      expect(f.chat.serverUnread, 0);
      expect(
        f.chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
        1,
      );
      expect(f.chat.unreadValue.value, 1);
      expect(f.chat.openRef, 'b');
      expect(f.port.reads, ['a']);
    } finally {
      await f.clean(t);
    }
  });

  testWidgets('FIX9 detached switch protects primary badge after server zero', (
    t,
  ) async {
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
    Future<void> viewport(String ref) async {
      await native(channel.name, 'rpc', {
        ...args(),
        'op': 'viewport',
        'tradeRef': ref,
      });
    }

    final window = WindowTradeChatPort(
      (op, input) =>
          native(channel.name, 'rpc', {...args(), 'op': op, ...input}),
    );
    final child = MarketplaceChatController(window);
    var serial = 0;
    void relay(MarketRow m) => window.accept([
      {
        'serial': ++serial,
        'push': {'kind': 'message', 'ref': 'a', 'message': m},
      },
    ]);
    try {
      await f.chat.loadConversations();
      await f.chat.loadUnread();
      await binding.open();
      await native(channel.name, 'viewportActive', {...args(), 'active': true});
      await viewport('a');
      window.accept(<Object?>[]);
      child.setVisible(true);
      await child.loadConversations();
      await child.open('a');
      relay(f.port.push());
      await t.pumpAndSettle();
      child.activity.captureRender(child.thread)();
      await t.pumpAndSettle();
      final gate = f.port.readGate = Completer<void>();
      child.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a']);
      await viewport('b');
      await child.open('b');
      relay(f.port.push()); // Both engines receive A after switching away.
      await t.pumpAndSettle();
      expect(f.port.pending['a'], 2);
      gate.complete();
      f.port.readGate = null;
      await t.pumpAndSettle();
      expect(f.port.pending['a'], 0);
      await f.chat.loadConversations();
      await f.chat.loadUnread();
      await child.loadConversations();
      await child.loadUnread();
      expect(f.chat.serverUnread, 0);
      expect(
        f.chat.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
        1,
      );
      expect(f.chat.unreadValue.value, 1, reason: 'Primary entry badge');
      expect(
        child.conversations.singleWhere((r) => r['ref'] == 'a')['unread'],
        1,
      );
      expect(child.unreadValue.value, 1);
      expect(child.openRef, 'b');
      expect(f.port.reads, ['a']);
    } finally {
      child.setVisible(false);
      child.dispose();
      unawaited(window.close());
      binding.dispose();
      inbox.dispose();
      await f.clean(t);
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}

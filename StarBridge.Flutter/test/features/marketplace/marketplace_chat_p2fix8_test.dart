import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

/// Memory-only SCM: a delayed read clears everything present at execution,
/// including messages which arrived after the client sent the request.
class _Port implements MarketplaceChatPort, MarketplaceChatReadPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final messages = <MarketRow>[];
  int pending = 0, otherUnread = 40, reads = 0, queries = 0, id = 0;
  bool withLastId = false;
  Completer<void>? readGate, queryGate, lookupGate;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  MarketRow push({bool notify = true}) {
    final m = <String, Object?>{
      'id': ++id,
      'mine': false,
      'content': 'fixture $id',
      'time': '2026-01-01T00:00:00Z',
    };
    messages.add(m);
    pending++;
    if (notify) replay(m);
    return m;
  }

  void replay(MarketRow m) =>
      pushes.add({'kind': 'message', 'ref': 'a', 'message': m});

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    switch (op) {
      case 'conversations':
        return {
          'rows': [
            {
              'ref': 'a',
              'name': 'Fixture',
              'unread': pending,
              'lastTime': messages.lastOrNull?['time'],
              if (withLastId) 'lastMessageId': messages.lastOrNull?['id'],
            },
          ],
        };
      case 'history':
        return {
          'rows': input['before'] == null
              ? messages.reversed.take(25).toList()
              : <MarketRow>[],
        };
      case 'unread':
        queries++;
        final count = otherUnread + pending;
        if (queryGate case final gate?) await gate.future;
        return {'count': count};
      default:
        return {};
    }
  }

  @override
  Future<MarketRow> readChat(MarketRow input, bool Function() admitted) async {
    if (lookupGate case final gate?) await gate.future;
    if (!admitted()) return {'confirmed': false};
    reads++;
    if (readGate case final gate?) await gate.future;
    pending = 0;
    return {'confirmed': true};
  }
}

class _Fixture {
  final port = _Port();
  late final chat = MarketplaceChatController(port);

  Future<void> open() async {
    chat.setVisible(true);
    await chat.loadConversations();
    await chat.open('a');
  }

  Future<void> clean(WidgetTester t, {bool widget = false}) async {
    chat.setVisible(false);
    if (widget) await t.pumpWidget(const SizedBox());
    chat.dispose();
    unawaited(port.pushes.close());
    await t.pump();
  }

  Future<void> view(WidgetTester t, {Widget Function(Widget)? wrap}) async {
    size(t, const Size(1100, 760));
    final view = MarketplaceTradeChatView(
      chat,
      header: const Text('Fixture header'),
      recentOrders: () => [
        const MarketChatAttachment('fixture', 'Fixture order'),
      ],
    );
    await t.pumpWidget(
      scopedApp(wrap?.call(view) ?? view, InteractionSuite.standard),
    );
    await t.pumpAndSettle();
    await chat.open('a');
    await t.pumpAndSettle();
  }
}

void main() {
  testWidgets('FIX8 empty rendered frame never authorizes leave read', (
    t,
  ) async {
    final f = _Fixture();
    try {
      f.port.pending = 1; // Count is known, its message has not been loaded.
      await f.open();
      f.chat.activity.captureRender(f.chat.thread)();
      f.chat.setVisible(false);
      await t.pumpAndSettle();
      expect(f.port.reads, 0);
      expect(f.chat.openConversation?['unread'], 1);
    } finally {
      await f.clean(t);
    }
  });

  for (final restore in [
    'visible',
    'lifecycle',
    'catchUp',
    'open',
    'requestOpen',
  ]) {
    testWidgets(
      'FIX8 $restore only synchronizes; subsequent real activity reads',
      (t) async {
        final f = _Fixture();
        try {
          await f.open();
          f.chat.setVisible(false);
          f.port.push();
          f.chat.setVisible(true);
          await t.pumpAndSettle();
          switch (restore) {
            case 'lifecycle':
              f.chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
              f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
            case 'catchUp':
              await f.chat.catchUp();
            case 'open':
              await f.chat.open('a');
            case 'requestOpen':
              f.chat.requestOpen('a');
              await f.chat.open(f.chat.takeRequest()!);
          }
          await t.pumpAndSettle();
          await t.pump(MarketplaceChatController.reconciliationInterval);
          await t.pumpAndSettle();
          expect(f.port.reads, 0);
          expect(f.chat.openConversation?['unread'], 1);
          f.chat.activity.userActivity();
          await t.pumpAndSettle();
          expect(f.port.reads, 1);
          expect(f.chat.openConversation?['unread'], 0);
        } finally {
          await f.clean(t);
        }
      },
    );
  }

  for (final withId in [false, true]) {
    testWidgets('FIX8 shown batch A cannot deduct unseen B; last ID $withId', (
      t,
    ) async {
      final f = _Fixture();
      f.port.withLastId = withId;
      try {
        await f.open();
        f.port.push();
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.openConversation?['unread'], 0);
        final gate = f.port.lookupGate = Completer<void>();
        f.chat.setVisible(false);
        // The old local receipt remains, but SCM's batch changes elsewhere.
        f.port.pending = 0;
        f.port.push(notify: false);
        gate.complete();
        await t.pumpAndSettle();
        f.port.lookupGate = null;
        f.chat.setVisible(true);
        await t.pumpAndSettle();
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(f.chat.openConversation?['unread'], 1);
        expect(f.chat.unread, 41);
        await f.chat.loadConversations();
        expect(
          f.chat.openConversation?['unread'],
          1,
          reason: 'Repeating the snapshot must keep B visible',
        );
      } finally {
        await f.clean(t);
      }
    });
  }

  testWidgets(
    'FIX8 counts-only fresh snapshot retains server hint after display',
    (t) async {
      final f = _Fixture();
      try {
        await f.open();
        f.port.push();
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.openConversation?['unread'], 0);
        await f.chat.loadConversations();
        expect(
          f.chat.openConversation?['unread'],
          1,
          reason: 'Equal timestamps cannot prove the unread batch',
        );
        f.chat.activity.captureRender(f.chat.thread)();
        f.chat.setVisible(false);
        await t.pumpAndSettle();
        expect(f.port.reads, 0, reason: 'Unknown batch cannot authorize leave');
        expect(f.chat.openConversation?['unread'], 1);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8 one push preserves global total, deduplicates and requeries once',
    (t) async {
      final f = _Fixture();
      try {
        // Login prefetch: no conversation directory has been opened.
        await f.chat.loadUnread();
        expect(f.chat.conversations, isEmpty);
        expect(f.chat.serverUnread, 40);
        final gate = f.port.queryGate = Completer<void>();
        final message = f.port.push();
        expect(f.chat.serverUnread, 41);
        expect(f.chat.unread, 41);
        f.port.replay(message);
        await t.pumpAndSettle();
        expect(f.chat.unreadValue.value, 41);
        expect(f.port.queries, 2, reason: 'One prefetch and one push requery');
        gate.complete();
        f.port.queryGate = null;
        await t.pumpAndSettle();
        expect(f.chat.unread, 41);
        expect(f.port.queries, 2);
        expect(f.port.reads, 0);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8 displayed push deducts only itself from the cached global total',
    (t) async {
      final f = _Fixture();
      try {
        await f.open();
        await f.chat.loadUnread();
        final gate = f.port.queryGate = Completer<void>();
        final message = f.port.push();
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.serverUnread, 41);
        expect(f.chat.unread, 40);
        f.port.replay(message);
        expect(f.chat.unread, 40);
        gate.complete();
        f.port.queryGate = null;
        await t.pumpAndSettle();
        expect(
          f.chat.unread,
          41,
          reason: 'New scalar total cannot renew old per-ID proof',
        );
        expect(f.port.reads, 0);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8C confirmed displayed A cannot deduct another conversation total',
    (t) async {
      final f = _Fixture();
      f.port.otherUnread = 1;
      f.port.withLastId = true;
      try {
        for (var i = 0; i < 3; i++) {
          f.port.push(notify: false);
        }
        await f.open();
        await f.chat.loadUnread();
        expect(f.chat.serverUnread, 4);
        expect(f.chat.unread, 4);
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.openConversation?['_rawUnread'], 3);
        expect(f.chat.openConversation?['unread'], 3);
        expect(
          f.chat.unreadValue.value,
          4,
          reason: 'Last ID cannot prove the directory unread batch',
        );

        final read = f.port.readGate = Completer<void>();
        final query = f.port.queryGate = Completer<void>();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, 1);
        read.complete();
        f.port.readGate = null;
        await t.pumpAndSettle();
        expect(f.port.pending, 0);
        expect(f.chat.openConversation?['_rawUnread'], 0);
        expect(f.port.queries, 2, reason: 'Read confirmation starts a requery');

        query.complete(); // Server total is now the other conversation's 1.
        f.port.queryGate = null;
        await t.pumpAndSettle();
        expect(f.chat.serverUnread, 1);
        expect(f.chat.unread, 1);
        expect(f.chat.unreadValue.value, 1);
        // Even a new frame containing old history cannot revive its deduction.
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.unreadValue.value, 1);
        expect(f.port.reads, 1);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8C displayed unread A deducts only its three from global four',
    (t) async {
      final f = _Fixture();
      f.port.otherUnread = 1;
      try {
        await f.open();
        await f.chat.loadUnread();
        final query = f.port.queryGate = Completer<void>();
        for (var i = 0; i < 3; i++) {
          f.port.push();
        }
        expect(f.chat.serverUnread, 4);
        expect(f.chat.unread, 4);
        f.chat.activity.captureRender(f.chat.thread)();
        expect(f.chat.openConversation?['_rawUnread'], 3);
        expect(f.chat.openConversation?['unread'], 0);
        expect(f.chat.unread, 1);
        expect(f.chat.unreadValue.value, 1);
        query.complete();
        f.port.queryGate = null;
        await t.pumpAndSettle();
        expect(f.port.pending, 3);
        expect(f.port.reads, 0, reason: 'Display does not confirm a read');
        expect(f.chat.serverUnread, 4);
        expect(
          f.chat.unreadValue.value,
          4,
          reason: 'Fresh total retires proof predating its request',
        );
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8 delayed whole-thread read retains later ID after server zero',
    (t) async {
      final f = _Fixture();
      f.port.otherUnread = 0;
      try {
        await f.open();
        f.port.push();
        final gate = f.port.readGate = Completer<void>();
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, 1);
        f.port.push();
        await t.pumpAndSettle();
        expect(f.port.pending, 2, reason: 'SCM has not executed yet');
        gate.complete();
        f.port.readGate = null;
        await t.pumpAndSettle();
        expect(f.port.pending, 0);
        await f.chat.loadConversations();
        await f.chat.loadUnread();
        expect(f.chat.openConversation?['unread'], 1);
        expect(f.chat.unreadValue.value, 1);
        await f.chat.catchUp();
        expect(f.port.reads, 1);
        expect(f.chat.unread, 1);
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, 2);
        expect(f.chat.unread, 0);
      } finally {
        await f.clean(t);
      }
    },
  );

  testWidgets(
    'FIX8 offscreen new message is not displayed and leaving keeps unread',
    (t) async {
      final f = _Fixture();
      f.port.otherUnread = 0;
      try {
        for (var i = 0; i < 25; i++) {
          f.port.messages.add({
            'id': ++f.port.id,
            'mine': true,
            'content': 'history ${f.port.id}',
          });
        }
        await f.view(t);
        final list = find.byWidgetPredicate(
          (w) => w is ListView && w.controller != null,
        );
        final controller = t.widget<ListView>(list).controller!;
        controller.jumpTo(0); // Automatic movement is deliberately passive.
        await t.pumpAndSettle();
        expect(controller.position.extentAfter, greaterThan(80));
        f.port.push();
        await t.pumpAndSettle();
        expect(f.chat.openConversation?['unread'], 1);
        expect(f.port.reads, 0);
        f.chat.setVisible(false);
        await t.pumpAndSettle();
        expect(f.chat.unread, 1);
        expect(f.port.reads, 0);
      } finally {
        await f.clean(t, widget: true);
      }
    },
  );

  testWidgets(
    'FIX8 modal-covered messages are never acknowledged as displayed',
    (t) async {
      final f = _Fixture();
      BuildContext? route;
      try {
        await f.view(
          t,
          wrap: (view) => Builder(
            builder: (context) {
              route = context;
              return view;
            },
          ),
        );
        unawaited(
          showDialog<void>(
            context: route!,
            builder: (_) => const AlertDialog(content: Text('Fixture modal')),
          ),
        );
        await t.pumpAndSettle();
        f.port.push();
        await t.pumpAndSettle();
        expect(f.chat.openConversation?['unread'], 1);
        f.chat.setVisible(false);
        await t.pumpAndSettle();
        expect(f.port.reads, 0);
        expect(f.chat.unread, 41);
        Navigator.of(route!).pop();
        await t.pumpAndSettle();
      } finally {
        await f.clean(t, widget: true);
      }
    },
  );

  testWidgets(
    'FIX8 menu cancellation restores focus without authorizing read',
    (t) async {
      final f = _Fixture();
      try {
        await f.view(t);
        final input = find.byKey(const Key('trade-chat-input'));
        final focus = t.widget<TextField>(input).focusNode!;
        focus.requestFocus();
        await t.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        await t.tap(find.byKey(const Key('trade-chat-attach')));
        await t.pumpAndSettle();
        expect(find.text('Fixture order'), findsOneWidget);
        f.port.push();
        await t.pumpAndSettle();
        expect(
          f.chat.openConversation?['unread'],
          1,
          reason: 'The popup route covers the view',
        );
        expect(f.port.reads, 0);
        await t.tapAt(const Offset(8, 8)); // Popup barrier, outside the chat.
        await t.pumpAndSettle();
        expect(focus.hasFocus, isTrue);
        expect(f.port.reads, 0);
      } finally {
        await f.clean(t, widget: true);
      }
    },
  );
}

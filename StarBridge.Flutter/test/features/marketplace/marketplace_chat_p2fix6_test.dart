import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

class _SnapshotPort implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  Completer<MarketRow>? listGate, focusGate, historyGate;
  int unread = 0, reads = 0;
  final messages = <MarketRow>[];

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  void push() {
    final message = <String, Object?>{
      'id': messages.length + 1,
      'content': 'fixture',
      'mine': false,
    };
    messages.add(message);
    unread++;
    pushes.add({'kind': 'message', 'ref': 'a', 'message': message});
  }

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    switch (op) {
      case 'conversations':
        if (listGate case final gate?) return gate.future;
        return {
          'rows': [
            {'ref': 'a', 'unread': unread},
          ],
        };
      case 'history':
        if (historyGate case final gate?) return gate.future;
        return {'rows': messages.reversed.toList()};
      case 'focus':
        if (input['ref'] != null && focusGate != null) {
          return focusGate!.future;
        }
        return {};
      case 'read':
        reads++;
        unread = 0;
        return {'confirmed': true};
      case 'unread':
        return {'count': unread};
      default:
        return {};
    }
  }
}

const _zeroSnapshot = <String, Object?>{
  'rows': [
    {'ref': 'a', 'unread': 0, 'name': 'snapshot fields'},
  ],
};

void main() {
  Future<void> clean(
    MarketplaceChatController chat,
    _SnapshotPort port,
    WidgetTester tester,
  ) async {
    chat.setVisible(false);
    chat.dispose();
    unawaited(port.pushes.close());
    await tester.pump();
  }

  testWidgets(
    'foreground push stays unread across resume and periodic sync until input',
    (tester) async {
      final port = _SnapshotPort();
      final chat = MarketplaceChatController(port)..setVisible(true);
      try {
        await chat.loadConversations();
        await chat.open('a');
        await chat.loadUnread();
        port.push();
        await tester.pumpAndSettle();
        expect(port.reads, 0);
        expect(chat.thread.single['content'], 'fixture');
        expect(chat.unreadValue.value, 1);
        // A periodic history/list repair alone must not create read intent.
        await tester.pump(MarketplaceChatController.reconciliationInterval);
        await tester.pumpAndSettle();
        expect(port.reads, 0);
        expect(chat.openConversation?['unread'], 1);
        port.pushes.add({'kind': 'resync'});
        await tester.pumpAndSettle();
        expect(port.reads, 0, reason: 'resync repairs without new read intent');
        chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
        chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(port.reads, 0);
        chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(port.reads, 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.reads, 1);
      } finally {
        await clean(chat, port, tester);
      }
    },
  );

  for (final resume in [false, true]) {
    testWidgets(
      'older zero list cannot authorize ${resume ? 'resume' : 'open'} reads',
      (tester) async {
        final port = _SnapshotPort();
        final chat = MarketplaceChatController(port)..setVisible(true);
        try {
          await chat.loadConversations();
          await chat.open('a');
          if (resume) chat.setVisible(false);
          final listingGate = port.listGate = Completer<MarketRow>();
          final listing = chat.loadConversations();
          port.push();
          final focusGate = port.focusGate = Completer<MarketRow>();
          final historyGate = resume
              ? port.historyGate = Completer<MarketRow>()
              : null;
          Future<void>? opening;
          if (resume) {
            chat.setVisible(true);
          } else {
            opening = chat.open('a');
          }
          await tester.pumpAndSettle();
          port.listGate = null;
          listingGate.complete(_zeroSnapshot);
          await tester.pumpAndSettle();
          expect(chat.openConversation?['unread'], 1);
          expect(chat.openConversation?['name'], 'snapshot fields');
          focusGate.complete({});
          port.focusGate = null;
          historyGate?.complete({'rows': port.messages.reversed.toList()});
          port.historyGate = null;
          await listing;
          await opening;
          await tester.pumpAndSettle();
          expect(port.reads, 0);
          chat.activity.userActivity();
          await tester.pumpAndSettle();
          expect(port.reads, 1);
          expect(chat.openConversation?['unread'], 0);
        } finally {
          await clean(chat, port, tester);
        }
      },
    );
  }

  testWidgets(
    'older zero and fresh positive list never retain an open read intent',
    (tester) async {
      final port = _SnapshotPort();
      final chat = MarketplaceChatController(port)..setVisible(true);
      try {
        await chat.loadConversations();
        final listingGate = port.listGate = Completer<MarketRow>();
        final listing = chat.loadConversations();
        final focusGate = port.focusGate = Completer<MarketRow>();
        final opening = chat.open('a');
        await tester.pumpAndSettle();
        listingGate.complete(_zeroSnapshot);
        port.listGate = null;
        await listing;
        focusGate.complete({});
        port.focusGate = null;
        await opening;
        expect(port.reads, 0);
        // A fresh positive directory alone cannot authorize a write.
        port.unread = 2;
        await chat.loadConversations();
        await tester.pumpAndSettle();
        expect(port.reads, 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.reads, 1);
        expect(chat.openConversation?['unread'], 0);
      } finally {
        await clean(chat, port, tester);
      }
    },
  );

  testWidgets(
    'older positive list cannot resurrect unread after read and reopen',
    (tester) async {
      final port = _SnapshotPort()..unread = 1;
      final chat = MarketplaceChatController(port)..setVisible(true);
      try {
        await chat.loadConversations();
        final listingGate = port.listGate = Completer<MarketRow>();
        final listing = chat.loadConversations();
        await chat.open('a');
        expect(port.reads, 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.reads, 1);
        await chat.open('a');
        listingGate.complete({
          'rows': [
            {'ref': 'a', 'unread': 1},
          ],
        });
        port.listGate = null;
        await listing;
        await tester.pumpAndSettle();
        expect(chat.openConversation?['unread'], 0);
        expect(port.reads, 1);
      } finally {
        await clean(chat, port, tester);
      }
    },
  );

  testWidgets(
    'relayed older zero preserves push unread without requesting read',
    (tester) async {
      final port = _SnapshotPort();
      final chat = MarketplaceChatController(port)..setVisible(true);
      try {
        await chat.loadConversations();
        await chat.open('a');
        final apply = chat.captureRelayedConversations();
        port.push();
        apply(_zeroSnapshot);
        await tester.pumpAndSettle();
        expect(chat.openConversation?['unread'], 1);
        expect(chat.thread.single['id'], 1);
        expect(port.reads, 0);
        await chat.open('a');
        expect(port.reads, 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.reads, 1);
      } finally {
        await clean(chat, port, tester);
      }
    },
  );
}

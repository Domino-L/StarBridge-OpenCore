import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/direct_messages/bridge_direct_messages.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_reply.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../friends/social_layout_test.dart' show app;
import '../communities/community_chat_mentions_view_test.dart'
    show mockClipboard;

/// Private chat replies (todo 60): replies only, sent only while on.
const reference = '00000000000000000000000000000001';

Map<String, Object?> history(Object? replyTo) => {
  'schemaVersion': 1,
  'targetRef': reference,
  'messages': [
    {
      'sequence': 1,
      'messageId': 'message-1',
      'incoming': true,
      'text': 'original',
      'createdAt': '2026-11-23T12:00:00Z',
    },
    {
      'sequence': 2,
      'messageId': 'message-2',
      'incoming': false,
      'text': 'answer',
      'createdAt': '2026-11-23T12:01:00Z',
      'replyTo': ?replyTo,
    },
  ],
  'oldestSequence': 1,
  'latestSequence': 2,
  'hasOlder': false,
  'canSend': true,
  'state': 'friend',
};

final class ReplyHarness {
  ReplyHarness({
    required bool features,
    this.replies = true,
    this.refuseReply = false,
  }) {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      'directMessages.read',
      'directMessages.send',
      if (features) 'communities.chatFeatures',
    ]);
    adapter = BridgeDirectMessages(session);
    subscription = connection.incoming.listen((r) {
      requests.add(r);
      if (holdFeatures && r.name == 'communities.chatFeatures') {
        held.add(r);
        return;
      }
      if (r.name != 'bridge.cancel') unawaited(reply(r));
    });
  }
  final bool replies, refuseReply;
  bool holdFeatures = false;
  final held = <BridgeEnvelope>[];
  final requests = <BridgeEnvelope>[];
  late final BridgeConnection connection;
  late final BridgeClientSession session;
  late final BridgeDirectMessages adapter;
  late final StreamSubscription<BridgeEnvelope> subscription;
  Future<void> reply(BridgeEnvelope r) => connection.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: r.name,
      correlationId: r.correlationId,
      sessionGeneration: r.sessionGeneration,
      accountContext: const BridgeAccountContext(
        environment: 'test',
        authority: 'scm',
        subject: 'test-subject',
      ),
      status: 'ok',
      payload: switch (r.name) {
        'account.getCurrent' => {'schemaVersion': 1, 'state': 'signedIn'},
        'communities.chatFeatures' => {
          'schemaVersion': 1,
          'mentions': true,
          'replies': replies,
        },
        _ when refuseReply && r.payload.containsKey('replyToMessageId') => {
          'schemaVersion': 1,
          'targetRef': reference,
          'status': 'rejected',
          'error': 'invalid_request',
        },
        _ => {
          'schemaVersion': 1,
          'targetRef': reference,
          'status': 'sent',
          'message': {
            'sequence': 3,
            'messageId': r.payload['clientMessageId'],
            'incoming': false,
            'text': r.payload['text'],
            'createdAt': '2026-11-23T12:02:00Z',
            'attachmentKind': null,
          },
        },
      },
    ),
  );
  Iterable<BridgeEnvelope> get sends =>
      requests.where((r) => r.name == 'directMessages.send');
  Future<void> close() async {
    await adapter.close();
    await subscription.cancel();
    await session.close();
    await connection.close();
  }
}

void main() {
  test('reply snapshot is optional and malformed parts are ignored', () {
    final plain = parseDirectPage(history(null)).messages.last;
    expect(plain.replyTo, isNull);
    for (final bad in <Object?>[
      'x',
      7,
      {'incoming': true, 'excerpt': 3, 'available': true},
      {'incoming': true, 'excerpt': 'a'},
    ]) {
      final message = parseDirectPage(history(bad)).messages.last;
      expect(message.replyTo, isNull);
      expect(message.text, 'answer');
    }
    // Whose message it was may be absent or malformed: unknown, never a guess.
    for (final incoming in <Object?>[null, 'yes', 1]) {
      final reply = parseDirectPage(
        history({'incoming': ?incoming, 'excerpt': 'kept', 'available': true}),
      ).messages.last.replyTo!;
      expect(reply.incoming, isNull);
      expect(reply.excerpt, 'kept');
    }
    final reply = parseDirectPage(
      history({
        'messageId': 'message-1',
        'incoming': true,
        'excerpt': 'original',
        'available': true,
      }),
    ).messages.last.replyTo!;
    expect(reply.messageId, 'message-1');
    expect(reply.incoming, isTrue);
    expect(reply.excerpt, 'original');
    final hidden = parseDirectPage(
      history({
        'messageId': 12,
        'incoming': false,
        'excerpt': 'gone',
        'available': false,
      }),
    ).messages.last.replyTo!;
    expect(hidden.messageId, isNull);
    expect(hidden.available, isFalse);
  });

  test('replyToMessageId is sent only after replies were seen on', () async {
    for (final (features, on) in [(false, true), (true, false), (true, true)]) {
      final h = ReplyHarness(features: features, replies: on);
      addTearDown(h.close);
      final before = await h.adapter.sendReply(
        reference,
        'answer',
        'a' * 32,
        'message-1',
      );
      expect(before.status, 'sent');
      expect(h.sends.last.payload.containsKey('replyToMessageId'), isFalse);
      expect(await h.adapter.readRepliesAvailable(), features && on);
      await h.adapter.sendReply(reference, 'answer', 'b' * 32, 'message-1');
      expect(
        h.sends.last.payload['replyToMessageId'],
        features && on ? 'message-1' : isNull,
      );
      await h.adapter.send(reference, 'plain', 'c' * 32);
      expect(h.sends.last.payload, {
        'schemaVersion': 1,
        'targetRef': reference,
        'text': 'plain',
        'clientMessageId': 'c' * 32,
      });
      expect(
        h.requests.where((r) => r.name == 'communities.chatFeatures'),
        hasLength(features ? 1 : 0),
      );
    }
  });

  test(
    'features are asked on every open; a refused reply key is off',
    () async {
      final h = ReplyHarness(features: true, refuseReply: true);
      addTearDown(h.close);
      await Future.wait([
        h.adapter.readRepliesAvailable(),
        h.adapter.readRepliesAvailable(),
      ]);
      expect(await h.adapter.readRepliesAvailable(), isTrue);
      expect(
        h.requests.where((r) => r.name == 'communities.chatFeatures'),
        hasLength(2),
        reason: 'Concurrent reads share one request; nothing is cached.',
      );
      expect(h.adapter.repliesAvailable, isTrue);
      final refused = await h.adapter.sendReply(
        reference,
        'answer',
        'a' * 32,
        'message-1',
      );
      expect(refused.status, 'rejected');
      expect(h.adapter.repliesAvailable, isFalse);
      await h.adapter.sendReply(reference, 'answer', 'b' * 32, 'message-1');
      expect(h.sends.last.payload.containsKey('replyToMessageId'), isFalse);
      expect(await h.adapter.readRepliesAvailable(), isTrue);
      expect(h.adapter.repliesAvailable, isTrue);
    },
  );

  test('the outbox sends a reply through the reply path', () async {
    final h = ReplyHarness(features: true);
    addTearDown(h.close);
    await h.adapter.readRepliesAvailable();
    final results = <DirectSendResult>[];
    final queue = DirectMessageSendQueue(
      sender: () => h.adapter,
      changed: () {},
      onResult: (_, result) => results.add(result),
    );
    addTearDown(queue.dispose);
    queue.enqueue(
      Conversation(reference, 'Peer', '', DateTime.utc(2026), 0, 'friend'),
      'answer',
      replyToMessageId: 'message-1',
    );
    await pumpEventQueue();
    expect(results.single.status, 'sent');
    expect(h.sends.single.payload['replyToMessageId'], 'message-1');
  });

  testWidgets('quote box: own original says me, unavailable says so', (
    tester,
  ) async {
    final message = parseDirectPage(
      history({'incoming': false, 'excerpt': 'my words', 'available': false}),
    ).messages.last;
    await tester.pumpWidget(
      app(
        DirectMessageBody(message: message, peer: 'Peer', openingInvite: false),
      ),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    expect(find.textContaining('我'), findsOneWidget);
    expect(find.textContaining('my words'), findsOneWidget);
    expect(find.byWidgetPredicate(_chatHoverButton), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-reply-quote')));
    await tester.pump();
    expect(find.text('原消息已不可查看'), findsOneWidget);
  });

  testWidgets('right-click on a private message offers reply only', (
    tester,
  ) async {
    final message = parseDirectPage(history(null)).messages.last;
    var replied = 0;
    final copied = mockClipboard(tester);
    Future<void> show(VoidCallback? onReply) async {
      await tester.pumpWidget(
        app(
          DirectMessageBody(
            message: message,
            peer: 'Peer',
            openingInvite: false,
            onReply: onReply,
          ),
        ),
      );
      await tester.pump();
    }

    await show(null);
    await tester.tap(find.text('answer'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat-menu-reply')),
      findsNothing,
      reason: 'Replies off: Copy only.',
    );
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-menu-copy')));
    await tester.pumpAndSettle();
    expect(copied, ['answer']);
    await show(() => replied++);
    await tester.tap(find.text('answer'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-mention')), findsNothing);
    expect(
      find.text('全选'),
      findsNothing,
      reason: 'One menu per click: the text opens no second selection menu.',
    );
    await tester.tap(find.byKey(const ValueKey('chat-menu-reply')));
    await tester.pumpAndSettle();
    expect(replied, 1);
  });

  test(
    'a refused reply key beats a late "true" from a read in flight',
    () async {
      final h = ReplyHarness(features: true, refuseReply: true);
      addTearDown(h.close);
      expect(await h.adapter.readRepliesAvailable(), isTrue);
      h.holdFeatures = true;
      final inFlight = h.adapter.readRepliesAvailable();
      await pumpEventQueue();
      final refused = await h.adapter.sendReply(
        reference,
        'answer',
        'a' * 32,
        'message-1',
      );
      expect(refused.status, 'rejected');
      expect(h.adapter.repliesAvailable, isFalse);
      h.holdFeatures = false;
      await h.reply(h.held.removeLast());
      expect(await inFlight, isFalse);
      expect(h.adapter.repliesAvailable, isFalse, reason: 'Stays off.');
      expect(await h.adapter.readRepliesAvailable(), isTrue);
      expect(h.adapter.repliesAvailable, isTrue, reason: 'Next open restores.');
    },
  );

  testWidgets('attachment-only private message keeps a Copy menu', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    final page = parseDirectPage({
      ...history(null),
      'messages': [
        {
          'sequence': 1,
          'messageId': 'message-1',
          'incoming': true,
          'text': '',
          'createdAt': '2026-11-23T12:00:00Z',
          'attachmentKind': 'overlay_preset',
        },
      ],
      'latestSequence': 1,
    });
    await tester.pumpWidget(
      app(
        DirectMessageBody(
          message: page.messages.single,
          peer: 'Peer',
          openingInvite: false,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.byType(DirectMessageBody),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-menu-copy')));
    await tester.pumpAndSettle();
    expect(copied, ['']);
  });

  testWidgets('unknown original author shows the neutral label', (
    tester,
  ) async {
    final message = parseDirectPage(
      history({'excerpt': 'whose words', 'available': true}),
    ).messages.last;
    await tester.pumpWidget(
      app(
        DirectMessageBody(message: message, peer: 'Peer', openingInvite: false),
      ),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    expect(find.textContaining('成员'), findsOneWidget);
    expect(find.textContaining('Peer'), findsNothing);
    expect(find.textContaining('whose words'), findsOneWidget);
  });

  testWidgets('quote opens only when available; every open asks again', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    for (final available in [false, true]) {
      final port = LoadedPort({
        'messageId': 'message-1',
        'incoming': true,
        'excerpt': 'original',
        'available': available,
      });
      final module = DirectMessagesModule(port);
      final state = DirectMessageReplyState(module);
      await module.refresh();
      final before = port.featureReads;
      await module.open(module.rows.single);
      await tester.pump();
      expect(port.featureReads, before + 1, reason: 'Asked on open.');
      expect(module.messages.any((m) => m.id == 'message-1'), isTrue);
      final open = state.openFor(context, module.messages.last, {});
      expect(
        open == null,
        !available,
        reason: 'Loaded locally but available:false is not tappable.',
      );
      state.dispose();
      module.dispose();
    }
  });
}

Map<String, Object?> loadedHistory(Object? replyTo) => history(replyTo);

/// A loaded conversation whose second message replies to the first.
final class LoadedPort
    implements DirectMessagesPort, DirectMessageSender, DirectMessageReplyPort {
  LoadedPort(this.replyTo);
  final Map<String, Object?> replyTo;
  int featureReads = 0;
  @override
  bool get repliesAvailable => true;
  @override
  Future<bool> readRepliesAvailable() async {
    featureReads++;
    return true;
  }

  @override
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String clientMessageId,
    String replyToMessageId,
  ) async => const DirectSendResult('unknown');
  @override
  bool get supportsSending => true;
  @override
  Future<DirectSendResult> send(
    String ref,
    String text,
    String clientMessageId,
  ) async => const DirectSendResult('unknown');
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async => [
    Conversation(reference, 'Peer', '', DateTime.utc(2026), 0, 'friend'),
  ];
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => parseDirectPage(loadedHistory(replyTo));
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

/// The hover buttons were removed (build113 feedback): none may come back.
bool _chatHoverButton(Widget w) =>
    w.key is ValueKey<String> &&
    (w.key! as ValueKey<String>).value.startsWith('chat-action-');

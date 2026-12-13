import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_communication_bridge.dart';
import 'package:starbridge_flutter/features/communities/community_author_projection_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_compose.dart';
import 'package:starbridge_flutter/features/communities/community_chat_controller.dart';
import 'package:starbridge_flutter/features/communities/community_chat_features.dart';
import 'package:starbridge_flutter/features/communities/community_chat_marks.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_send_port.dart';

import 'bridge_communities_test.dart' show CommunityHarness;
import 'community_chat_controller_test.dart' show page;

/// Chat @mentions and replies (todo 60): wire tolerance, positions on the sent
/// text, feature-gated send keys and the main fleet's replies-only rule.
Map<String, Object?> row(Map<String, Object?> extra) => {
  'sequence': 3,
  'messageRef': 'c' * 32,
  'senderRef': 'd' * 32,
  'senderCallsign': 'Example',
  'senderGameId': '',
  'senderRoleTitle': 'Pilot',
  'senderRoleColor': '#29AFFF',
  'text': 'hi @Example and @Other',
  'createdAt': '2026-11-23T00:00:00Z',
  'isSelf': false,
  'hasAvatar': false,
  'hasAttachment': false,
  ...extra,
};

/// A chat port that also answers the feature switches.
final class FeaturedChat
    implements
        CommunityChatPort,
        CommunityChatSendPort,
        CommunityChatFeaturesPort {
  FeaturedChat(this.chatFeatures);
  @override
  CommunityChatFeatures chatFeatures;
  int featureReads = 0, forgets = 0;
  Completer<CommunityChatFeatures>? heldFeatures;
  @override
  Future<CommunityChatFeatures> readChatFeatures() async {
    featureReads++;
    return heldFeatures?.future ?? chatFeatures;
  }

  @override
  void forgetChatFeatures() => forgets++;
  final changes = StreamController<void>.broadcast(sync: true);
  final sends = <CommunityChatSendIntent>[];
  CommunityChatPage next = page([10, 12]);
  CommunityChatSendOutcome sendResult = const CommunityChatSendOutcome(
    'accepted',
    sequence: 20,
  );
  @override
  bool get chatSendAvailable => true;
  @override
  Future<CommunityChatSendOutcome> sendChat(
    CommunityChatSendIntent intent,
  ) async {
    sends.add(intent);
    return sendResult;
  }

  @override
  bool get chatAvailable => true;
  @override
  bool get chatReadReceiptsAvailable => false;
  @override
  Stream<void> get invalidations => changes.stream;
  @override
  Future<CommunityChatPage> readChat(
    String targetRef, {
    int after = 0,
    int before = 0,
  }) async => next;
  @override
  Future<CommunityChatReadReceipt> markChatRead(
    String targetRef,
    CommunityChatMessage message,
  ) async => const CommunityChatReadReceipt('rejected', error: 'unavailable');
  @override
  Future<Map<String, Object?>> readChatDetail(
    String targetRef,
    String messageRef,
    int offset,
    String? version,
  ) => throw UnimplementedError();
}

/// The main fleet: an author-projection port (replies only, never @).
final class FleetChat extends FeaturedChat
    implements CommunityAuthorProjectionPort {
  FleetChat(super.chatFeatures);
  @override
  bool get authorIdentitiesAvailable => false;
  @override
  Stream<void> get authorIdentityChanges => const Stream.empty();
  @override
  Future<CommunityChatPage> readChatAuthors(
    String targetRef, {
    int after = 0,
    int before = 0,
    List<String> observeMessageRefs = const [],
  }) async => next;
}

void main() {
  group('optional fields never fail a message', () {
    test('missing fields read as empty', () {
      final message = CommunityChatMessage.parse(row({}));
      expect(message.mentions, isEmpty);
      expect(message.replyTo, isNull);
      expect(message.mentionsMe, isFalse);
    });

    test('wrong types drop only that field or item', () {
      final message = CommunityChatMessage.parse(
        row({
          'mentions': [
            {'memberRef': 'e' * 32, 'start': 3, 'length': 8, 'isSelf': true},
            {'memberRef': 'not-a-ref', 'start': 16, 'length': 6},
            {'memberRef': 'f' * 32, 'start': '16', 'length': 6},
            {'memberRef': 'f' * 32, 'start': 0, 'length': 2},
            'garbage',
          ],
          'replyTo': {'excerpt': 42, 'available': true},
          'mentionsMe': 'yes',
        }),
      );
      expect(message.mentions, hasLength(1));
      expect(message.mentions.single.memberRef, 'e' * 32);
      expect(message.mentions.single.isSelf, isTrue);
      expect(message.replyTo, isNull);
      expect(message.mentionsMe, isFalse);
      expect(message.text, 'hi @Example and @Other');
      for (final bad in <Object?>['x', 7, true, <Object?>{}]) {
        final other = CommunityChatMessage.parse(
          row({'mentions': bad, 'replyTo': bad, 'mentionsMe': bad}),
        );
        expect(other.mentions, isEmpty);
        expect(other.replyTo, isNull);
      }
    });

    test('reply snapshot keeps only valid references', () {
      final message = CommunityChatMessage.parse(
        row({
          'replyTo': {
            'messageRef': 'not hex',
            'senderRef': 'e' * 32,
            'isSelf': false,
            'excerpt': 'original',
            'available': true,
          },
          'mentionsMe': true,
        }),
      );
      expect(message.replyTo!.messageRef, isNull);
      expect(message.replyTo!.senderRef, 'e' * 32);
      expect(message.replyTo!.excerpt, 'original');
      expect(message.mentionsMe, isTrue);
      final neutral = CommunityChatMessage.neutralAuthor(message);
      expect(neutral.replyTo, same(message.replyTo));
      expect(neutral.mentionsMe, isTrue);
    });

    test('feature answer: anything malformed is off', () {
      expect(
        CommunityChatFeatures.parse({
          'schemaVersion': 1,
          'mentions': true,
          'replies': false,
        }),
        const CommunityChatFeatures(mentions: true),
      );
      expect(
        CommunityChatFeatures.parse({'schemaVersion': 1, 'mentions': true}),
        CommunityChatFeatures.off,
      );
      expect(
        CommunityChatFeatures.parse({
          'schemaVersion': 2,
          'mentions': true,
          'replies': true,
        }),
        CommunityChatFeatures.off,
      );
    });
  });

  group('positions are on the trimmed text that is sent', () {
    test('leading whitespace shifts the range; text is unchanged', () {
      final intent = CommunityChatSendIntent(
        targetRef: 'a' * 32,
        requestId: 'b' * 32,
        text: '   hi @Example  ',
        mentions: [CommunityChatMentionDraft('e' * 32, 6, '@Example')],
      );
      expect(intent.text, 'hi @Example');
      expect(intent.mentions.single.start, 3);
      expect(intent.toPayload()['mentions'], [
        {'memberRef': 'e' * 32, 'start': 3, 'length': 8},
      ]);
    });

    test('a range that no longer reads its "@name" is dropped', () {
      final intent = CommunityChatSendIntent(
        targetRef: 'a' * 32,
        requestId: 'b' * 32,
        text: 'hi @Exumple',
        mentions: [CommunityChatMentionDraft('e' * 32, 3, '@Example')],
      );
      expect(intent.text, 'hi @Exumple');
      expect(intent.mentions, isEmpty);
      expect(intent.toPayload().containsKey('mentions'), isFalse);
    });

    test(
      'editing inside an inserted mention drops it, edits elsewhere shift it',
      () {
        final mention = [CommunityChatMentionDraft('e' * 32, 3, '@Example')];
        final inside = communityChatMentionsAfterEdit(
          'hi @Example ',
          'hi @Exmple ',
          mention,
        );
        expect(inside, isEmpty);
        final before = communityChatMentionsAfterEdit(
          'hi @Example ',
          'oh hi @Example ',
          mention,
        );
        expect(before.single.start, 6);
        final after = communityChatMentionsAfterEdit(
          'hi @Example ',
          'hi @Example there',
          mention,
        );
        expect(after.single.start, 3);
      },
    );

    test(
      'choosing a candidate inserts "@name " and records the range',
      () async {
        final compose = CommunityChatCompose(onChanged: () {});
        const typed = TextEditingValue(
          text: 'hello @Ex',
          selection: TextSelection.collapsed(offset: 9),
        );
        final candidate = CommunityChatMentionCandidate(
          memberRef: 'e' * 32,
          name: 'Example',
        );
        compose.textChanged(typed.text);
        expect(
          compose.insertMention(typed, candidate),
          typed,
          reason: 'With mentions off nothing is inserted.',
        );
        final port = FeaturedChat(const CommunityChatFeatures(mentions: true));
        addTearDown(port.changes.close);
        await compose.refreshFeatures(port);
        final next = compose.insertMention(typed, candidate);
        expect(next.text, 'hello @Example ');
        expect(next.selection.baseOffset, 15);
        expect(compose.mentions.single.start, 6);
        expect(compose.mentions.single.length, 8);
        compose.textChanged('hello @Exampl ');
        expect(compose.mentions, isEmpty, reason: 'Edited inside: dropped.');
      },
    );
  });

  group('send keys follow the features', () {
    test('no new keys without features', () {
      final intent = CommunityChatSendIntent(
        targetRef: 'a' * 32,
        requestId: 'b' * 32,
        text: 'plain',
      );
      expect(intent.toPayload(), {
        'targetRef': 'a' * 32,
        'requestId': 'b' * 32,
        'text': 'plain',
        'attachment': null,
      });
    });

    test(
      'controller sends mentions and reply only while they are on',
      () async {
        for (final features in [
          CommunityChatFeatures.off,
          const CommunityChatFeatures(mentions: true, replies: true),
        ]) {
          final port = FeaturedChat(features);
          final controller = CommunityChatController(port, 'a' * 32);
          addTearDown(() async {
            controller.dispose();
            await port.changes.close();
          });
          port.next = page([10, 12]);
          await controller.refresh();
          await controller.compose.refreshFeatures(port);
          controller.updateDraft('hi @');
          final value = controller.compose.insertMention(
            const TextEditingValue(
              text: 'hi @',
              selection: TextSelection.collapsed(offset: 4),
            ),
            CommunityChatMentionCandidate(memberRef: 'e' * 32, name: 'Example'),
          );
          controller.updateDraft(value.text);
          controller.compose.startReply(
            CommunityChatReplyDraft(
              controller.messages.first.messageRef,
              'Example',
              'Message 10',
            ),
          );
          await controller.submit();
          final payload = port.sends.single.toPayload();
          if (features.any) {
            expect(port.sends.single.text, 'hi @Example');
            expect(payload['mentions'], [
              {'memberRef': 'e' * 32, 'start': 3, 'length': 8},
            ]);
            expect(
              payload['replyToMessageRef'],
              controller.messages.first.messageRef,
            );
          } else {
            expect(port.sends.single.text, 'hi @');
            expect(payload.containsKey('mentions'), isFalse);
            expect(payload.containsKey('replyToMessageRef'), isFalse);
          }
          expect(controller.compose.reply, isNull);
          expect(controller.compose.mentions, isEmpty);
        }
      },
    );
  });

  test('a refused send turns the features off until the next open', () async {
    final port = FeaturedChat(
      const CommunityChatFeatures(mentions: true, replies: true),
    );
    port.sendResult = const CommunityChatSendOutcome(
      'rejected',
      error: 'dataInvalid',
    );
    final controller = CommunityChatController(port, 'a' * 32);
    addTearDown(() async {
      controller.dispose();
      await port.changes.close();
    });
    await controller.refresh();
    await controller.compose.refreshFeatures(port);
    controller.updateDraft('answer');
    controller.compose.startReply(
      CommunityChatReplyDraft(
        controller.messages.first.messageRef,
        'Example',
        'Message 10',
      ),
    );
    await controller.submit();
    expect(port.sends.single.replyToMessageRef, isNotNull);
    expect(controller.compose.features, CommunityChatFeatures.off);
    expect(controller.compose.extras().replyToMessageRef, isNull);
    await controller.compose.refreshFeatures(port);
    expect(controller.compose.features.replies, isTrue);
  });

  group('features are re-read on every showing (final round)', () {
    test(
      'hidden until the fresh answer; a refusal beats a late true',
      () async {
        final port = FeaturedChat(
          const CommunityChatFeatures(mentions: true, replies: true),
        );
        final controller = CommunityChatController(port, 'a' * 32);
        addTearDown(() async {
          controller.dispose();
          await port.changes.close();
        });
        await controller.refresh();
        await controller.compose.refreshFeatures(port);
        expect(controller.compose.features.replies, isTrue);
        // Shown again: a new read; nothing is offered until it answers.
        final held = port.heldFeatures = Completer();
        final reshown = controller.compose.refreshFeatures(port);
        expect(port.featureReads, 2);
        expect(controller.compose.features, CommunityChatFeatures.off);
        expect(controller.compose.extras().replyToMessageRef, isNull);
        held.complete(const CommunityChatFeatures(replies: true));
        await reshown;
        expect(controller.compose.features.replies, isTrue);
        // A refusal while a read is out: the late "true" must not restore.
        final late = port.heldFeatures = Completer();
        final inFlight = controller.compose.refreshFeatures(port);
        controller.compose.featuresRejected();
        expect(port.forgets, 1, reason: 'The bridge drops its read in flight.');
        late.complete(
          const CommunityChatFeatures(mentions: true, replies: true),
        );
        await inFlight;
        expect(controller.compose.features, CommunityChatFeatures.off);
        port.heldFeatures = null;
        await controller.compose.refreshFeatures(port);
        expect(
          controller.compose.features.replies,
          isTrue,
          reason: 'Only the next showing restores.',
        );
      },
    );

    test(
      'bridge: reads coalesce per scope; a refusal drops the one in flight',
      () async {
        final host = CommunityHarness(
          capabilities: ['communities.chatFeatures'],
          responses: {
            'communities.chatFeatures': {
              'schemaVersion': 1,
              'mentions': true,
              'replies': true,
            },
          },
          holdNames: {'communities.chatFeatures'},
        );
        addTearDown(host.close);
        final first = host.adapter.readChatFeatures();
        final joined = host.adapter.readChatFeatures();
        await host.readArrived.future;
        await pumpEventQueue();
        final held = host.requests.where(
          (r) => r.name == 'communities.chatFeatures',
        );
        expect(held, hasLength(1), reason: 'Concurrent reads share one.');
        host.adapter.forgetChatFeatures();
        await host.reply(held.single);
        expect(await first, CommunityChatFeatures.off);
        expect(await joined, CommunityChatFeatures.off);
        final next = host.adapter.readChatFeatures();
        await pumpEventQueue();
        final requests = host.requests
            .where((r) => r.name == 'communities.chatFeatures')
            .toList();
        expect(requests, hasLength(2));
        await host.reply(requests.last);
        expect(
          await next,
          const CommunityChatFeatures(mentions: true, replies: true),
        );
      },
    );
  });

  group('bridge', () {
    Map<String, Object?> features() => {
      'schemaVersion': 1,
      'mentions': true,
      'replies': true,
    };

    test('features are asked on every open, concurrent reads share one request; missing capability sends nothing', () async {
      final host = CommunityHarness(
        capabilities: ['communities.chatFeatures'],
        responses: {'communities.chatFeatures': features()},
      );
      addTearDown(host.close);
      expect(
        await host.adapter.readChatFeatures(),
        const CommunityChatFeatures(mentions: true, replies: true),
      );
      await Future.wait([
        host.adapter.readChatFeatures(),
        host.adapter.readChatFeatures(),
      ]);
      expect(
        host.requests.where((r) => r.name == 'communities.chatFeatures'),
        hasLength(2),
        reason: 'No answer is kept across opens; the Host owns expiry.',
      );
      expect(
        host.requests
            .lastWhere((r) => r.name == 'communities.chatFeatures')
            .payload,
        {'schemaVersion': 1},
      );
      final old = CommunityHarness();
      addTearDown(old.close);
      expect(await old.adapter.readChatFeatures(), CommunityChatFeatures.off);
      expect(
        old.requests.where((r) => r.name == 'communities.chatFeatures'),
        isEmpty,
      );
    });

    test('a failed feature read is off', () async {
      final host = CommunityHarness(
        capabilities: ['communities.chatFeatures'],
        errors: {'communities.chatFeatures': 'host.failed'},
      );
      addTearDown(host.close);
      expect(await host.adapter.readChatFeatures(), CommunityChatFeatures.off);
    });

    test('main fleet: no mentions on read or send, replies pass', () async {
      final responses = <String, Map<String, Object?>>{
        'communities.chatFeatures': features(),
        'officialFleet.communication': {
          'schemaVersion': 1,
          'sourceRef': 'officialFleet:1',
          'targetRef': 'a' * 32,
          'name': 'Fleet',
          'announcementsAvailable': false,
          'chatAvailable': true,
          'chatSendAvailable': true,
          'readReceiptsAvailable': false,
        },
      };
      final host = CommunityHarness(
        capabilities: [
          'communities.chatFeatures',
          'officialFleet.communication',
        ],
        responses: responses,
      );
      addTearDown(host.close);
      final fleet = ScopedOrganizationCommunicationBridge(
        host.session,
        'officialFleet:1',
        command: 'officialFleet.communication',
      );
      addTearDown(fleet.close);
      expect(
        await fleet.readChatFeatures(),
        const CommunityChatFeatures(replies: true),
      );
      await fleet.open();
      responses['officialFleet.communication'] = {
        'schemaVersion': 1,
        'targetRef': 'a' * 32,
        'requestId': 'b' * 32,
        'status': 'accepted',
        'error': null,
        'sequence': 4,
      };
      await fleet.sendChat(
        CommunityChatSendIntent(
          targetRef: 'a' * 32,
          requestId: 'b' * 32,
          text: 'hi @Example',
          mentions: [CommunityChatMentionDraft('e' * 32, 3, '@Example')],
          replyToMessageRef: 'c' * 32,
        ),
      );
      final send = host.requests.lastWhere(
        (r) => r.payload['action'] == 'sendChat',
      );
      expect(send.payload.containsKey('mentions'), isFalse);
      expect(send.payload['replyToMessageRef'], 'c' * 32);
      expect(send.payload['text'], 'hi @Example');
    });
  });
}

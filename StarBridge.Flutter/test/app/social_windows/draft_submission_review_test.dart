import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/app/social_windows/window_drafts.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/social_spaces/social_space_conversation.dart';
import 'package:starbridge_flutter/shared/draft_submission.dart';

import 'window_drafts_test.dart' as dm;
import 'window_composer_drafts_test.dart' show app;
import 'send_ownership_review_test.dart'
    show SlowTrade, ReopeningTrade, HistoryTrade;
import '../../features/social_spaces/social_spaces_page_test.dart' as group;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

AccountProjection account(String subject) {
  const base = AccountProjection.loading();
  return AccountProjection(
    sessionState: AccountSessionState.signedIn,
    route: AccountRoute(
      environment: 'fixture',
      authority: 'fixture',
      subject: subject,
    ),
    operation: AccountOperation.none,
    generation: 1,
    profileFreshness: base.profileFreshness,
    identity: base.identity,
    compatibility: base.compatibility,
    localeOptions: const [],
    timeZoneOptions: const [],
  );
}

WindowDrafts client(WindowDraftAuthority authority, AccountProjection owner) =>
    WindowDrafts(
      (op, args) async => authority.handle(op, args, owner),
      WindowGeneration(),
    );

void main() {
  setUpAll(loadFonts);
  test(
    'confirmation retires a failed-write cache before flush can resurrect it',
    () async {
      final authority = WindowDraftAuthority(store: WindowDraftStore(null));
      final owner = account('A');
      var firstWrite = true;
      final drafts = WindowDrafts((op, args) async {
        final result = authority.handle(op, args, owner);
        if (op == 'draftWrite' && args.containsKey('value') && firstWrite) {
          firstWrite = false;
          return {'accepted': true, 'persisted': false};
        }
        return result;
      }, WindowGeneration());
      final token = DraftSubmission('original', 'dm:one', {
        'text': 'A',
        'revision': '1',
      });
      drafts.write(token.key, token.value);
      await pumpEventQueue();
      expect(drafts.failedDrafts.value, contains(token.key));
      await drafts.begin(token);
      await drafts.confirm(token);
      await drafts.flush();
      expect(authority.store.read(authority.owner(owner)!, token.key), isEmpty);
    },
  );
  test('DM A failure, editing B, rebuild: A retryable and B editable, account isolated', () async {
    final dir = Directory('.dart_tool/r7b-rebuild')
      ..createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    var store = WindowDraftStore(dir);
    var drafts = dm.DraftClient(store, 'A');
    var model = await dm.openDm(drafts, port: dm.ChatPort()..fail = true);
    model.editDraft('A');
    await model.send();
    await pumpEventQueue();
    final id = model.outgoing.single.id;
    model.editDraft('B');
    await drafts.flush();
    model.dispose();
    store = WindowDraftStore(dir);
    drafts = dm.DraftClient(store, 'A');
    model = await dm.openDm(drafts);
    expect(model.draft, 'B');
    expect(model.outgoing.single.text, 'A');
    expect(model.outgoing.single.id, id);
    expect(model.outgoing.single.state, DirectOutgoingState.failed);
    model.retrySend(id);
    await pumpEventQueue();
    expect(await drafts.pendingSubmissions('dm:one'), isEmpty);
    expect(model.draft, 'B');
    model.dispose();
    final other = await dm.openDm(dm.DraftClient(store, 'B'));
    expect(other.draft, isEmpty);
    expect(other.outgoing, isEmpty);
    other.dispose();
    store.flush();
  });
  test(
    'primary confirmation atomically keeps a newer revision and attachment',
    () async {
      final store = WindowDraftStore(null);
      final authority = WindowDraftAuthority(store: store);
      final token = DraftSubmission('original', 'trade:one', {
        'text': 'same',
        'order': {'number': 'first'},
        'revision': '1',
      });
      final owner = account('A');
      var race = false;
      void editNewRevision() => authority.handle('draftWrite', {
        'key': token.key,
        'value': {
          'text': 'same',
          'order': {'number': 'second'},
          'revision': '2',
        },
      }, owner);
      final drafts = WindowDrafts((op, args) async {
        // Atomic API: edit immediately before compare. Old read/clear API:
        // edit immediately after its read snapshot, before its clear arrives.
        if (race && args['confirm'] == true) {
          race = false;
          editNewRevision();
        }
        final result = authority.handle(op, args, owner);
        if (race && op == 'draftRead' && args['key'] == token.key) {
          race = false;
          editNewRevision();
        }
        return result;
      }, WindowGeneration());
      drafts.write(token.key, token.value);
      await drafts.begin(token);
      race = true;
      expect(await drafts.confirm(token), isFalse);
      expect((await drafts.read(token.key))['revision'], '2');
      expect(await drafts.pendingSubmissions(token.key), isEmpty);
      await drafts.flush();
    },
  );
  test(
    'authorization expiry and sign-out retain drafts and pending entries',
    () async {
      final dir = Directory('.dart_tool/r7b-signout')
        ..createSync(recursive: true);
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = WindowDraftStore(dir);
      final authority = WindowDraftAuthority(store: store);
      final a = account('A'), b = account('B');
      final ca = client(authority, a), cb = client(authority, b);
      ca.write('group:one', {
        'text': 'A',
        'reply': {'body': 'quoted text'},
      });
      cb.write('dm:one', {'text': 'B'});
      await ca.begin(DraftSubmission('original', 'group:one', {'text': 'A'}));
      await cb.flush();
      final aFile = dir.listSync().whereType<File>().singleWhere(
        (file) => file.readAsStringSync().contains('quoted text'),
      );
      File('${aFile.path}.corrupt-test').writeAsStringSync('quoted text');
      authority.follow(a);
      authority.follow(
        a.copyWith(sessionState: AccountSessionState.reauthorizationRequired),
      );
      expect(dir.listSync().length, 3);
      expect((await ca.read('group:one'))['text'], 'A');
      authority.follow(
        a.copyWith(sessionState: AccountSessionState.legacyUnavailable),
      );
      expect(dir.listSync().length, 3);
      authority.follow(a.copyWith(operation: AccountOperation.signingOut));
      expect(dir.listSync().length, 3);
      authority.follow(const AccountProjection.loading());
      expect(dir.listSync().length, 3);
      expect((await cb.read('dm:one'))['text'], 'B');
      expect((await ca.read('group:one'))['text'], 'A');
      expect(await ca.pendingSubmissions('group:one'), hasLength(1));
      store.flush();
      expect(dir.listSync().length, 3);
    },
  );
  testWidgets(
    'trade reopened history confirms original id and clears matching draft',
    (t) async {
      size(t, const Size(1000, 800));
      final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
      final port = HistoryTrade();
      final model = MarketplaceChatController(port);
      await model.open('p1');
      Future<void> mount() async {
        await t.pumpWidget(
          app(drafts, TradeChatComposer(model, enabled: true)),
        );
        await t.pumpAndSettle();
      }

      await mount();
      await t.enterText(find.byKey(const Key('trade-chat-input')), 'A');
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pump();
      await t.pumpWidget(const SizedBox());
      await model.close();
      port.generation.update(opening: 2);
      port.confirmed = true;
      await model.open('p1');
      await mount();
      port.reply.complete({'status': 'sent'});
      await t.pumpAndSettle();
      expect(port.ids.length, 1);
      expect(model.outgoing, isEmpty);
      expect(await drafts.read('trade:p1'), isEmpty);
      expect(await drafts.pendingSubmissions('trade:p1'), isEmpty);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('trade-chat-input')))
            .controller!
            .text,
        isEmpty,
      );
      await drafts.flush();
      await t.pumpWidget(const SizedBox());
      model.dispose();
      await port.pushes.close();
    },
  );
  testWidgets('trade reopen restores pending id; retry confirms and clears', (
    t,
  ) async {
    size(t, const Size(1000, 800));
    final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
    final port = ReopeningTrade();
    final model = MarketplaceChatController(port);
    await model.open('p1');
    Future<void> mount() async {
      await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
      await t.pumpAndSettle();
    }

    await mount();
    await t.enterText(find.byKey(const Key('trade-chat-input')), 'A');
    await t.tap(find.byKey(const Key('trade-chat-send')));
    await t.pump();
    final id = model.outgoing.single.clientMessageId;
    await t.pumpWidget(const SizedBox());
    await model.close();
    port.generation.update(opening: 2);
    await model.open('p1');
    await mount();
    expect(model.outgoing.single.clientMessageId, id);
    // The original request still owns this id until its guarded completion.
    expect(model.outgoing.single.status, 'sending');
    expect(port.ids, [id]);
    port.reply.complete({'status': 'sent'});
    await t.pumpAndSettle();
    expect(model.outgoing.single.status, 'uncertain');
    port.reply = Completer();
    final retry = model.resend(model.outgoing.single);
    await t.pump();
    port.reply.complete({'status': 'sent'});
    await retry;
    await t.pumpAndSettle();
    expect(port.ids, [id, id]);
    expect(await drafts.pendingSubmissions('trade:p1'), isEmpty);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('trade-chat-input')))
          .controller!
          .text,
      isEmpty,
    );
    await drafts.flush();
    await t.pumpWidget(const SizedBox());
    model.dispose();
    await port.pushes.close();
  });
  testWidgets(
    'trade attachment change during pending receipt keeps new draft',
    (t) async {
      size(t, const Size(1000, 800));
      final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
      final port = SlowTrade();
      final model = MarketplaceChatController(port);
      await model.open('p1');
      await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
      await t.pumpAndSettle();
      model.attachment = const MarketChatAttachment('first', 'First');
      await t.enterText(find.byKey(const Key('trade-chat-input')), 'same');
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pump();
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pump();
      expect(port.ids.length, 1);
      await t.tap(find.byKey(const Key('trade-chat-attachment-remove')));
      await t.pump();
      port.reply.complete({'status': 'sent'});
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('trade-chat-input')))
            .controller!
            .text,
        'same',
      );
      expect((await drafts.read('trade:p1'))['text'], 'same');
      expect((await drafts.read('trade:p1'))['order'], isNull);
      await drafts.flush();
      await t.pumpWidget(const SizedBox());
      model.dispose();
      await port.pushes.close();
    },
  );
  testWidgets(
    'trade retry confirms composer and next submit cannot duplicate',
    (t) async {
      size(t, const Size(1000, 800));
      final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
      final port = SlowTrade();
      final model = MarketplaceChatController(port);
      await model.open('p1');
      await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('trade-chat-input')), 'A');
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pump();
      port.reply.complete({'status': 'rejected'});
      await t.pumpAndSettle();
      final id = model.outgoing.single.clientMessageId;
      port.reply = Completer();
      final retry = model.resend(model.outgoing.single);
      await t.pump();
      port.reply.complete({'status': 'sent'});
      await retry;
      await t.pumpAndSettle();
      expect(port.ids, [id, id]);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('trade-chat-input')))
            .controller!
            .text,
        isEmpty,
      );
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pumpAndSettle();
      expect(port.ids, [id, id]);
      expect(await drafts.pendingSubmissions('trade:p1'), isEmpty);
      await drafts.flush();
      await t.pumpWidget(const SizedBox());
      model.dispose();
      await port.pushes.close();
    },
  );
  testWidgets('group reply change during pending receipt keeps new draft', (
    t,
  ) async {
    size(t, const Size(1000, 800));
    final fixture = group.SpaceFixture()..holdSends = true;
    addTearDown(fixture.close);
    final groups = MessageGroups(fixture.session);
    final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
    final key = 'group:${group.groupKey}';
    drafts.write(key, {
      'text': 'same',
      'reply': {
        'id': 1,
        'sequence': 1,
        'body': 'quoted',
        'createdAt': DateTime.utc(2026).toIso8601String(),
        'senderName': 'Peer',
        'isSelf': false,
      },
    });
    await t.pumpWidget(
      app(
        drafts,
        MessageGroupsScope(
          groups: groups,
          child: ListenableBuilder(
            listenable: groups,
            builder: (_, _) => groups.selected == null
                ? const SizedBox()
                : SpaceConversation(
                    model: groups.chat,
                    space: groups.selected!,
                    showBack: false,
                  ),
          ),
        ),
      ),
    );
    groups.setVisible(true);
    await t.pumpAndSettle();
    groups.open(groups.groups.first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('social-spaces-send')));
    await t.pumpAndSettle();
    expect(fixture.pendingSend, isNotNull);
    // User 12-13: the text leaves the box at once (with its reply) and waits
    // as a sending bubble. Type exactly the same text again, unreplied.
    expect(find.byKey(const Key('chat-reply-cancel')), findsNothing);
    await t.enterText(find.byKey(const Key('social-spaces-draft')), 'same');
    await t.pump();
    fixture.finishSend();
    await t.pumpAndSettle();
    expect(
      t
          .widget<TextField>(find.byKey(const Key('social-spaces-draft')))
          .controller!
          .text,
      'same',
    );
    expect((await drafts.read(key))['reply'], isNull);
    await drafts.flush();
    await t.pumpWidget(const SizedBox());
    groups.dispose();
    await t.pump();
  });
}

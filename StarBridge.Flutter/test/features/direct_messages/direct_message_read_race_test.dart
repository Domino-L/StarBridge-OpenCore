import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/direct_message_refresh.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/bridge_direct_messages.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_read_retry.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_reply.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import 'bridge_direct_messages_test.dart' as wire;
import 'direct_messages_test.dart' as fixtures;

// 0.7.4 TODO 29 step 2a: the identity notice starts quiet and turns grey
// after three seconds (timing in direct_message_identity_notice_test); the
// old one-line banner text is gone. Either phase counts as the notice.
final _identityBanner = find.byWidgetPredicate(
  (w) =>
      w.key == const ValueKey('direct-identity-quiet') ||
      w.key == const ValueKey('direct-identity-grey'),
);
const _oldBanner = '当前账号暂无法读取私信，请检查登录与账号状态。';

/// R1 P3: exactly one notice phase, and the retired banner never comes back.
void _expectIdentityNotice() {
  expect(_identityBanner, findsOneWidget);
  expect(find.text(_oldBanner), findsNothing);
}

const _newSubject = 'other-test-subject';
const _newRef = '00000000000000000000000000000002';
const _newName = 'New account peer';
const _oldDraft = 'old account draft';
const _secondRef = '00000000000000000000000000000003';

void main() {
  test(
    'bridge reports a superseded read separately from identity failure',
    () async {
      final host = _Harness();
      final held = host.held;
      addTearDown(host.close);
      final stale = expectLater(
        host.adapter.history(wire.reference),
        throwsA(isA<DirectReadSuperseded>()),
      );
      await pumpEventQueue();
      final latest = host.adapter.history(wire.reference);
      await pumpEventQueue();
      expect(held, hasLength(2));
      await host.respond(held.first, _page(1, 'stale bridge reply'));
      await host.respond(held.last, _page(2, 'latest bridge reply'));
      expect((await latest).messages.single.sequence, 2);
      await stale;
    },
  );

  testWidgets('background history and a later send both complete', (t) async {
    final (host, module, held) = await _open(t, holdSend: true);
    final reception = module.receive();
    await t.pump();
    final first = held.single;
    module.editDraft('synthetic outgoing');
    await module.send();
    await t.pump();
    final send = held.last;
    expect(send.name, 'directMessages.send');

    await host.respond(first, _page(2, 'received during send'));
    await t.pump();
    expect(await reception, DirectMessageReceiveResult.changed);
    expect(module.messages.map((m) => m.sequence), [1, 2]);
    expect(module.rows, isNotEmpty);
    expect(_identityBanner, findsNothing);
    expect(
      find.byKey(const ValueKey('chat-history-sync-failed')),
      findsNothing,
    );

    final sent = _page(3, 'synthetic outgoing');
    final sentRow = ((sent['messages'] as List).single as Map)
        .cast<String, Object?>();
    sentRow['incoming'] = false;
    sentRow['messageId'] = send.payload['clientMessageId'];
    await host.respond(send, {
      'schemaVersion': 1,
      'targetRef': wire.reference,
      'status': 'sent',
      'message': sentRow,
    });
    await t.pump();
    expect(module.outgoing.single.state, DirectOutgoingState.confirmed);
    final latest = held.last;
    expect(latest.payload['after'], 2);
    final latestPage = _page(4, 'latest history');
    await host.respond(latest, {
      ...latestPage,
      'oldestSequence': 3,
      'messages': [sentRow, ...(latestPage['messages'] as List)],
    });
    await t.pumpAndSettle();
    expect(module.messages.map((m) => m.sequence), [1, 2, 3, 4]);
    expect(module.outgoing, isEmpty);
    expect(_historyText('latest history'), findsOneWidget);
    expect(_identityBanner, findsNothing);
  });

  testWidgets('a superseded standalone history read is silently retried once', (
    t,
  ) async {
    final (host, module, held) = await _open(t);
    final reception = module.receive();
    await t.pump();
    final first = held.single;
    final laterDirectory = host.adapter.directory();
    await t.pump();
    expect(await laterDirectory, isNotEmpty);
    await host.respond(first, _page(2, 'discarded history'));
    await t.pump();
    expect(await reception, DirectMessageReceiveResult.skipped);
    expect(held, hasLength(2));
    expect(module.messages.single.sequence, 1);
    expect(module.rows, isNotEmpty);
    expect(_identityBanner, findsNothing);
    expect(
      find.byKey(const ValueKey('chat-history-sync-failed')),
      findsNothing,
    );

    await host.respond(held.last, _page(3, 'quiet retry history'));
    await t.pumpAndSettle();
    expect(module.messages.map((m) => m.sequence), [1, 3]);
    expect(_historyText('quiet retry history'), findsOneWidget);
    expect(held, hasLength(2));
  });

  testWidgets('manual history refresh wins over the earlier polling reply', (
    t,
  ) async {
    final (host, module, held) = await _open(t);
    final reception = module.receive();
    await t.pump();
    final first = held.single;
    final discarded = expectLater(
      reception,
      completion(DirectMessageReceiveResult.invalidated),
    );
    final manual = module.load(newer: true);
    await t.pump();
    expect(held, hasLength(2));
    await host.respond(held.last, _page(3, 'newest refresh'));
    await manual;
    await t.pump();
    await host.respond(first, _page(2, 'stale polling reply'));
    await discarded;
    await t.pumpAndSettle();

    expect(module.messages.map((m) => m.sequence), [1, 3]);
    expect(module.rows, isNotEmpty);
    expect(module.error, isNull);
    expect(module.historySyncError, isNull);
    expect(find.text('stale polling reply'), findsNothing);
    expect(_identityBanner, findsNothing);
  });

  testWidgets(
    'a changed account snapshot rejects old history and clears chat',
    (t) async {
      final (host, module, held) = await _open(t);
      final reception = module.receive();
      await t.pump();
      final first = held.single;
      host.subject = 'other-test-subject';
      final newAccount = host.adapter.directory();
      final identityFailure = expectLater(
        newAccount,
        throwsA(
          isA<DirectReadFailure>().having(
            (e) => e.code,
            'code',
            'identity_unavailable',
          ),
        ),
      );
      await t.pump();
      await host.respond(first, _page(2, 'old account history'));
      await t.pumpAndSettle();
      await identityFailure;
      await reception;

      expect(module.error, 'identity_unavailable');
      expect(module.messages, isEmpty);
      expect(module.rows, isEmpty);
      _expectIdentityNotice();
    },
  );

  for (final code in [
    'directMessages.identity_unavailable',
    'account.reauthorization_required',
  ]) {
    testWidgets('superseded history still reports $code', (t) async {
      final (host, module, held) = await _open(t, holdSend: true);
      module.editDraft('unsent fixture');
      await module.send();
      await t.pump();
      expect(module.outgoing, hasLength(1));
      final send = held.removeLast();
      expect(send.name, 'directMessages.send');
      module.editDraft(_oldDraft);

      final reception = module.receive();
      await t.pump();
      final old = held.single;
      final manual = module.load(newer: true);
      await t.pump();
      await host.respond(held.last, _page(3, 'newest before identity loss'));
      await manual;
      await t.pump();
      expect(_historyText('newest before identity loss'), findsOneWidget);
      expect(module.draft, _oldDraft);
      expect(_identityBanner, findsNothing);

      await host.fail(old, code);
      await t.pump();
      await reception;
      // R1 P1-2: only the relay's 401 proves the same account; the Host's
      // reauthorization code can mean a missing or mismatched session.
      if (code == 'account.reauthorization_required') {
        _expectCleared(module);
        expect(module.identityRefused, isFalse);
        expect(module.outbox.hasPending, isFalse);
        _expectIdentityNotice();
        await host.fail(send, 'directMessages.identity_unavailable');
        await t.pump();
        return;
      }
      expect(module.error, 'identity_unavailable');
      expect(module.identityRefused, isTrue);
      expect(module.rows.single.ref, wire.reference);
      expect(module.selected?.ref, wire.reference);
      expect(module.messages.last.text, 'newest before identity loss');
      expect(module.draft, _oldDraft);
      expect(module.outgoing.single.text, 'unsent fixture');
      expect(module.outbox.hasPending, isTrue);
      _expectIdentityNotice();
      await host.fail(send, 'directMessages.identity_unavailable');
      await t.pump();
      module.outbox.clear();
    });
  }

  // 0.7.4 TODO 29 (archived R2 P1): leaving X cancelled its read, so the
  // bridge dropped X's late identity failure and Y stayed without a banner.
  for (final code in [
    'directMessages.identity_unavailable',
    'account.reauthorization_required',
  ]) {
    testWidgets('a conversation left behind still reports $code', (t) async {
      final (host, module, held) = await _open(t, secondRow: true);
      final reception = module.receive();
      await t.pump();
      final old = held.single;
      final second = module.rows.singleWhere((row) => row.ref == _secondRef);
      final opened = module.open(second);
      await t.pump();
      await host.respond(held.last, _page(4, 'second peer', ref: _secondRef));
      await opened;
      await t.pump();
      expect(module.selected?.ref, _secondRef);
      expect(module.messages.single.text, 'second peer');
      expect(_identityBanner, findsNothing);

      await host.fail(old, code);
      await t.pump();
      await reception;
      if (code == 'account.reauthorization_required') {
        _expectCleared(module); // R1 P1-2: cannot prove the account.
        expect(module.identityRefused, isFalse);
        _expectIdentityNotice();
        return;
      }
      expect(module.error, 'identity_unavailable');
      expect(module.identityRefused, isTrue);
      expect(module.rows.map((row) => row.ref), [wire.reference, _secondRef]);
      expect(module.selected?.ref, _secondRef);
      expect(module.messages.single.text, 'second peer');
      expect(module.draft, isEmpty);
      _expectIdentityNotice();
    });
  }

  testWidgets(
    'account switch after refusal clears every old field before publication',
    (t) async {
      final (host, module, held) = await _open(t, holdSend: true);
      module.editDraft('old queued text');
      await module.send();
      await t.pump();
      expect(held.removeLast().name, 'directMessages.send');
      module.editDraft(_oldDraft);
      await _refuse(t, host, module);
      expect(module.messages.single.text, 'first history');
      expect(module.draft, _oldDraft);
      expect(module.outgoing.single.text, 'old queued text');

      var switchObserved = false;
      var sawEmptyFrame = false;
      var sawNewFrame = false;
      module.addListener(() {
        // After the switch nothing may stay refused with old content, and no
        // frame may carry the old account's row (R1 P2 a).
        if (!switchObserved) return;
        expectSync(module.identityRefused, isFalse);
        expectSync(
          module.rows.any((row) => row.ref == wire.reference),
          isFalse,
        );
        expectSync(module.selected, isNull);
        expectSync(module.messages, isEmpty);
        expectSync(module.draft, isEmpty);
        expectSync(module.outbox.hasPending, isFalse);
        if (module.rows.isEmpty) sawEmptyFrame = true;
        if (module.rows.any((row) => row.ref == _newRef)) {
          expectSync(sawEmptyFrame, isTrue);
          sawNewFrame = true;
        }
      });

      // Observe the bridge signal itself so retaining content for both identity
      // signals cannot make the listener quietly ignore the account boundary.
      final changes = host.adapter.readInvalidations.listen((event) {
        if (event == DirectMessageInvalidation.identityLost) {
          switchObserved = true;
          expectSync(
            module.rows,
            isEmpty,
            reason: 'old rows must clear at identityLost',
          );
          expectSync(module.identityRefused, isFalse);
          expectSync(module.selected, isNull);
          expectSync(module.messages, isEmpty);
          expectSync(module.draft, isEmpty);
          expectSync(module.outbox.hasPending, isFalse);
          sawEmptyFrame = true;
        }
      });
      addTearDown(changes.cancel);
      host.subject = _newSubject;
      await module.retryIdentity();
      await t.pump();
      expect(sawEmptyFrame, isTrue);
      expect(find.text('first history'), findsNothing);
      expect(find.text(_oldDraft), findsNothing);

      host.holdNextDirectory = true;
      final replacement = module.refresh();
      await t.pump();
      expect(host.heldDirectory, isNotNull);
      expect(module.rows, isEmpty);
      expect(find.textContaining(_newName), findsNothing);
      await host.respond(host.heldDirectory!, host.currentDirectory);
      await replacement;
      await t.pump();
      expect(sawNewFrame, isTrue);
      expect(module.rows.single.ref, _newRef);
      expect(find.textContaining(_newName), findsOneWidget);
      expect(find.text(_oldDraft), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  // R2 P1-3: an old same-account 401 must not fence an account check or a
  // hard failure that is already in flight.
  testWidgets('a refusal cannot swallow an in-flight account switch', (
    t,
  ) async {
    final (host, module, held) = await _open(t);
    final reading = module.load().catchError((_) {});
    await t.pump();
    final history = held.removeLast();
    host.holdNextAccount = true;
    final other = host.adapter.directory().then<Object?>(
      (rows) => rows,
      onError: (Object error) => error,
    );
    await t.pump();
    expect(host.heldAccount, isNotNull);
    await host.fail(history, 'directMessages.identity_unavailable');
    await reading;
    await t.pump();
    expect(module.identityRefused, isTrue);
    expect(module.rows, isNotEmpty);

    host.subject = _newSubject;
    await host.respond(host.heldAccount!, _signedIn);
    await t.pump();
    expect(await other, isA<DirectReadFailure>());
    _expectCleared(module);
    expect(module.identityRefused, isFalse);
  });

  testWidgets('a refusal cannot swallow a later hard identity failure', (
    t,
  ) async {
    final (host, module, held) = await _open(t);
    final first = module.load().catchError((_) {});
    await t.pump();
    final refused = held.removeLast();
    final second = host.adapter
        .history(wire.reference)
        .then<Object?>((page) => page, onError: (Object error) => error);
    await t.pump();
    final hard = held.removeLast();
    await host.fail(refused, 'directMessages.identity_unavailable');
    await first;
    await t.pump();
    expect(module.identityRefused, isTrue);

    await host.fail(hard, 'account.reauthorization_required');
    await t.pump();
    expect(await second, isA<DirectReadFailure>());
    _expectCleared(module);
    expect(module.identityRefused, isFalse);
  });

  testWidgets('account.changed clears a refused chat and queue', (t) async {
    final (host, module, _) = await _open(t);
    module.editDraft(_oldDraft);
    await _refuse(t, host, module);
    module.outbox.enqueue(module.selected!, 'queued fixture');
    host.holdNextDirectory = true;
    final recovering = module.retryIdentity();
    await t.pump();
    final stale = host.heldDirectory;
    expect(stale, isNotNull);
    host.holdNextDirectory = true;
    await host.connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'account.changed',
        sessionGeneration: host.session.activeGeneration,
        sequence: 1,
        payload: const {},
      ),
    );
    await t.pump();
    expect(module.rows, isEmpty);
    expect(module.messages, isEmpty);
    expect(module.draft, isEmpty);
    expect(module.outbox.hasPending, isFalse);
    expect(module.identityRefused, isFalse);
    await recovering;
    expect(host.heldDirectory, isNotNull);
    expect(host.heldDirectory, isNot(same(stale)));
    await host.respond(host.heldDirectory!, host.currentDirectory);
    await t.pump();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mismatching response context clears a refused chat', (t) async {
    final (host, module, held) = await _open(t);
    module.editDraft(_oldDraft);
    await _refuse(t, host, module);
    module.outbox.enqueue(module.selected!, 'queued fixture');
    final reading = module.load();
    await t.pump();
    await host.respond(
      held.last,
      _page(2, 'foreign response'),
      responseSubject: _newSubject,
    );
    await reading;
    await t.pump();
    _expectCleared(module);
    expect(module.outbox.hasPending, isFalse);
    expect(find.text('foreign response'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'shared directory retains its publication on refusal and clears it on loss',
    (t) async {
      final (host, module, _) = await _open(t, sharedDirectory: true);
      final source = host.reception!;
      final publications = <int>[];
      source.unread.addListener(() => publications.add(source.unread.value));
      expect(source.unread.value, 1);
      await _refuse(t, host, module);
      expect(source.unread.value, 1);
      expect(publications, isEmpty);
      host.subject = _newSubject;
      await module.retryIdentity();
      await t.pump();
      expect(source.unread.value, 0);
      expect(publications, [0]);
      _expectCleared(module);
      await t.pumpWidget(const SizedBox());
      source.dispose();
      host.reception = null;
    },
  );

  testWidgets('directory discovers account switch and clears views before '
      'publishing the replacement in any frame', (t) async {
    final (host, module, held) = await _open(t, sharedDirectory: true);
    final source = host.reception!;
    final second = DirectMessagesModule(
      source.borrow(BridgeDirectMessages(host.session)),
    );
    await second.refresh();
    final opened = second.open(second.rows.single);
    await t.pump();
    // The shared directory also wakes the first view's newer read; answer
    // each read by what it asks for, not by arrival order.
    final background = held.singleWhere((r) => r.payload.containsKey('after'));
    held.remove(background);
    await host.respond(held.removeLast(), _page(1, 'second old history'));
    await host.respond(background, _page(2, 'first newer history'));
    await opened;
    await t.pump();
    module.editDraft(_oldDraft);
    second.editDraft(_oldDraft);
    await t.pump();
    expect(_historyText('first history'), findsOneWidget);
    expect(source.unread.value, 1);

    final manual = module.load(newer: true);
    await t.pump();
    expect(held, hasLength(1));
    host.holdNextAccount = true;
    final directory = second.receive(directoryOnly: true, freshDirectory: true);
    await t.pump();
    expect(host.heldAccount, isNotNull);
    expect(module.selected, isNotNull);
    expect(second.selected, isNotNull);

    // Listeners fire inside a pump: expectSync, the same check.
    void expectNoMixedState(DirectMessagesModule view) {
      if (view.rows.any((row) => row.ref == _newRef)) {
        expectSync(view.selected, isNull);
        expectSync(view.messages, isEmpty);
        expectSync(view.draft, isEmpty);
      }
    }

    module.addListener(() => expectNoMixedState(module));
    second.addListener(() => expectNoMixedState(second));
    host.subject = _newSubject;
    await host.respond(host.heldAccount!, _signedIn);
    await t.pump();
    await directory;
    await manual;
    _expectCleared(module);
    _expectCleared(second);
    expect(source.unread.value, 0);
    _expectIdentityNotice();
    expect(find.text('first history'), findsNothing);
    expect(find.textContaining(_newName), findsNothing);

    host.holdNextDirectory = true;
    final replacement = second.refresh();
    await t.pump();
    expect(host.heldDirectory, isNotNull);
    _expectCleared(module);
    expect(find.textContaining(_newName), findsNothing);
    await host.respond(host.heldDirectory!, host.currentDirectory);
    for (var frame = 0; frame < 3; frame++) {
      await t.pump();
      expectNoMixedState(module);
      expectNoMixedState(second);
      expect(find.text('first history'), findsNothing);
      expect(find.text(_oldDraft), findsNothing);
    }
    await replacement;
    expect(module.rows.single.ref, _newRef);
    expect(second.rows.single.ref, _newRef);
    expect(find.textContaining(_newName), findsOneWidget);
    expect(_identityBanner, findsNothing);
    expect(source.unread.value, 2);
    // The shared directory polls; stop it before the pending-timer check.
    await t.pumpWidget(const SizedBox());
    second.dispose();
    source.dispose();
    host.reception = null;
  });

  testWidgets('Core retains trade drafts on refresh and retires queued cards '
      'with the account', (t) async {
    final (host, module, held) = await _open(
      t,
      holdSend: true,
      sharedDirectory: true,
      coreEnabled: true,
    );
    expect(module.supportsTradeContext, isTrue);
    final replies = module.port as DirectMessageReplyPort;
    expect(await replies.readRepliesAvailable(), isTrue);
    expect(
      host.requests.any((r) => r.name == 'communities.chatFeatures'),
      isFalse,
    );

    const order = DirectOrderContext('ORDER-42', 'Test listing');
    module.setOrderContext(order);
    module.editDraft('Ask about this listing');
    await module.refresh();
    await t.pump();
    expect(module.pendingOrder, same(order));
    expect(module.draft, 'Ask about this listing');
    expect(module.selected?.ref, wire.reference);
    await module.send();
    await t.pump();
    final write = held.singleWhere((r) => r.name == 'directMessages.send');
    expect(write.payload['targetRef'], wire.reference);
    expect(write.payload['orderNumber'], 'ORDER-42');
    expect(module.outgoing.single.order, same(order));
    module.setOrderContext(
      const DirectOrderContext('ORDER-43', 'Other listing'),
    );
    module.editDraft(_oldDraft);

    host.subject = _newSubject;
    await module.refresh();
    await t.pump();
    _expectCleared(module);
    expect(module.pendingOrder, isNull);
    expect(module.outbox.hasPending, isFalse);

    await host.fail(write, 'directMessages.target_changed');
    await module.refresh();
    await t.pump();
    expect(module.rows.single.ref, _newRef);
    expect(module.pendingOrder, isNull);
    expect(module.draft, isEmpty);
    expect(
      host.requests.where((r) => r.name == 'directMessages.send'),
      hasLength(1),
    );

    await t.pumpWidget(const SizedBox());
    host.reception!.dispose();
    host.reception = null;
  });

  testWidgets('Core queues the visible order reply during identity recovery', (
    t,
  ) async {
    final (host, module, held) = await _open(
      t,
      holdSend: true,
      coreEnabled: true,
    );
    final reply = DirectMessageReplyState(module);
    addTearDown(reply.dispose);
    await reply.refresh();
    final orderMessage = DirectMessage(
      1,
      '9007199254740993',
      true,
      'Order card',
      DateTime.utc(2026, 11, 25),
      'trade_order',
      tradeContext: const DirectOrderContext('ORDER-42', 'Test listing'),
    );
    reply.start(orderMessage);
    module.editDraft('Reply to the listing');

    await _refuse(t, host, module);
    expect(reply.replying, same(orderMessage));
    await module.send(replyToMessageId: reply.consume());
    await t.pump();
    expect(
      host.requests.where((r) => r.name == 'directMessages.send'),
      isEmpty,
    );
    expect(module.outgoing.single.replyToMessageId, orderMessage.id);

    await module.retryIdentity();
    await t.pump();
    final write = held.singleWhere((r) => r.name == 'directMessages.send');
    expect(write.payload['replyToMessageId'], orderMessage.id);
    expect(write.payload['tradeReply'], isTrue);
    expect(write.payload.containsKey('orderNumber'), isFalse);
    module.updateAccountAccess(signedOut: true, authorizationExpired: false);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a real error from the retired account leaves the new chat intact',
    (t) async {
      final (host, module, held) = await _open(t);
      final retiring = BridgeDirectMessages(host.session);
      addTearDown(retiring.close);
      final expired = expectLater(
        retiring.history(wire.reference),
        throwsA(
          isA<DirectReadFailure>().having(
            (error) => error.code,
            'code',
            'identity_unavailable',
          ),
        ),
      );
      await t.pump();
      final old = held.single;
      host.subject = _newSubject;
      await module.refresh();
      _expectCleared(module);
      await module.refresh();
      final open = module.open(module.rows.single);
      await t.pump();
      await host.respond(
        held.last,
        _page(1, 'new account history', ref: _newRef),
      );
      await open;
      module.editDraft('new account draft');
      await t.pump();
      // In the history, not the row preview that also shows the newest text.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey(_newRef)),
          matching: find.text('new account history'),
        ),
        findsOneWidget,
      );
      expect(_identityBanner, findsNothing);

      await host.fail(old, 'directMessages.identity_unavailable');
      await expired;
      await t.pump();
      expect(module.rows.single.ref, _newRef);
      expect(module.selected?.ref, _newRef);
      expect(module.draft, 'new account draft');
      expect(module.messages.single.text, 'new account history');
      expect(_identityBanner, findsNothing);
    },
  );

  testWidgets('continued competition yields after one immediate retry', (
    t,
  ) async {
    final (host, module, held) = await _open(t);
    final reception = module.receive();
    await t.pump();
    for (var attempt = 0; attempt < 2; attempt++) {
      expect(held, hasLength(attempt + 1));
      final competing = host.adapter.directory();
      await t.pump();
      expect(await competing, isNotEmpty);
      await host.respond(held[attempt], _page(2, 'superseded'));
      await t.pump();
    }
    expect(await reception, DirectMessageReceiveResult.skipped);
    expect(held, hasLength(2));
    expect(module.messages.single.sequence, 1);
    expect(_identityBanner, findsNothing);

    await t.pump(const Duration(seconds: 1));
    expect(held, hasLength(3));
    await host.respond(held.last, _page(3, 'arrived on the next poll'));
    await t.pump();
    expect(module.messages.map((message) => message.sequence), [1, 3]);
  });

  for (final remove in [false, true]) {
    testWidgets(
      'page ${remove ? 'removal' : 'visibility loss'} revokes its retry',
      (t) async {
        final (host, module, held) = await _open(t);
        final reception = module.receive();
        await t.pump();
        final competing = host.adapter.directory();
        await t.pump();
        await competing;
        final stale = held.single;
        if (remove) {
          await t.pumpWidget(const SizedBox.shrink());
        } else {
          await t.pumpWidget(_view(host, module, visible: false));
          await t.pumpWidget(_view(host, module));
        }
        await host.respond(stale, _page(2, 'superseded on exit'));
        await t.pump();
        expect(await reception, DirectMessageReceiveResult.skipped);
        expect(held, hasLength(1));
        expect(module.messages.single.sequence, 1);
        expect(module.error, isNull);
        if (remove) {
          await t.pump(const Duration(seconds: 2));
          expect(held, hasLength(1));
        }
      },
    );
  }

  test('a queued retry cannot pass to a replacement viewport', () {
    final retry = DirectMessageReadRetry();
    final page = retry.attach()..setVisible(true);
    final nextPage = retry.attach();
    var reads = 0;
    Future<void> read(bool _) async {
      reads++;
    }

    retry.schedule(retry.capture(), directoryOnly: false);
    retry.drain(markingRead: true, read: read);
    expect(reads, 0);

    page.dispose();
    nextPage.setVisible(true);
    retry.drain(markingRead: false, read: read);
    expect(reads, 0);
    retry.dispose();
  });
}

Future<void> _refuse(
  WidgetTester tester,
  _Harness host,
  DirectMessagesModule module,
) async {
  final reading = module.load();
  await tester.pump();
  await host.fail(
    host.held.removeLast(),
    'directMessages.identity_unavailable',
  );
  await reading;
  await tester.pump();
  expect(module.identityRefused, isTrue);
}

void _expectCleared(DirectMessagesModule module) {
  expect(module.rows, isEmpty);
  expect(module.selected, isNull);
  expect(module.messages, isEmpty);
  expect(module.draft, isEmpty);
  expect(module.error, 'identity_unavailable');
}

Finder _historyText(String text) => find.descendant(
  of: find.byKey(const ValueKey(wire.reference)),
  matching: find.text(text),
);

Future<(_Harness, DirectMessagesModule, List<BridgeEnvelope>)> _open(
  WidgetTester t, {
  bool holdSend = false,
  bool sharedDirectory = false,
  bool secondRow = false,
  bool coreEnabled = false,
}) async {
  final host = _Harness(holdSend: holdSend, coreEnabled: coreEnabled)
    ..secondRow = secondRow;
  final held = host.held;
  final account = ValueNotifier(
    const AccountProjection.loading().copyWith(
      generation: host.session.activeGeneration,
      sessionState: AccountSessionState.signedIn,
    ),
  );
  if (sharedDirectory) {
    host.reception = DirectMessageRefresh(
      BridgeDirectMessages(host.session),
      account,
    );
  }
  final module = DirectMessagesModule(
    host.reception?.borrow(host.adapter) ?? host.adapter,
  );
  addTearDown(() async {
    module.dispose();
    host.reception?.dispose();
    account.dispose();
    await host.close();
  });
  final ready = module.refresh();
  await t.pump();
  await ready;
  final opened = module.open(
    module.rows.singleWhere((row) => row.ref == wire.reference),
  );
  await t.pump();
  await host.respond(held.removeLast(), _page(1, 'first history'));
  await opened;

  await t.pumpWidget(_view(host, module));
  await t.pumpAndSettle();
  expect(module.messages.single.sequence, 1);
  return (host, module, held);
}

Widget _view(
  _Harness host,
  DirectMessagesModule module, {
  bool visible = true,
}) {
  const locale = Locale('zh', 'CN');
  final base = fixtures.app(locale, () => host.adapter) as MaterialApp;
  return MaterialApp(
    locale: locale,
    supportedLocales: base.supportedLocales,
    localizationsDelegates: base.localizationsDelegates,
    theme: base.theme,
    home: Scaffold(
      body: NativeViewportScope(
        active: visible,
        child: DirectMessagesPage(
          createPort: () => host.adapter,
          sharedModule: module,
          onBack: () {},
        ),
      ),
    ),
  );
}

const _signedIn = {'schemaVersion': 1, 'state': 'signedIn'};

final class _Harness extends wire.Harness {
  _Harness({this.holdSend = false, super.coreEnabled})
    : super(sendCapability: true);

  final bool holdSend;
  final held = <BridgeEnvelope>[];
  String subject = 'test-subject';
  DirectMessageRefresh? reception;
  bool holdNextAccount = false, holdNextDirectory = false, secondRow = false;
  BridgeEnvelope? heldAccount, heldDirectory;

  Map<String, Object?> get currentDirectory => subject == _newSubject
      ? {
          'schemaVersion': 1,
          'conversations': [
            {
              ...(wire.directory()['conversations'] as List).single as Map,
              'targetRef': _newRef,
              'callsign': _newName,
              'unreadCount': 2,
              'state': 'friend',
            },
          ],
          'totalUnread': 2,
        }
      : secondRow
      ? {
          ...wire.directory(),
          'conversations': [
            ...wire.directory()['conversations'] as List,
            {
              ...(wire.directory()['conversations'] as List).single as Map,
              'targetRef': _secondRef,
              'callsign': 'Second peer',
              'unreadCount': 0,
              'state': 'friend',
            },
          ],
        }
      : wire.directory();

  @override
  Future<void> reply(BridgeEnvelope request) async {
    if (request.name == 'account.getCurrent') {
      if (holdNextAccount) {
        holdNextAccount = false;
        heldAccount = request;
      } else {
        await respond(request, _signedIn);
      }
      return;
    }
    if ((request.name == 'directMessages.read' &&
            request.payload.containsKey('targetRef')) ||
        (holdSend && request.name == 'directMessages.send')) {
      held.add(request);
      return;
    }
    if (holdNextDirectory) {
      holdNextDirectory = false;
      heldDirectory = request;
      return;
    }
    await respond(request, currentDirectory);
  }

  Future<void> fail(BridgeEnvelope request, String code) => connection.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      accountContext: request.accountContext,
      status: 'error',
      error: BridgeErrorBody(code: code, message: 'fixture', retryable: false),
      payload: const {},
    ),
  );

  Future<void> respond(
    BridgeEnvelope request,
    Map<String, Object?> payload, {
    String? responseSubject,
  }) => connection.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      accountContext:
          (responseSubject == null ? request.accountContext : null) ??
          BridgeAccountContext(
            environment: 'test',
            authority: 'scm',
            subject: responseSubject ?? subject,
          ),
      status: 'ok',
      payload: payload,
    ),
  );
}

Map<String, Object?> _page(
  int sequence,
  String text, {
  String ref = wire.reference,
}) => {
  ...wire.history(),
  'targetRef': ref,
  'messages': [
    {
      'sequence': sequence,
      'messageId': 'message-$sequence',
      'incoming': true,
      'text': text,
      'createdAt': '2026-09-06T12:00:00Z',
      'attachmentKind': null,
    },
  ],
  'oldestSequence': sequence,
  'latestSequence': sequence,
  'canSend': true,
};

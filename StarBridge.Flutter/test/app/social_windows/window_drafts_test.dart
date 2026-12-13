import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_drafts.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';
import 'package:starbridge_flutter/shared/composer_draft_binding.dart';
import 'package:starbridge_flutter/shared/conversation_drafts.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import '../../support/data_root_fixture.dart';

final class DraftClient implements ConversationDrafts {
  DraftClient(this.store, this.owner);
  final WindowDraftStore store;
  final String owner;
  @override
  Future<ConversationDraft> read(String key) async => store.read(owner, key);
  @override
  void write(String key, ConversationDraft value) =>
      store.write(owner, key, value);
  @override
  Future<void> flush() async => store.flush();
}

class ChatPort
    implements DirectMessagesPort, DirectMessageSender, DirectMessageTradePort {
  bool fail = false;
  @override
  bool get coreEnabled => true;
  @override
  bool get supportsTradeContext => true;
  @override
  bool get supportsSending => true;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async => [
    for (final key in ['one', 'two'])
      Conversation(
        'ref-$key',
        key,
        '',
        DateTime.utc(2026),
        0,
        'friend',
        conversationKey: key,
      ),
  ];
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(ref, [], 0, 0, false, 'friend', canSend: true);
  @override
  Future<DirectSendResult> send(
    String ref,
    String text,
    String clientMessageId,
  ) => sendTrade(ref, text, clientMessageId);
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) async => fail
      ? const DirectSendResult('rejected', error: 'forbidden')
      : DirectSendResult(
          'sent',
          message: DirectMessage(
            1,
            clientMessageId,
            false,
            text,
            DateTime.utc(2026),
            order == null ? null : 'trade_order',
            clientMessageId: clientMessageId,
            tradeContext: order,
          ),
        );
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

Future<DirectMessagesModule> openDm(
  ConversationDrafts drafts, {
  ChatPort? port,
}) async {
  final module = DirectMessagesModule(port ?? ChatPort(), drafts: drafts);
  await module.refresh();
  await module.open(module.rows.first);
  return module;
}

void main() {
  test(
    'draft files follow a root change without deleting bootstrap drafts',
    () {
      final f = DataRootFixture();
      addTearDown(f.dispose);
      final directory = f.oldDirectory('ui-conversation-drafts-v1');
      const owner = 'synthetic-owner';
      final store = WindowDraftStore(directory, dataRoot: f.resolver);
      store.write(owner, 'dm:one', {'text': 'before'});
      store.flush();
      f.select();
      store.write(owner, 'dm:one', {'text': 'after'});
      store.flush();
      expect(
        WindowDraftStore(directory).read(owner, 'dm:one')['text'],
        'before',
      );
      expect(
        WindowDraftStore(
          f.newFile('ui-conversation-drafts-v1/placeholder').parent,
        ).read(owner, 'dm:one')['text'],
        'after',
      );
    },
  );
  late Directory directory;
  late WindowDraftStore store;
  setUp(() {
    directory = Directory('.dart_tool/cx-rules-b-drafts');
    directory.createSync(recursive: true);
    store = WindowDraftStore(directory);
  });
  tearDown(() {
    store.flush();
    directory.deleteSync(recursive: true);
  });

  test(
    'DM survives close, reopen, reclaim rebuild and conversation switch',
    () async {
      final client = DraftClient(store, 'account-A');
      var module = await openDm(client);
      module.editDraft('draft A');
      module.setOrderContext(const DirectOrderContext('order-1', 'Order'));
      await module.open(module.rows.last);
      module.editDraft('draft B');
      await module.open(module.rows.first);
      expect(module.draft, 'draft A');
      expect(module.pendingOrder?.reference, 'order-1');
      await client.flush();
      module.dispose();
      for (var rebuild = 0; rebuild < 2; rebuild++) {
        module = await openDm(
          DraftClient(WindowDraftStore(directory), 'account-A'),
        );
        expect(module.draft, 'draft A');
        expect(module.pendingOrder?.reference, 'order-1');
        module.dispose();
      }
    },
  );

  test('sign out preserves A and B sees only its own empty slots', () async {
    final a = DraftClient(store, 'account-A');
    final module = await openDm(a);
    module.editDraft('private A');
    module.setTradeReply('parent-1');
    module.updateAccountAccess(signedOut: true, authorizationExpired: false);
    await a.flush();
    module.dispose();
    final b = await openDm(DraftClient(store, 'account-B'));
    expect(b.draft, isEmpty);
    b.dispose();
    final back = await openDm(a);
    expect(back.draft, 'private A');
    expect(store.read('account-A', 'dm:one')['tradeReply'], 'parent-1');
    back.dispose();
  });

  for (final fail in [false, true]) {
    test('DM send fail=$fail deletes only on confirmation', () async {
      final client = DraftClient(store, 'account-A');
      final module = await openDm(client, port: ChatPort()..fail = fail);
      module.editDraft('send me');
      await module.send();
      await pumpEventQueue();
      expect(
        store.read('account-A', 'dm:one')['text'],
        fail ? 'send me' : null,
      );
      module.dispose();
    });
  }

  test('user clearing text removes order and reply context', () async {
    final module = await openDm(DraftClient(store, 'account-A'));
    module.editDraft('clear me');
    module.setOrderContext(const DirectOrderContext('order-1', 'Order'));
    module.editDraft('');
    expect(store.read('account-A', 'dm:one'), isEmpty);
    module.dispose();
  });

  for (final kind in ['group', 'trade']) {
    test(
      '$kind composer restores after disposal with context and switching',
      () async {
        final client = DraftClient(store, 'account-A');
        var text = TextEditingController();
        var context = <String, Object?>{
          'order': {'number': 'order-2', 'label': 'Order'},
        };
        ComposerDraftBinding binding() => ComposerDraftBinding(
          text,
          extras: () => context,
          restore: (value) {
            context = Map.of(value)..remove('text');
          },
          changed: () {},
        );
        var bound = binding();
        bound.bind(client, '$kind:one');
        await pumpEventQueue();
        context = {
          'order': {'number': 'order-2', 'label': 'Order'},
        };
        text.text = 'draft';
        await bound.flush();
        bound.bind(client, '$kind:two');
        await pumpEventQueue();
        expect(text.text, isEmpty);
        bound.bind(client, '$kind:one');
        await pumpEventQueue();
        expect(text.text, 'draft');
        bound.dispose();
        text.dispose();
        text = TextEditingController();
        bound = binding();
        bound.bind(
          DraftClient(WindowDraftStore(directory), 'account-A'),
          '$kind:one',
        );
        await pumpEventQueue();
        expect(text.text, 'draft');
        expect((context['order'] as Map)['number'], 'order-2');
        context = {};
        text.clear();
        await bound.flush();
        bound.dispose();
        text.dispose();
        expect(
          WindowDraftStore(directory).read('account-A', '$kind:one'),
          isEmpty,
        );
      },
    );
  }

  test(
    'late read from previous generation is discarded by order A guard',
    () async {
      final reply = Completer<Object?>();
      final generation = WindowGeneration();
      final client = WindowDrafts((_, _) => reply.future, generation);
      final result = expectLater(
        client.read('dm:one'),
        throwsA(isA<WindowStaleResult>()),
      );
      generation.update(opening: 2);
      reply.complete({'text': 'old'});
      await result;
    },
  );

  test(
    'late draft read never replaces text typed since the read began',
    () async {
      final reply = Completer<Object?>();
      final client = WindowDrafts(
        (op, _) async => op == 'draftRead' ? reply.future : true,
        WindowGeneration(),
      );
      final read = client.read('dm:one');
      client.write('dm:one', {'text': 'new'});
      reply.complete({'text': 'old'});
      expect((await read)['text'], 'new');
      await client.flush();
    },
  );

  test(
    'disk writes debounce and explicit flush persists immediately',
    () async {
      store.write('account-A', 'dm:one', {'text': 'one'});
      store.write('account-A', 'dm:one', {'text': 'two'});
      expect(directory.listSync(), isEmpty);
      store.flush();
      expect(directory.listSync().length, 1);
      expect(
        WindowDraftStore(directory).read('account-A', 'dm:one')['text'],
        'two',
      );
    },
  );
  test(
    'confirmation after switch clears only the original send identity',
    () async {
      final client = DraftClient(store, 'account-A');
      final text = TextEditingController();
      final binding = ComposerDraftBinding(
        text,
        extras: () => {},
        restore: (_) {},
        changed: () {},
      );
      binding.bind(client, 'group:one');
      await pumpEventQueue();
      text.text = 'sent';
      final confirm = binding.sending();
      binding.capture();
      binding.bind(client, 'group:two');
      await pumpEventQueue();
      text.text = 'other conversation';
      await confirm();
      expect(store.read('account-A', 'group:one'), isEmpty);
      expect(
        store.read('account-A', 'group:two')['text'],
        'other conversation',
      );
      final second = binding.sending();
      text.clear();
      text.text = 'other conversation';
      await second();
      expect(
        store.read('account-A', 'group:two')['text'],
        'other conversation',
      );
      binding.dispose();
      text.dispose();
    },
  );
  test(
    'failed draft writes block reclaim and explicit flush retries them',
    () async {
      var refuse = true;
      final client = WindowDrafts((op, args) async {
        if (op == 'draftWrite' && refuse) return false;
        return true;
      }, WindowGeneration());
      client.write('dm:one', {'text': 'safe'});
      await expectLater(client.flush(), throwsStateError);
      refuse = false;
      await client.flush();
    },
  );
}

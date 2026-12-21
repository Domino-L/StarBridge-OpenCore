import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/app/social_windows/window_drafts.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/shared/draft_submission.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';

import 'window_drafts_test.dart' as dm;
import 'window_composer_drafts_test.dart' show app;
import 'send_ownership_review_test.dart' show SlowTrade;
import 'draft_submission_review_test.dart' show account, client;

import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import '../../features/social_spaces/social_spaces_page_test.dart' as room;

class HeldDm extends dm.ChatPort {
  final ids = <String>[];
  final reply = Completer<DirectSendResult>();
  @override
  Future<DirectSendResult> send(String ref, String text, String id) {
    ids.add(id);
    return reply.future;
  }
}

void main() {
  setUpAll(loadFonts);
  test('DM queued B persists before A receipt, C survives rebuild', () async {
    final directory = Directory('.dart_tool/r8a-queued-rebuild')
      ..createSync(recursive: true);
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = WindowDraftStore(directory);
    final drafts = dm.DraftClient(store, 'A');
    final port = HeldDm();
    var model = await dm.openDm(drafts, port: port);
    model.editDraft('A');
    await model.send();
    await pumpEventQueue();
    model.editDraft('B');
    await model.send(replyToMessageId: 'parent-B');
    await pumpEventQueue();
    final id = model.outgoing.last.id;
    expect(port.ids.length, 1);
    expect(model.draft, isEmpty);
    model.editDraft('C');
    await drafts.flush();
    model.dispose();
    model = await dm.openDm(dm.DraftClient(WindowDraftStore(directory), 'A'));
    expect(model.draft, 'C');
    final restored = model.outgoing.where((e) => e.text == 'B').single;
    expect(restored.id, id);
    expect(restored.replyToMessageId, 'parent-B');
    model.dispose();
    port.reply.complete(const DirectSendResult('unknown'));
    await drafts.flush();
  });

  test('DM persist failure keeps composer and reports quiet notice', () async {
    final authority = WindowDraftAuthority(store: WindowDraftStore(null));
    final owner = account('A');
    final drafts = WindowDrafts((op, args) async {
      if (args.containsKey('submission')) return {'persisted': false};
      return authority.handle(op, args, owner);
    }, WindowGeneration());
    final port = HeldDm();
    final model = await dm.openDm(drafts, port: port);
    model.editDraft('keep me');
    await model.send();
    await pumpEventQueue();
    expect(model.draft, 'keep me');
    expect(port.ids, isEmpty);
    expect(drafts.failedDrafts.value, contains('dm:one'));
    model.dispose();
    await drafts.flush();
  });

  test(
    'old DM sendId migrates atomically on read, retry retains binding',
    () async {
      final store = WindowDraftStore(null);
      final authority = WindowDraftAuthority(store: store);
      final owner = account('A');
      final drafts = client(authority, owner);
      drafts.write('dm:one', {
        'sendId': 'original-legacy-id',
        'text': 'legacy',
        'tradeReply': 'parent',
        'extra': 'keep',
      });
      await drafts.flush();
      // The very first read must already have moved the id to pending.
      final editing = await drafts.read('dm:one');
      final pending = await drafts.pendingSubmissions('dm:one');
      expect(pending.single.id, 'original-legacy-id');
      expect(pending.single.value['tradeReply'], 'parent');
      expect(editing['sendId'], isNull);
      expect(editing['extra'], 'keep');
      final model = await dm.openDm(drafts);
      expect(model.outgoing.single.id, 'original-legacy-id');
      expect(model.outgoing.single.replyToMessageId, 'parent');
      model.retrySend('original-legacy-id');
      await pumpEventQueue();
      expect(model.outgoing.single.id, 'original-legacy-id');
      expect(model.outgoing.single.state, DirectOutgoingState.confirmed);
      model.dispose();
      await drafts.flush();
    },
  );

  for (final refresh in [false, true]) {
    testWidgets('trade pending reload blocks Enter, refresh=$refresh', (
      t,
    ) async {
      size(t, const Size(1000, 800));
      final authority = WindowDraftAuthority(store: WindowDraftStore(null));
      final owner = account('A');
      Completer<void>? gate;
      final drafts = WindowDrafts((op, args) async {
        if (op == 'draftRead' && args['key'] == 'pending:trade:p1') {
          await gate?.future;
        }
        return authority.handle(op, args, owner);
      }, WindowGeneration());
      final port = SlowTrade();
      final model = MarketplaceChatController(port);
      await model.open('p1');
      Widget composer() => app(drafts, TradeChatComposer(model, enabled: true));
      await t.pumpWidget(composer());
      await t.pumpAndSettle();
      model.attachment = const MarketChatAttachment('order-original', 'Order');
      await t.enterText(find.byKey(const Key('trade-chat-input')), 'same');
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pump();
      final id = port.ids.single;
      if (!refresh) {
        await model.open('p2');
        await t.pumpWidget(composer());
        await t.pumpAndSettle();
      }
      gate = Completer<void>();
      await model.open('p1'); // Same operation used by 刷新看看.
      await t.pumpWidget(composer());
      await t.pump();
      await t.pump();
      final button = t.widget<StarBridgeActionButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is StarBridgeActionButton &&
              widget.controlKey == const Key('trade-chat-send'),
        ),
      );
      expect(button.onActivate, isNull);
      await t.tap(find.byKey(const Key('trade-chat-input')));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(port.ids, [id]);
      gate.complete();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(port.ids, [id]);
      expect(model.outgoing.single.clientMessageId, id);
      expect(model.outgoing.single.orderNumber, 'order-original');
      port.reply.complete({'status': 'rejected'});
      await t.pumpAndSettle();
      port.reply = Completer();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(port.ids, [id, id]);
      port.reply.complete({'status': 'sent'});
      await t.pumpAndSettle();
      await drafts.flush();
      await t.pumpWidget(const SizedBox());
      model.dispose();
      await port.pushes.close();
    });
  }

  testWidgets('main room timeout and resend reuse controller original id', (
    t,
  ) async {
    final fixture = room.SpaceFixture()..holdSends = true;
    addTearDown(fixture.close);
    await room.openPage(t, fixture);
    await t.tap(find.text('训练组队'));
    await t.pumpAndSettle();
    await t.enterText(room.action('draft'), 'same room text');
    await t.pump();
    await t.tap(room.action('send'));
    await t.pump();
    final original = fixture.operations('send').single.payload;
    expect(original['clientMessageId'], isNotEmpty);
    // The bridge times out after 15s per attempt. With 1s and 2s backoff,
    // the first two automatic resends start at 16s and 33s.
    await t.pump(const Duration(seconds: 16));
    expect(fixture.operations('send'), hasLength(2));
    await t.pump(const Duration(seconds: 24));
    await t.pump();
    final sends = fixture.operations('send');
    expect(sends, hasLength(3));
    expect(sends.map((request) => request.payload), everyElement(original));
    // The composer was cleared on acceptance. An empty send adds no request.
    await t.tap(room.action('send'));
    await t.pump();
    expect(fixture.operations('send'), hasLength(3));
    fixture.finishSend();
    await t.pumpAndSettle();
    expect(find.text('same room text'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_flutter/shared/conversation_drafts.dart';
import 'package:starbridge_flutter/shared/draft_submission.dart';

import '../../app/social_windows/window_composer_drafts_test.dart' show app;
import '../friends/social_layout_test.dart' show loadFonts, size;
import 'marketplace_trade_chat_view_test.dart' show ChatPort;

class PendingDrafts implements ConversationDrafts {
  final values = <String, ConversationDraft>{};
  final failed = <String>{};
  final reads = <String, int>{};
  Completer<void>? gate;
  String? heldKey;

  @override
  Future<ConversationDraft> read(String key) async {
    reads.update(key, (n) => n + 1, ifAbsent: () => 1);
    if (key == heldKey) await gate?.future;
    if (failed.contains(key)) throw StateError('fixture read failure');
    return Map<String, Object?>.from(
      jsonDecode(jsonEncode(values[key] ?? {})) as Map,
    );
  }

  @override
  void write(String key, ConversationDraft value) => values[key] = value;
  @override
  Future<void> flush() async {}
}

DraftSubmission original() => DraftSubmission('original-id', 'trade:p1', {
  'text': 'only A pending',
  'revision': 'revision-A',
  'order': {'number': 'order-A', 'label': 'Order A'},
});

Finder action(String name) => find.byWidgetPredicate(
  (w) => w is StarBridgeActionButton && w.controlKey == Key(name),
);

void main() {
  setUpAll(loadFonts);

  for (final failB in [false, true]) {
    testWidgets('A pending stays owned by A while B loads/fails=$failB', (
      t,
    ) async {
      size(t, const Size(1000, 800));
      final drafts = PendingDrafts();
      final port = ChatPort()..sendStatus = 'rejected';
      final model = MarketplaceChatController(port);
      addTearDown(() async {
        model.dispose();
        await port.pushes.close();
      });
      await model.open('p1');
      await t.pumpWidget(
        app(drafts, MarketplaceTradeChatView(model, header: const SizedBox())),
      );
      await t.pumpAndSettle();
      final token = original();
      await model.send(
        'only A pending',
        orderNumber: 'order-A',
        submission: token,
      );
      await t.pumpAndSettle();
      final pendingA = model.outgoing.single;
      expect(find.text('only A pending'), findsOneWidget);
      // Retain the old widget callbacks: a late click must re-check ownership.
      final bubble = t.widget<TradeChatOutgoingBubble>(
        find.byType(TradeChatOutgoingBubble),
      );
      drafts.heldKey = 'pending:trade:p2';
      drafts.gate = Completer<void>();
      if (failB) drafts.failed.add(drafts.heldKey!);
      await model.open('p2');
      await t.pump();
      expect(find.text('only A pending'), findsNothing);
      expect(model.outgoing, isEmpty);
      bubble.remove();
      await t.pump();
      await model.resend(pendingA);
      expect((await drafts.pendingSubmissions('trade:p1')).single.id, token.id);
      expect(port.calls.where((c) => c.$1 == 'send').length, 1);
      drafts.gate!.complete();
      await t.pumpAndSettle();
      expect(find.text('only A pending'), findsNothing);
      await model.dismiss(pendingA);
      expect((await drafts.pendingSubmissions('trade:p1')).single.id, token.id);
      await model.open('p1');
      await t.pumpAndSettle();
      expect(find.text('only A pending'), findsOneWidget);
      expect(model.outgoing.single, same(pendingA));
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'pending failure blocks button and Enter; retry reuses revision/order id',
    (t) async {
      size(t, const Size(1000, 800));
      final token = original();
      final drafts = PendingDrafts()
        ..values['trade:p1'] = token.value
        ..values['pending:trade:p1'] = {token.id: token.json}
        ..failed.add('pending:trade:p1');
      final port = ChatPort();
      final model = MarketplaceChatController(port);
      addTearDown(() async {
        model.dispose();
        await port.pushes.close();
      });
      await model.open('p1');
      await model.loadConversations();
      await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
      await t.pumpAndSettle();
      expect(model.pendingDraftsLoaded, isFalse);
      expect(
        t.widget<StarBridgeActionButton>(action('trade-chat-send')).onActivate,
        isNull,
      );
      await t.tap(find.byKey(const Key('trade-chat-input')));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(port.calls.where((c) => c.$1 == 'send'), isEmpty);
      expect(find.text('待确认消息读取失败 ·'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      // Rebuilding is not a retry and must not spin on a broken store.
      final count = drafts.reads['pending:trade:p1'];
      await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
      await t.pumpAndSettle();
      expect(drafts.reads['pending:trade:p1'], count);
      drafts.failed.clear();
      drafts.heldKey = 'pending:trade:p1';
      drafts.gate = Completer<void>();
      await t.tap(action('trade-chat-pending-retry'));
      await t.pump();
      expect(
        t.widget<StarBridgeActionButton>(action('trade-chat-send')).onActivate,
        isNull,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(port.calls.where((c) => c.$1 == 'send'), isEmpty);
      drafts.gate!.complete();
      await t.pumpAndSettle();
      expect(model.pendingDraftsLoaded, isTrue);
      expect(find.text('待确认消息读取失败 ·'), findsNothing);
      expect(
        t.widget<StarBridgeActionButton>(action('trade-chat-send')).onActivate,
        isNotNull,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      final sent = port.calls.where((c) => c.$1 == 'send').single.$2;
      expect(sent['clientMessageId'], token.id);
      expect(sent['orderNumber'], 'order-A');
      expect(await drafts.pendingSubmissions('trade:p1'), isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('history reread retries failed pending read', (t) async {
    size(t, const Size(1000, 800));
    final drafts = PendingDrafts()..failed.add('pending:trade:p1');
    final port = ChatPort();
    final model = MarketplaceChatController(port);
    addTearDown(() async {
      model.dispose();
      await port.pushes.close();
    });
    await model.open('p1');
    await model.loadConversations();
    await t.pumpWidget(app(drafts, TradeChatComposer(model, enabled: true)));
    await t.pumpAndSettle();
    expect(model.pendingDraftsLoaded, isFalse);
    drafts.failed.clear();
    await model.retryHistory();
    await t.pumpAndSettle();
    expect(drafts.reads['pending:trade:p1'], 2);
    expect(model.pendingDraftsLoaded, isTrue);
    await t.pumpWidget(const SizedBox());
  });
}

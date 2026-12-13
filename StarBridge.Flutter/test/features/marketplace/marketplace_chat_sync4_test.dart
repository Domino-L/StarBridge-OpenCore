import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_chat_catchup_test.dart' show CatchUpPort;
import 'marketplace_chat_thread_log_test.dart' show page;

class _IntervalsPort extends CatchUpPort {
  int latest = 20;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op != 'history') return super.chat(op, input);
    calls.add((op, input));
    return {'rows': input['before'] == null ? page(latest - 19, latest) : []};
  }
}

MarketplaceChatController _controller(CatchUpPort port) {
  final chat = MarketplaceChatController(port);
  addTearDown(chat.dispose);
  addTearDown(port.pushes.close);
  return chat;
}

Widget _view(MarketplaceChatController chat) => scopedApp(
  Scaffold(
    body: MarketplaceTradeChatView(chat, header: const SizedBox.shrink()),
  ),
  InteractionSuite.scan,
);

void _push(CatchUpPort port, MarketRow message) =>
    port.pushes.add({'kind': 'message', 'ref': 'p1', 'message': message});

void main() {
  for (final live in [false, true]) {
    testWidgets(
      'unconfirmed history rereads newest through widget, live=$live',
      (tester) async {
        size(tester, const Size(1280, 900));
        final port = CatchUpPort();
        final chat = _controller(port);
        await tester.pumpWidget(_view(chat));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fixture'));
        await tester.pumpAndSettle();
        if (live) {
          _push(port, {'id': 30, 'content': 'live row'});
          chat.mergeChatSend('p1', {
            'id': 31,
            'mine': true,
            'content': 'sent row',
          });
          await tester.pumpAndSettle();
        }
        final reread = find.byKey(const Key('trade-chat-thread-reread'));
        expect(find.text('还没有读到历史消息。'), findsOneWidget);
        expect(reread, findsOneWidget);
        final gate = port.historyGate = Completer<MarketRow>();
        final started = port.count('history');
        await tester.tap(reread);
        // Activate twice before a rebuild can disable the button.
        await tester.tap(reread);
        await tester.pump();
        expect(chat.threadLoading, isTrue);
        expect(reread, findsOneWidget);
        expect(find.text('还没有读到历史消息。'), findsOneWidget);
        // A second tap while the request is pending must not queue another read.
        await tester.tap(reread);
        await tester.pump();
        expect(port.count('history'), started + 1);
        expect(
          port.calls.where((c) => c.$1 == 'history').last.$2['before'],
          isNull,
        );
        port.addThrough(25);
        port.historyGate = null;
        gate.complete(port.page());
        await tester.pumpAndSettle();
        expect(chat.thread.map((m) => m['id']), contains(25));
        expect(reread, findsNothing);
        expect(find.text('还没有读到历史消息。'), findsNothing);
        expect(port.count('history'), started + 1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('three covered intervals expose only the actionable gap button', (
    tester,
  ) async {
    size(tester, const Size(1280, 12000));
    final port = _IntervalsPort();
    final chat = _controller(port);
    await chat.loadConversations();
    await chat.open('p1');
    port.latest = 70;
    await chat.open('p1');
    port.latest = 120;
    await chat.open('p1');
    expect(chat.gapStartIds, {51, 101});
    await tester.pumpWidget(_view(chat));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('trade-chat-history-gap')), findsNWidgets(2));
    expect(find.text('这里还有消息尚未同步。'), findsOneWidget);
    expect(find.text('更早的消息尚未同步，请向上滚动加载。'), findsOneWidget);
    final button = find.byKey(const Key('trade-chat-gap-load'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(port.calls.where((c) => c.$1 == 'history').last.$2['before'], 101);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('cached local attachment state survives becoming hidden and paging', () {
    final log = TradeChatThreadLog()
      ..merge({'id': 40, 'attachmentMissing': true})
      ..apply(page(51, 70));
    expect(log.messages.any((m) => m['id'] == 40), isFalse);
    log.apply(page(31, 50), before: 51);
    expect(
      log.messages.singleWhere((m) => m['id'] == 40)['attachmentMissing'],
      true,
    );
  });

  testWidgets('late uncovered push stays cached and hidden until paged', (
    tester,
  ) async {
    final port = CatchUpPort()..addThrough(70);
    final chat = _controller(port);
    await chat.loadConversations();
    await chat.open('p1');
    _push(port, {'id': 40, 'attachmentMissing': true, 'content': 'late'});
    expect(chat.thread.any((m) => m['id'] == 40), isFalse);
    chat.mergeChatSend('p1', {'id': 41, 'mine': true, 'content': 'late reply'});
    expect(chat.thread.any((m) => m['id'] == 41), isFalse);
    await chat.loadOlder();
    expect(
      chat.thread.singleWhere((m) => m['id'] == 40)['attachmentMissing'],
      true,
    );
    expect(chat.thread.where((m) => m['id'] == 40), hasLength(1));
    expect(chat.thread.any((m) => m['id'] == 41), isTrue);
  });

  test(
    'hidden cached duplicate does not count after seen IDs expire',
    () async {
      final port = CatchUpPort()..addThrough(70);
      final chat = _controller(port);
      await chat.loadConversations();
      await chat.open('p1');
      _push(port, {'id': 40, 'attachmentMissing': true, 'content': 'late'});
      await chat.close();
      // The bounded seen-ID set cannot substitute for a cache lookup.
      for (var id = 1000; id <= 2000; id++) {
        chat.mergeChatSend('other', {'id': id, 'mine': true});
      }
      final unread = chat.conversations.singleWhere(
        (r) => r['ref'] == 'p1',
      )['unread'];
      _push(port, {'id': 40, 'content': 'duplicate'});
      expect(
        chat.conversations.singleWhere((r) => r['ref'] == 'p1')['unread'],
        unread,
      );
      await chat.open('p1');
      await chat.loadOlder();
      final rows = chat.thread.where((m) => m['id'] == 40);
      expect(rows, hasLength(1));
      expect(rows.single['attachmentMissing'], true);
    },
  );
}

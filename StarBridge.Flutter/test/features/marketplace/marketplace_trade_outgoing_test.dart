import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/standard_icon.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_outgoing_bubble.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_trade_chat_view_test.dart' show ChatPort;

class _HeldTrade extends ChatPort {
  final writes = <MarketRow>[];
  final first = Completer<MarketRow>();

  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) {
    if (operation != 'send') return super.chat(operation, input);
    writes.add(input);
    return writes.length == 1
        ? first.future
        : Future.value({'status': 'rejected', 'reason': 'fixture refusal'});
  }
}

void main() {
  testWidgets(
    'uncertain trade checks without sending and manual resend keeps the id',
    (t) async {
      size(t, const Size(1100, 850));
      final port = _HeldTrade();
      final model = MarketplaceChatController(port);
      addTearDown(() async {
        model.dispose();
        await port.pushes.close();
      });
      await model.open('p1');
      await t.pumpWidget(
        scopedApp(
          Scaffold(
            body: MarketplaceTradeChatView(model, header: const SizedBox()),
          ),
          InteractionSuite.scan,
        ),
      );
      await t.pumpAndSettle();
      final pending = model.send('Meet at Area18');
      await t.pump();
      final id = port.writes.single['clientMessageId'];
      expect(find.byKey(ValueKey('chat-send-pending-$id')), findsOneWidget);
      final bubble = find.byType(OutgoingMessageBubble);
      expect(
        find.descendant(
          of: bubble,
          matching: find.byWidgetPredicate(
            (w) =>
                w is StandardIcon &&
                w.semantic == StandardIconSemantic.schedule,
          ),
        ),
        findsOneWidget,
      );

      port.first.complete({'status': 'uncertain'});
      await pending;
      await t.pumpAndSettle();
      expect(find.byKey(ValueKey('chat-send-alert-$id')), findsOneWidget);
      expect(find.text('没收到回执，不会自动重发'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      void expectInline(String message, List<String> actions) {
        final status = t.getRect(find.text(message));
        final content = t.getRect(
          find.descendant(of: bubble, matching: find.text('Meet at Area18')),
        );
        expect(status.top - content.bottom, closeTo(2, .5));
        expect(
          find.descendant(of: bubble, matching: find.text(' · ')),
          findsNWidgets(actions.length),
        );
        for (final action in actions) {
          final label = t.getRect(find.text(action));
          expect(label.center.dy, closeTo(status.center.dy, .5));
          expect(label.height, closeTo(status.height, .5));
        }
      }

      expectInline('没收到回执，不会自动重发', ['刷新查看', '再发一次']);
      await t.ensureVisible(find.text('刷新查看'));
      await t.tap(find.text('刷新查看'));
      await t.pumpAndSettle();
      expect(port.writes, hasLength(1));
      await t.ensureVisible(find.text('再发一次'));
      await t.tap(find.text('再发一次'));
      await t.pumpAndSettle();
      expect(port.writes, hasLength(2));
      expect(port.writes.last['clientMessageId'], id);
      expect(find.text('未发出：fixture refusal'), findsOneWidget);
      expectInline('未发出：fixture refusal', ['移除']);
      expect(find.text('再发一次'), findsNothing);
      await t.tap(find.text('移除'));
      await t.pumpAndSettle();
      expect(bubble, findsNothing);
      expect(port.writes, hasLength(2));
      await t.pumpWidget(const SizedBox());
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'marketplace_trade_chat_view_test.dart' show ChatPort;

void main() {
  for (final item in ['bubble.verdict', 'bubble.unknown', null]) {
    testWidgets('trade peer appearance $item leaves sent messages alone', (
      tester,
    ) async {
      size(tester, const Size(1280, 720));
      final port = ChatPort();
      final chat = MarketplaceChatController(port);
      final reads = <String>[];
      final source = ChatBubbleSkinSource(
        resolve: ChatBubbleSkins.lookup,
        lookup: (refs) async {
          reads.addAll(refs);
          return {for (final ref in refs) ref: (itemId: item, version: 1)};
        },
      );
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      addTearDown(source.dispose);
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(1280, 720),
                disableAnimations: true,
              ),
              child: ChatBubbleSkinSourceScope(
                source: source,
                selfRef: 'self',
                child: MarketplaceTradeChatView(
                  chat,
                  header: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          InteractionSuite.scan,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trader_Long_Handle_9000'));
      await tester.pumpAndSettle();

      Finder row(int id) => find.byWidgetPredicate(
        (widget) => widget is TradeChatBubble && widget.message['id'] == id,
      );
      Finder motion(int id) =>
          find.descendant(of: row(id), matching: find.byType(ChatBubbleMotion));
      void checkStandard(int id, bool mine) {
        expect(motion(id), findsNothing);
        final tokens = tester.element(row(id)).tokens;
        final box = tester
            .widgetList<Container>(
              find.descendant(of: row(id), matching: find.byType(Container)),
            )
            .firstWhere((c) => c.decoration is BoxDecoration);
        final decoration = box.decoration! as BoxDecoration;
        expect(
          decoration.color,
          mine
              ? tokens.colors.accent.withValues(alpha: .16)
              : tokens.surfaces.panel.fill,
        );
        expect(
          decoration.borderRadius,
          BorderRadius.only(
            topLeft: const Radius.circular(8),
            topRight: const Radius.circular(8),
            bottomLeft: Radius.circular(mine ? 8 : 2),
            bottomRight: Radius.circular(mine ? 2 : 8),
          ),
        );
      }

      checkStandard(2, true);
      if (item == 'bubble.verdict') {
        expect(reads, ['p1']);
        expect(motion(3), findsOneWidget);
        expect(tester.hasRunningAnimations, isFalse);
      } else {
        checkStandard(3, false);
      }
    });
  }
}

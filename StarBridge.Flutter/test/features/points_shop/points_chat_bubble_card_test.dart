import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_chat_bubbles.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_buy.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const _item = PointsCatalogItem(
  id: 'bubble.verdict',
  kind: PointsItemKind.chatBubble,
  price: 5000,
);

void main() {
  testWidgets('D388 bubble card: chat-window ground, bold name, price right', (
    tester,
  ) async {
    size(tester, const Size(600, 500));
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: Center(
            child: PointsChatBubbleCard(
              item: _item,
              state: const PointsCardState(
                PointsCardStatus.redeemable,
                price: 5000,
              ),
              width: 300,
              catalog: PointsCatalog(
                quality: const {},
                milestones: const {},
                items: const [_item],
              ),
              onRedeem: (_) {},
              onEquip: () {},
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();

    final window = find.byKey(
      const ValueKey('points-bubble-window-bubble.verdict'),
    );
    expect(window, findsOneWidget);
    expect(
      find.descendant(
        of: window,
        matching: find.byType(PointsChatBubblePreview),
      ),
      findsOneWidget,
    );
    final name = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('points-card-bubble.verdict')),
        matching: find.text('裁决'),
      ),
    );
    expect(name.style?.fontWeight, FontWeight.w700);
    // The buy button ends at the card's right padding.
    final card = tester.getRect(
      find.byKey(const ValueKey('points-card-bubble.verdict')),
    );
    final buy = tester.getRect(find.byType(PointsBuyButton));
    expect(card.right - buy.right, lessThan(40));
    expect(tester.takeException(), isNull);
  });
}

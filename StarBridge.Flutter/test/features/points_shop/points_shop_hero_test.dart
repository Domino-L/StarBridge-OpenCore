import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_hero.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';

import '../../support/text_fit_assertions.dart';
import 'points_private_media_bundle.dart';

import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_truncated_text.dart';

/// The suite hint carrying [message] (StarBridgeTooltip, not Material's).
Finder _hint(String message) => find.byWidgetPredicate(
  (widget) => widget is StarBridgeTooltip && widget.message == message,
);

void main() {
  for (final long in [true, false]) {
    testWidgets(long ? '横幅长正文截断时提示内容为全文' : '横幅短正文没有全文提示', (tester) async {
      // Use real zh_CN catalog copy: the long visor blurb needs more than two
      // lines in a narrow hero; the short bubble blurb fits the same width.
      final item = PointsCatalogItem(
        id: long ? 'visor.nightfall-signal' : 'bubble.nightshade',
        kind: long ? PointsItemKind.visor : PointsItemKind.chatBubble,
        price: 3500,
      );
      final body = pointsItemPresentations[item.id]!
          .localize(AppStrings.resolve(const Locale('zh', 'CN')))
          .blurb;
      await tester.pumpWidget(
        textFitApp(
          DefaultAssetBundle(
            bundle: PrivateMediaBundle(present: false),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 380,
                child: PointsShopHero(
                  item: item,
                  state: const PointsCardState(
                    PointsCardStatus.redeemable,
                    price: 3500,
                  ),
                  height: 420,
                  onRedeem: (_) => fail('查看正文不应兑换物品'),
                  onUse: (_) => fail('查看正文不应使用物品'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The body, not a title that may carry the same words.
      final text = find.descendant(
        of: find.byType(StarBridgeTruncatedText),
        matching: find.text(body),
      );
      expect(text, findsOneWidget);
      expect(tester.widget<Text>(text).maxLines, 2);
      expect(tester.widget<Text>(text).overflow, TextOverflow.ellipsis);
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        long,
      );
      final tooltip = find.descendant(
        of: find.byType(PointsShopHero),
        matching: _hint(body),
      );
      expect(tooltip, long ? findsOneWidget : findsNothing);
      if (long) {
        expect(tester.widget<StarBridgeTooltip>(tooltip).message, body);
      }
      expect(tester.takeException(), isNull);
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_chat_bubbles.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_grid.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_deep_space.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

Future<void> _mount(
  WidgetTester tester,
  Size window, {
  bool media = false,
}) async {
  size(tester, window);
  final port = FakePointsShopPort()
    ..catalogRead = PointsReadOk(
      PointsCatalog(
        quality: const {'steel': 250},
        milestones: const {},
        items: const [
          g1,
          verdict,
          nightshade,
          showcase,
          PointsCatalogItem(
            id: 'bubble.nightfall-signal',
            kind: PointsItemKind.chatBubble,
            price: 800,
          ),
        ],
      ),
    );
  final controller = PointsShopController(port);
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    controller.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: media),
      child: scopedApp(
        Scaffold(
          body: PointsScope(
            balance: balance,
            focus: focus,
            child: PointsShopPage(controller: controller, onUse: (_, _, _) {}),
          ),
        ),
        InteractionSuite.standard,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWithShowcaseArt('D377 deep space dresses the wide shop page', (tester) async {
    await _mount(tester, const Size(1440, 1000));

    expect(find.byKey(const ValueKey('points-deep-space')), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const Key('points-hero-visor.verdict-v2')),
        matching: find.byType(PointsDeepHeroGlow),
      ),
      findsOneWidget,
    );
    // Every item card on the shelf carries the tier edge light.
    final cards = find.byType(PointsShopCard);
    expect(cards, findsWidgets);
    expect(
      find.byType(PointsDeepCardEdge),
      findsNWidgets(tester.widgetList(cards).length),
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('points-card-slot.favorite-showcase')),
        matching: find.byType(PointsDeepCardEdge),
      ),
      findsOneWidget,
    );
    // The edge glow stays behind the card; the foreground only draws a line.
    for (final box in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(PointsDeepCardEdge),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      if (box.position == DecorationPosition.foreground &&
          box.decoration is BoxDecoration) {
        expect((box.decoration as BoxDecoration).boxShadow, isNull);
      }
    }
    // The hero glow is not cut at the shelf column's sides.
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('points-shop-shelves')),
        matching: find.byWidgetPredicate(
          (w) => w is ClipRect && w.clipper is PointsDeepSideBleed,
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(PointsDeepSectionTitle), findsOneWidget);
    // Balance, how to earn, recent records.
    expect(find.byType(PointsDeepRailPanel), findsNWidgets(3));
    expect(
      tester
          .widgetList<PointsDeepRailPanel>(find.byType(PointsDeepRailPanel))
          .map((panel) => panel.first),
      [true, false, false],
    );
    expect(tester.takeException(), isNull);
  });

  testWithShowcaseArt('deep space keeps the narrow shop free of overflow', (
    tester,
  ) async {
    await _mount(tester, const Size(760, 900));

    expect(find.byKey(const ValueKey('points-deep-space')), findsOneWidget);
    expect(find.byType(PointsDeepRailPanel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWithShowcaseArt('D388 NightShadow card shows its key visual, centred', (
    tester,
  ) async {
    await _mount(tester, const Size(1440, 1000), media: true);

    final image = tester.widget<Image>(
      find
          .descendant(
            of: find.byKey(const ValueKey('points-card-visor.nightshade-v2')),
            matching: find.byType(Image),
          )
          .first,
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/overlay-appearances/NightShadow-key-visual.png',
    );
    expect(image.alignment, Alignment.center);
  });

  testWithShowcaseArt('D388 NightShadow card falls back to the public render', (
    tester,
  ) async {
    await _mount(tester, const Size(1440, 1000));

    final names = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byKey(const ValueKey('points-card-visor.nightshade-v2')),
            matching: find.byType(Image),
          ),
        )
        .map((image) => (image.image as AssetImage).assetName);
    expect(names, contains('assets/overlay-appearances/Visor.png'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('D388 card type label takes the tier colour', (tester) async {
    size(tester, const Size(600, 400));
    // Verdict is the one tiered visor; on the page it stands as the hero.
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: PrivateMediaBundle(present: false),
        child: scopedApp(
          Scaffold(
            body: Center(
              child: PointsShopCard(
                item: verdict,
                state: const PointsCardState(PointsCardStatus.redeemable),
                width: 320,
                onRedeem: (_) {},
                onUse: (_) {},
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(PointsShopCard));
    final card = find.byType(PointsShopCard);
    final label = tester.widget<Text>(
      find
          .descendant(
            of: card,
            matching: find.text(
              pointsShelfTitle(context, PointsItemKind.visor),
            ),
          )
          .first,
    );
    expect(label.style?.fontWeight, FontWeight.w600);
    expect(label.style?.color, context.tokens.colors.accent);
  });

  testWithShowcaseArt('D388 wide shelf still fits four bubbles a row (D489 grid)', (
    tester,
  ) async {
    await _mount(tester, const Size(1600, 1000));
    final shelf = tester.getSize(
      find.byKey(const ValueKey('points-shop-shelves')),
    );
    // D489: the column count follows the item count; eight bubbles on this
    // shelf sit four a row, and a lone bubble fills its row instead of
    // leaving three empty cells.
    expect(
      PointsShopGrid.columnsFor(
        count: 8,
        width: shelf.width,
        minWidth: 250,
        maxColumns: 4,
        gap: 24,
      ),
      4,
    );
    final bubble = tester.widget<PointsChatBubbleCard>(
      find.byType(PointsChatBubbleCard),
    );
    expect(bubble.width, moreOrLessEquals(shelf.width, epsilon: 1));
  });

  test('the sky repaints only when a colour changes', () {
    PointsDeepSpacePainter paint(Color accent) => PointsDeepSpacePainter(
      ground: Colors.black,
      accent: accent,
      info: Colors.blue,
      star: Colors.white,
    );
    expect(paint(Colors.cyan).shouldRepaint(paint(Colors.cyan)), isFalse);
    expect(paint(Colors.cyan).shouldRepaint(paint(Colors.red)), isTrue);
  });
}

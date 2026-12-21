import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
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
  for (final width in [1280.0, 1100.0, 900.0, 720.0, 719.0, 520.0]) {
    testWithShowcaseArt('rail or strip at $width', (tester) async {
      await _mount(tester, Size(width, 900));
      final rail = find.byKey(const Key('points-shop-rail'));
      if (width >= 720) {
        expect(tester.getSize(rail).width, width >= 1100 ? 220 : 176);
        expect(tester.getTopLeft(rail).dx, 0);
      } else {
        expect(rail, findsNothing);
        expect(find.byKey(const Key('points-shop-strip')), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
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
}

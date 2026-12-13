import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'points_private_media_bundle.dart';

const _nightfall = PointsCatalogItem(
  id: 'visor.nightfall-signal',
  kind: PointsItemKind.visor,
  price: 11000,
);

Future<void> _pump(WidgetTester tester, {required bool present}) =>
    tester.pumpWidget(
      DefaultAssetBundle(
        bundle: PrivateMediaBundle(present: present),
        child: scopedApp(
          const Scaffold(
            body: SizedBox(
              width: 260,
              height: 160,
              child: PointsItemArt(item: _nightfall),
            ),
          ),
          InteractionSuite.standard,
        ),
      ),
    );

Finder _image(String asset) => find.byWidgetPredicate(
  (widget) => widget is Image && widget.image == AssetImage(asset),
);

/// 夜幕之声 promo art: private media wired like NightShadow.
void main() {
  testWidgets('the small card shows the key visual', (tester) async {
    await _pump(tester, present: true);
    await tester.pumpAndSettle();
    expect(
      _image('assets/overlay-appearances/NightfallSignal-key-visual.png'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWithVisorArt('without private media it falls back to Visor', (tester) async {
    await _pump(tester, present: false);
    await tester.pumpAndSettle();
    final fallback = _image('assets/overlay-appearances/Visor.png');
    expect(fallback, findsOneWidget);
    await tester.runAsync(() async {
      await precacheImage(
        tester.widget<Image>(fallback).image,
        tester.element(fallback),
      );
    });
    await tester.pump();
    expect(
      tester
          .widget<RawImage>(
            find.descendant(of: fallback, matching: find.byType(RawImage)),
          )
          .image,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('裁决 small card shows its opening frame, not the modules', (
    tester,
  ) async {
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: PrivateMediaBundle(present: true),
        child: scopedApp(
          const Scaffold(
            body: SizedBox(
              width: 260,
              height: 160,
              child: PointsItemArt(
                item: PointsCatalogItem(
                  id: 'visor.verdict-v2',
                  kind: PointsItemKind.visor,
                  price: 7000,
                ),
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      _image('assets/overlay-appearances/Verdict-hero-opening.png'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('card and hero point at the private names', () {
    expect(
      (PointsShopArt.resolve('visor.nightfall-signal')! as AssetImage)
          .assetName,
      'assets/overlay-appearances/NightfallSignal-card.png',
    );
    expect(
      (PointsShopArt.resolve('visor.nightfall-signal.hero')! as AssetImage)
          .assetName,
      'assets/overlay-appearances/NightfallSignal-key-visual.png',
    );
  });
}

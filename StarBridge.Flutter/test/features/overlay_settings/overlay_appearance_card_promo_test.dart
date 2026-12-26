// User 11-27: "这里的外观也放兑换商店的图". Appearance cards show the points
// shop's hero art (面罩投影: its own opening hero, D368). 夜影's private key
// visual falls back to its own still look (never blank, never the visor's
// picture). Private media never comes from disk here: each test says whether
// it is installed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/overlay_appearance_preview.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance_center.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/points_shop/points_appearance_still.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';

import '../friends/social_layout_test.dart' show app, size;
import '../points_shop/points_private_media_bundle.dart';
import 'overlay_appearance_preview_page_test.dart' show Workspace, appearance;

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceHidden(),
  );
}

Finder _card(String id) => find.byKey(Key('overlay-appearance-specimen-$id'));

Finder _in(String id, Finder finder) =>
    find.descendant(of: _card(id), matching: finder);

Finder _asset(String path) => find.byWidgetPredicate(
  (w) =>
      w is Image &&
      w.image is AssetImage &&
      (w.image as AssetImage).assetName == path,
);

Future<void> _mount(
  WidgetTester tester, {
  required bool installed,
  bool load = true,
}) async {
  size(tester, const Size(1500, 1000));
  final balance = _Balance();
  final focus = PointsShopFocus();
  final module = OverlayWorkspaceModule(
    Workspace(
      appearances: [
        appearance('Visor'),
        appearance('NightShadow'),
        appearance('Verdict'),
      ],
    ),
  );
  await module.initialize();
  addTearDown(() {
    module.dispose();
    focus.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: installed),
      child: app(
        PointsScope(
          balance: balance,
          focus: focus,
          child: OverlayWorkspaceAppearanceCenter(
            projection: module.projection.value,
            module: module,
            onBack: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  if (!load) return;
  await _load(tester);
}

Future<void> _load(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

void main() {
  for (final installed in [false, true]) {
    // PrivateMediaBundle draws a generated image when "installed", so both
    // states run everywhere, the open-source export included.
    const register = testWidgets;
    register('cards use the shop art, private media installed=$installed', (
      tester,
    ) async {
      await _mount(tester, installed: installed);

      // 裁决: the shop's private hero uses the normal preview fallback.
      expect(
        _in(
          'Verdict',
          _asset('assets/overlay-appearances/Verdict-hero-opening.png'),
        ),
        findsOneWidget,
      );

      expect(
        _in('Verdict', find.byType(OverlayAppearancePreview)),
        installed ? findsNothing : findsOneWidget,
      );

      // 夜影: the shop's private key visual, or its own still look.
      expect(
        _in(
          'NightShadow',
          _asset('assets/overlay-appearances/NightShadow-key-visual.png'),
        ),
        findsOneWidget,
      );
      expect(
        _in('NightShadow', find.byType(PointsNightshadeStill)),
        installed ? findsNothing : findsOneWidget,
      );
      expect(
        _in('NightShadow', _asset('assets/overlay-appearances/Visor.png')),
        findsNothing,
        reason: 'the visor picture misleads on a 夜影 card',
      );
      if (!installed) {
        expect(
          _in('NightShadow', find.text('NightShadow')),
          findsOneWidget,
          reason: 'the still names the appearance',
        );
      }

      // 面罩投影: its public opening hero (D368), in every build.
      expect(
        _in('Visor', _asset('assets/points-shop/visor-hero-opening.png')),
        findsOneWidget,
      );
      expect(
        _in('Visor', find.byKey(const ValueKey('overlay-appearance-promo'))),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('夜影 keeps its still look until the key visual decodes', (
    tester,
  ) async {
    await _mount(tester, installed: true, load: false);
    expect(
      _in('NightShadow', find.byType(PointsNightshadeStill)),
      findsOneWidget,
      reason: 'never an empty ground before the first frame',
    );
    await _load(tester);
    expect(
      _in('NightShadow', find.byType(PointsNightshadeStill)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

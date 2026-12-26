import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_backdrop_text.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/design_system/styles/menu_bridge_palette.dart';
import 'package:starbridge_flutter/design_system/styles/menu_bridge_theme.dart';

/// D1056 甲: one menu theme. Without an extension the menu is D1052 通透;
/// an installed extension reaches the menu colours and the window backing.
void main() {
  test('the default theme is D1052 通透', () {
    const clear = MenuBridgeTheme.clear;
    expect(clear.surface, BridgeInk.surface);
    expect(clear.dockFill, BridgeInk.dockFill);
    expect(clear.titleFill.a, 0);
    expect(clear.selectedFill, BridgeInk.selectedFill);
    expect(clear.radiusWindow, BridgeRadius.window);
    expect(clear.backdropOpacity, closeTo(.985, 1e-9));
    expect(clear.kindMineral, BridgeInk.amber);
    expect(clear.kindMission, BridgeInk.green);
    expect(clear.kindPlace, BridgeInk.blue);
  });

  test('copyWith and lerp keep the other values', () {
    const clear = MenuBridgeTheme.clear;
    final other = clear.copyWith(backdropOpacity: .9, radiusWindow: 4);
    expect(other.surface, clear.surface);
    final half = clear.lerp(other, .5);
    expect(half.backdropOpacity, closeTo(.9425, 1e-9));
    expect(half.radiusWindow, 6);
    expect(clear.lerp(null, .5), same(clear));
  });

  test('the window patch plus the window fill reach the backing opacity', () {
    for (final theme in [
      MenuBridgeTheme.clear,
      MenuBridgeTheme.clear.copyWith(backdropOpacity: .95),
    ]) {
      final fill = theme.surface.a;
      final patch = RenderMenuBackdropGuard.patchFor(theme).a;
      expect(1 - (1 - patch) * (1 - fill), closeTo(theme.backdropOpacity, .01));
    }
  });

  testWidgets('menu colours come from the installed theme', (tester) async {
    late MenuBridgeColors seen;
    const tint = Color(0x80203040);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: [MenuBridgeTheme.clear.copyWith(surface: tint)],
        ),
        home: Builder(
          builder: (context) {
            seen = MenuBridgeColors.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen.theme.surface, tint);
    expect(seen.surface, tint);
  });

  // 工具线 12-14: MenuPresentation builds its own ThemeData; the menu theme
  // installed above it must still reach the menu below.
  testWidgets('the menu theme passes through MenuPresentation', (tester) async {
    late MenuBridgeColors seen;
    const tint = Color(0x80203040);
    Widget app(List<ThemeExtension<dynamic>> extensions) => MaterialApp(
      theme: ThemeData(extensions: extensions),
      themeAnimationDuration: Duration.zero,
      home: MenuPresentation(
        safeMode: false,
        child: Builder(
          builder: (context) {
            seen = MenuBridgeColors.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(
      app([MenuBridgeTheme.clear.copyWith(surface: tint)]),
    );
    expect(seen.inMenu, isTrue);
    expect(seen.surface, tint);
    await tester.pumpWidget(app(const []));
    expect(seen.inMenu, isFalse);
  });

  // 合并线 12-14: see-through must not cost readability. Worst case is a
  // white game frame behind the window, before any backing patch. Body text
  // keeps AA (4.5); secondary text and accents keep at least 3:1.
  test('menu text stays readable on a see-through window over white', () {
    const theme = MenuBridgeTheme.clear;
    final ground = Color.alphaBlend(theme.surface, const Color(0xffffffff));
    double ratio(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }

    expect(ratio(theme.text, ground), greaterThanOrEqualTo(4.5));
    expect(ratio(theme.muted, ground), greaterThanOrEqualTo(3));
    expect(ratio(theme.blue, ground), greaterThanOrEqualTo(3));
  });
}

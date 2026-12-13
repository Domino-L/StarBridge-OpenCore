import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/storage_result_presentation.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar_content_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar_readout.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_timed_snack_bar.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import 'snack_bar_test_support.dart';

const _locale = Locale('en');
final _dark = FutureRestraintStyle.resolve(AppearanceMode.dark);
final _light = FutureRestraintStyle.resolve(AppearanceMode.light);

Future<BuildContext> _mount(
  WidgetTester tester, {
  Widget? body,
  bool withSidebar = false,
}) async {
  late BuildContext context;
  final scaffold = Scaffold(
    body: Builder(
      builder: (current) {
        context = current;
        return body ?? const SizedBox.expand();
      },
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildStarBridgeTheme(_dark, _locale),
      home: withSidebar
          ? LayoutBuilder(
              builder: (context, constraints) => StarBridgeSnackBarContentRegion(
                leftInset: ShellLayoutResolver.resolve(
                  constraints.maxWidth,
                ).navigationWidth(_dark.density),
                child: scaffold,
              ),
            )
          : scaffold,
    ),
  );
  return context;
}

void main() {
  testWidgets('readout width follows text and leaves both sides clickable', (
    tester,
  ) async {
    var left = 0;
    var right = 0;
    final context = await _mount(
      tester,
      body: Stack(
        children: [
          Positioned(
            left: 30,
            bottom: 34,
            child: TextButton(onPressed: () => left++, child: const Text('L')),
          ),
          Positioned(
            right: 30,
            bottom: 34,
            child: TextButton(onPressed: () => right++, child: const Text('R')),
          ),
        ],
      ),
    );
    final messenger = ScaffoldMessenger.of(context);
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(content: const Text('Copied')),
    );
    await tester.pumpAndSettle();
    final compact = tester.getRect(snackBarSurface);
    final window = tester.getRect(find.byType(Scaffold));
    expect(compact.center.dx, closeTo(window.center.dx, 1));
    expect(window.bottom - compact.bottom, closeTo(32, 1));
    expect(compact.width, inInclusiveRange(240, 520));
    await tester.tap(find.text('L'));
    await tester.tap(find.text('R'));
    expect((left, right), (1, 1));

    messenger.removeCurrentSnackBar();
    await tester.pumpAndSettle();
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(content: Text('A longer message. ' * 15)),
    );
    await tester.pumpAndSettle();
    final long = tester.getRect(snackBarSurface);
    expect(long.width, greaterThan(compact.width));
    expect(long.width, lessThanOrEqualTo(520));
    expect(long.height, greaterThan(compact.height));
    expect(long.center.dx, closeTo(window.center.dx, 1));
  });

  testWidgets('next readout follows the sidebar after each resize', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final context = await _mount(tester, withSidebar: true);
    final messenger = ScaffoldMessenger.of(context);
    for (final (windowWidth, sidebarWidth) in [
      (1440.0, _dark.density.navigationWide),
      // D636: the compact band opens at the full 224 px too.
      (1150.0, _dark.density.navigationWide),
      (900.0, _dark.density.navigationIconOnly),
    ]) {
      await tester.binding.setSurfaceSize(Size(windowWidth, 600));
      await tester.pump();
      messenger.showSnackBar(
        starBridgeTimedSnackBar(content: const Text('Copied')),
      );
      await tester.pumpAndSettle();
      final surface = tester.getRect(snackBarSurface);
      final window = tester.getRect(find.byType(Scaffold));
      expect(
        surface.center.dx,
        closeTo((window.left + sidebarWidth + window.right) / 2, 1),
      );
      expect(window.bottom - surface.bottom, closeTo(32, 1));
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('narrow content clamps automatic and explicit readout widths', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final sidebarWidth = _dark.density.navigationIconOnly;
    await tester.binding.setSurfaceSize(Size(sidebarWidth + 180, 600));
    final context = await _mount(tester, withSidebar: true);
    final messenger = ScaffoldMessenger.of(context);
    final window = tester.getRect(find.byType(Scaffold));
    final contentLeft = window.left + sidebarWidth;
    for (final width in <double?>[null, 520]) {
      messenger.showSnackBar(
        starBridgeTimedSnackBar(content: const Text('Copied'), width: width),
      );
      await tester.pumpAndSettle();
      final surface = tester.getRect(snackBarSurface);
      expect(surface.left, greaterThanOrEqualTo(contentLeft));
      expect(surface.right, lessThanOrEqualTo(window.right));
      expect(surface.width, lessThan(240));
      expect(surface.center.dx, closeTo((contentLeft + window.right) / 2, 1));
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a nested scaffold with its own messenger centers its readout', (
    tester,
  ) async {
    final nestedMessenger = GlobalKey<ScaffoldMessengerState>();
    const nestedScaffold = Key('nested-scaffold');
    await _mount(
      tester,
      withSidebar: true,
      body: ScaffoldMessenger(
        key: nestedMessenger,
        child: const Scaffold(key: nestedScaffold),
      ),
    );
    nestedMessenger.currentState!.showSnackBar(
      starBridgeTimedSnackBar(content: const Text('Copied')),
    );
    await tester.pumpAndSettle();
    final surface = tester.getRect(snackBarSurface);
    final window = tester.getRect(find.byKey(nestedScaffold));
    expect(surface.center.dx, closeTo(window.center.dx, 1));
  });

  final tones = [
    (ActionTone.success, _dark.colors.success),
    (ActionTone.info, _dark.colors.info),
    (ActionTone.danger, _dark.colors.danger),
    (ActionTone.warning, _dark.colors.warning),
  ];
  for (final (tone, color) in tones) {
    testWidgets('public entry applies ${tone.name} to readout', (tester) async {
      final context = await _mount(tester);
      showStarBridgeSnackBar(
        context,
        starBridgeTimedSnackBar(
          content: const Text('Message'),
          action: SnackBarAction(label: 'Retry', onPressed: () {}),
        ),
        tone: tone,
      );
      await tester.pumpAndSettle();
      expect(snackBarBracketColor(tester), color);
      final glyph = find.byType(StarBridgeSnackBarStatusIcon);
      expect(tester.widget<StarBridgeSnackBarStatusIcon>(glyph).tone, tone);
      // Preview C: bare strokes, not the ringed Material icons.
      expect(
        find.descendant(of: glyph, matching: find.byType(Icon)),
        findsNothing,
      );
      final action = find.widgetWithText(TextButton, 'Retry');
      expect(
        tester.widget<TextButton>(action).style!.foregroundColor!.resolve({}),
        color,
      );
      final line = find.byKey(const Key('timed-snack-bar-remaining'));
      final fill = find.descendant(of: line, matching: find.byType(ColoredBox));
      expect(
        tester.widget<ColoredBox>(fill).color,
        color.withValues(alpha: .8),
      );
      final rect = tester.getRect(line);
      final surface = tester.getRect(snackBarSurface);
      expect(
        rect.top,
        greaterThanOrEqualTo(tester.getRect(find.text('Message')).bottom),
      );
      expect(rect.bottom, lessThan(surface.bottom));
      expect(rect.height, 1.5);
      final before = tester.getRect(fill);
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.getRect(fill).left, before.left);
      expect(tester.getRect(fill).width, lessThan(before.width));
    });
  }

  testWidgets('business result chooses success or error on the same route', (
    tester,
  ) async {
    final context = await _mount(tester);
    final messenger = ScaffoldMessenger.of(context);
    for (final (state, color) in [
      ('migrated', _dark.colors.success),
      ('failed', _dark.colors.danger),
    ]) {
      showStorageMigrationResult(context, state);
      await tester.pumpAndSettle();
      expect(snackBarBracketColor(tester), color);
      messenger.removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
    messenger.showSnackBar(
      starBridgeTimedSnackBar(content: const Text('Status omitted')),
    );
    await tester.pumpAndSettle();
    expect(snackBarBracketColor(tester), _dark.colors.info);
  });

  testWidgets(
    'timed readout keeps an explicit width and default bottom inset',
    (tester) async {
      final context = await _mount(tester);
      final messenger = ScaffoldMessenger.of(context);
      for (final width in [500.0, 520.0]) {
        showStarBridgeSnackBar(
          context,
          starBridgeTimedSnackBar(content: const Text('Message'), width: width),
        );
        await tester.pumpAndSettle();
        final surface = tester.getRect(snackBarSurface);
        final window = tester.getRect(find.byType(Scaffold));
        expect(surface.width, width);
        expect(surface.center.dx, closeTo(window.center.dx, 1));
        expect(window.bottom - surface.bottom, closeTo(32, 1));
        messenger.removeCurrentSnackBar();
        await tester.pumpAndSettle();
      }
    },
  );

  for (final tokens in [_dark, _light]) {
    testWidgets(
      'native fallback uses a square centered surface: ${tokens.appearanceMode}',
      (tester) async {
        final messenger = GlobalKey<ScaffoldMessengerState>();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildStarBridgeTheme(tokens, _locale),
            scaffoldMessengerKey: messenger,
            home: const Scaffold(),
          ),
        );
        messenger.currentState!.showSnackBar(
          const SnackBar(content: Text('Native fallback')),
        );
        await tester.pumpAndSettle();
        final window = tester.getRect(find.byType(Scaffold));
        final surface = tester.getRect(snackBarSurface);
        expect(surface.width, lessThan(window.width));
        expect(surface.center.dx, closeTo(window.center.dx, 1));
        final material = tester.widget<Material>(snackBarSurface);
        expect(
          material.color,
          tokens.surfaces.ground.fill.withValues(alpha: .9),
        );
        expect(snackBarBracketColor(tester), tokens.colors.info);
      },
    );
  }
}

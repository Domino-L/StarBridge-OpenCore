import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/dark_surface.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog_scope.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

const _inside = Key('inside'), _outside = Key('outside');

Widget _app(AppearanceMode mode, {bool reduce = false}) => MaterialApp(
  themeAnimationDuration: Duration.zero,
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(mode),
    const Locale('en'),
    interactionSuite: InteractionSuite.rail,
  ),
  builder: (context, child) => StarBridgeInteractionConfiguration(
    suite: InteractionSuite.rail,
    reduceMotion: reduce,
    child: child!,
  ),
  home: const Scaffold(
    body: Column(
      children: [
        _Opener(key: _outside),
        DarkSurface(child: _Opener(key: _inside)),
      ],
    ),
  ),
);

class _Opener extends StatefulWidget {
  const _Opener({super.key});
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  @override
  Widget build(BuildContext context) => const Text('words');
}

BuildContext _at(WidgetTester tester, Key key) =>
    tester.element(find.byKey(key));

void main() {
  testWidgets('a light user gets the dark colours only inside', (tester) async {
    await tester.pumpWidget(_app(AppearanceMode.light, reduce: true));
    final inside = _at(tester, _inside), outside = _at(tester, _outside);
    expect(outside.tokens.isDark, isFalse);
    expect(inside.tokens.isDark, isTrue);
    final dark = FutureRestraintStyle.resolve(AppearanceMode.dark);
    expect(inside.tokens.colors.textPrimary, dark.colors.textPrimary);
    expect(
      DefaultTextStyle.of(inside).style.color,
      dark.colors.textPrimary,
      reason: 'words without a colour of their own',
    );
    final data = InteractionScope.of(inside);
    expect(data.palette.isDark, isTrue);
    expect(data.suite, InteractionSuite.rail);
    expect(data.reduceMotion, isTrue);
  });

  testWidgets('a dark user keeps the very same colours', (tester) async {
    await tester.pumpWidget(_app(AppearanceMode.dark));
    final inside = _at(tester, _inside), outside = _at(tester, _outside);
    expect(inside.tokens, same(outside.tokens));
    expect(
      DefaultTextStyle.of(inside).style,
      DefaultTextStyle.of(outside).style,
    );
    expect(InteractionScope.of(inside), InteractionScope.of(outside));
  });

  testWidgets('switching the appearance keeps the state', (tester) async {
    await tester.pumpWidget(_app(AppearanceMode.light));
    final state = tester.state(find.byKey(_inside));
    await tester.pumpWidget(_app(AppearanceMode.dark));
    await tester.pumpAndSettle();
    expect(tester.state(find.byKey(_inside)), same(state));
    expect(_at(tester, _inside).tokens.isDark, isTrue);
  });

  for (final (name, open)
      in <(String, void Function(BuildContext, WidgetBuilder))>[
        (
          'client',
          (context, builder) =>
              showStarBridgeDialog<void>(context, builder: builder),
        ),
        (
          'owned',
          (context, builder) =>
              showOwnedDialog<void>(context: context, builder: builder),
        ),
      ]) {
    testWidgets('a $name dialog follows its opener, and so does the next', (
      tester,
    ) async {
      await tester.pumpWidget(_app(AppearanceMode.light));
      const first = Key('first'), second = Key('second');
      for (final (from, dark) in [(_outside, false), (_inside, true)]) {
        open(
          _at(tester, from),
          (_) => const Dialog(child: _Opener(key: first)),
        );
        await tester.pumpAndSettle();
        expect(_at(tester, first).tokens.isDark, dark);
        showStarBridgeDialog<void>(
          _at(tester, first),
          builder: (_) => const Dialog(child: _Opener(key: second)),
        );
        await tester.pumpAndSettle();
        expect(_at(tester, second).tokens.isDark, dark);
        Navigator.of(_at(tester, second)).pop();
        await tester.pumpAndSettle();
        Navigator.of(_at(tester, first)).pop();
        await tester.pumpAndSettle();
      }
    });
  }

  // Every dialog of the app goes through the same entry: one that is not
  // opened from a dark page must be exactly what it was before.
  for (final mode in AppearanceMode.values) {
    testWidgets('dialogs from other pages are untouched, ${mode.name}', (
      tester,
    ) async {
      await tester.pumpWidget(_app(mode));
      final page = _at(tester, _outside);
      Widget builder(BuildContext _) =>
          const Dialog(child: _Opener(key: Key('dialog')));
      expect(
        DarkSurface.carry(page, builder),
        same(builder),
        reason: 'nothing is put around the dialog',
      );

      // The colours an app-level dialog has always had: the navigator's.
      final app = tester.element(find.byType(Navigator).first);
      showStarBridgeDialog<void>(page, builder: builder);
      await tester.pumpAndSettle();
      final dialog = _at(tester, const Key('dialog'));
      expect(dialog.tokens, same(app.tokens));
      expect(dialog.tokens.isDark, mode == AppearanceMode.dark);
      expect(Theme.of(dialog).brightness, Theme.of(app).brightness);
      expect(
        InteractionScope.of(dialog).palette.isDark,
        mode == AppearanceMode.dark,
      );
      expect(
        tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(Dialog),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        Theme.of(app).dialogTheme.backgroundColor,
      );
      Navigator.of(dialog).pop();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a dark user\'s dialogs from a dark page are untouched too', (
    tester,
  ) async {
    await tester.pumpWidget(_app(AppearanceMode.dark));
    Widget builder(BuildContext _) => const SizedBox.shrink();
    expect(DarkSurface.carry(_at(tester, _inside), builder), same(builder));
  });
}

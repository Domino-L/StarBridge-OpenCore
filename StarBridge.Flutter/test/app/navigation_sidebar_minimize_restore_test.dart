import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_width_motion.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';

/// User report 12-17: with the sidebar kept open, every restore from the
/// taskbar played the open motion again. Minimised, Windows lays the window
/// out at 0 x 0, which folded the sidebar; restoring then animated it open.
void main() {
  for (final collapsed in [false, true]) {
    testWidgets('minimise and restore keeps the sidebar still '
        '(collapsed: $collapsed)', (t) async {
      final preference = NavigationSidebarPreference(null);
      await preference.save(NavigationSidebarSaved(collapsed: collapsed));
      final modes = <ShellLayoutMode>[];
      final widths = <double>[];
      var animated = false;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 720);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [AppStringsDelegate()],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('zh', 'CN'),
          ),
          home: Material(
            child: NavigationSidebarPreferenceScope(
              preference: preference,
              child: ShellNavigationLayout(
                builder: (context, mode) {
                  modes.add(mode);
                  return Align(
                    alignment: Alignment.topLeft,
                    child: NavigationAnimatedWidth(
                      width: mode.navigationWidth(context.tokens.density),
                      retracting: false,
                      builder: (context, width, animating) {
                        widths.add(width);
                        animated |= animating;
                        return SizedBox(width: width, height: 10);
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await t.pump();
      final rest = collapsed ? ShellLayoutMode.iconOnly : ShellLayoutMode.wide;
      expect(modes.last, rest);
      final restWidth = widths.last;

      // Minimised: the window reports no room at all.
      t.view.physicalSize = Size.zero;
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      // Restored from the taskbar.
      t.view.physicalSize = const Size(1280, 720);
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));

      expect(modes.toSet(), {rest});
      expect(animated, isFalse);
      expect(widths.toSet(), {restWidth});
      await t.pump(const Duration(milliseconds: 500));
    });
  }

  testWidgets('a really narrow window still folds the sidebar', (t) async {
    final preference = NavigationSidebarPreference(null);
    ShellLayoutMode? mode;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 720);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: NavigationSidebarPreferenceScope(
          preference: preference,
          child: ShellNavigationLayout(
            builder: (context, m) {
              mode = m;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(mode, ShellLayoutMode.wide);
    t.view.physicalSize = const Size(900, 720);
    await t.pump();
    expect(mode, ShellLayoutMode.iconOnly);
  });
}

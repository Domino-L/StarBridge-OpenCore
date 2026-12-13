import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

Future<double> _iconX(
  WidgetTester tester,
  ShellLayoutMode mode,
  double width,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('en'),
      ),
      locale: const Locale('en'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(
        // Keep the row's origin fixed while varying its available width.
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: ShellNavigationItem(
              descriptor: FeatureDescriptor(
                id: 'room',
                route: '/room',
                labelKey: 'navigation.rooms',
                descriptionKey: 'navigation.rooms',
                icon: StarBridgeIconSemantic.room,
                navigationRegion: NavigationRegion.primary,
                order: 0,
                buildDestination: (_) => const SizedBox(),
              ),
              mode: mode,
              selected: false,
              onPressed: () {},
              onKeyboardPressed: () {},
              onPrevious: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return tester.getCenter(find.byType(StarBridgeIcon)).dx;
}

void main() {
  testWidgets('rail icon x is width independent and matches the expanded row', (
    tester,
  ) async {
    final expandedX = await _iconX(tester, ShellLayoutMode.wide, 224);
    final centers = <double>[];
    for (final width in <double>[40, 44, 52, 60, 80]) {
      final x = await _iconX(tester, ShellLayoutMode.iconOnly, width);
      centers.add(x);
      expect(x, expandedX, reason: 'host width=$width');
    }
    expect(centers.toSet(), hasLength(1));
  });
}

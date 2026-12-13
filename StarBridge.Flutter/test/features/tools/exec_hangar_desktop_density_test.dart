import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_motion_controls.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_page.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_port.dart';

/// Windows uses compact density and shrink-wrapped tap targets, while the
/// theme's button minimum width is 0. The tests' default platform (Android)
/// hides that combination, so these run as Windows.
void main() {
  testWidgets('buttons keep non-negative constraints at desktop density', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            ExecHangarMotionButton(
              TextButton(onPressed: () {}, child: const Text('text')),
            ),
            ExecHangarMotionButton(
              FilledButton(onPressed: () {}, child: const Text('filled')),
            ),
            const ExecHangarMotionButton(
              OutlinedButton(onPressed: null, child: Text('outlined')),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('text'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  // Page widths cover a wide and a narrow window with the sidebar either
  // collapsed or expanded.
  for (final width in [1940.0, 1760.0, 1100.0, 900.0, 620.0]) {
    testWidgets('page lays out at desktop density, width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1040);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(ExecHangarPage(port: _Port())));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(
        find.byKey(const Key('exec-expand-schedule'), skipOffstage: false),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}

Widget _app(Widget body) {
  const locale = Locale('zh', 'CN');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(
      FutureRestraintStyle.resolve(AppearanceMode.dark),
      locale,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(body: body),
  );
}

final _now = DateTime.utc(2026, 10, 9);

final class _Port implements ExecHangarPort {
  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) async =>
      ExecHangarSnapshot(
        revision: 0,
        reminders: const ExecHangarReminders(enabled: true),
        now: _now,
        reliable: true,
        refreshFailed: false,
        deliveryState: 'idle',
        phases: const [],
        windows: [
          for (var i = 1; i <= 4; i++)
            ExecHangarWindow(
              _now.add(Duration(hours: 3 * i)),
              _now.add(Duration(hours: 3 * i + 1)),
            ),
        ],
        plan: ExecHangarPlan(
          active: false,
          state: 'idle',
          onlyNext: false,
          endsAt: _now.add(const Duration(hours: 1)),
          next: ExecHangarNotice(
            _now.add(const Duration(minutes: 30)),
            _now.add(const Duration(minutes: 40)),
            false,
          ),
        ),
      );

  @override
  Future<ExecHangarSnapshot> save(
    ExecHangarReminders reminders,
    int revision,
  ) => read();

  @override
  Future<ExecHangarSnapshot> monitor(
    ExecHangarAction action,
    int revision, {
    int durationMinutes = 60,
    bool onlyNext = false,
  }) => read();
}

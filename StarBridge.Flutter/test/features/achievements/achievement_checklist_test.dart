import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_checklist.dart';
import 'package:starbridge_flutter/features/achievements/achievement_checklist_data.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';
import 'package:starbridge_flutter/features/achievements/journey_station_markers.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    String id,
    Iterable<String> awards, {
    Locale locale = const Locale('zh', 'CN'),
    double width = 720,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final presentation = AchievementPresentation(
      achievementCatalog.firstWhere((d) => d.id == id),
      AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        earnedAt: {for (final award in awards) award: DateTime.utc(2026, 11, 11)},
      ),
      AppStrings.resolve(locale),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          locale,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AchievementChecklist(presentation: presentation),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(String id) => find.byKey(Key('achievement-checklist-$id'));
  final toggle = find.byKey(const Key('achievement-checklist-toggle'));

  test('the walker list names exactly the stations that count', () {
    final listed = [
      for (final group in achievementChecklists['journey-pyro-all']!)
        for (final item in group.items) item.$1,
    ];
    expect(listed, hasLength(11));
    expect(listed.toSet(), pyroStationMarkers);
  });

  testWidgets('a long list starts folded and unfolds in place', (tester) async {
    await pump(tester, 'journey-pyro-all', [
      'journey-station-rr-p2-l4',
      'journey-station-rr-p3-l1',
      // Closed station: recorded by the server, not part of the list.
      'journey-station-rr-p1-l2',
    ]);
    expect(find.text('已到 2 / 11'), findsOneWidget);
    expect(row('journey-station-rr-p2-l4'), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    for (final id in pyroStationMarkers) {
      expect(row(id), findsOneWidget);
    }
    expect(find.text('盛放星 · 1 / 3'), findsOneWidget);
    expect(row('journey-station-rr-p1-l2'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row('journey-station-rr-p2-l4'), findsNothing);
  });

  testWidgets('all 11 without the award is shown as reached, not granted', (
    tester,
  ) async {
    // A server still asking for 23 has not issued it yet (D970 rollout).
    await pump(tester, 'journey-pyro-all', pyroStationMarkers);
    expect(find.text('已到 11 / 11'), findsOneWidget);
    final checklist = tester.widget<AchievementChecklist>(
      find.byType(AchievementChecklist),
    );
    expect(checklist.presentation.earned, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short list is always open', (tester) async {
    await pump(tester, 'journey-stanton', ['journey-area18'], width: 320);
    expect(toggle, findsNothing);
    expect(find.text('18区'), findsOneWidget);
    expect(find.text('已到 1 / 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

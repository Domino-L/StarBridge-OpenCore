// Real-page captures of the achievement hall for the board (user 11-28 hall
// questions: space, quality colours, date alignment, structure). Runs only with
// --dart-define=ACHIEVEMENT_CAPTURE_DIR=<dir>; otherwise it returns at once.
// Test-only fixtures, never product data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;

const _dir = String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR');
const _prefix = String.fromEnvironment(
  'ACHIEVEMENT_CAPTURE_PREFIX',
  defaultValue: 'now',
);

// Journey mostly collected (3 left, as in the user's screenshot); hangar mixed.
final _earned = <String, DateTime>{
  'first-entry': DateTime.utc(2026, 9, 2, 20),
  'journey-stanton': DateTime.utc(2026, 9, 3, 19),
  'journey-lorville': DateTime.utc(2026, 9, 3, 21),
  'journey-new-babbage': DateTime.utc(2026, 9, 5, 22),
  'journey-orison': DateTime.utc(2026, 9, 8, 20),
  'journey-grimhex': DateTime.utc(2026, 9, 12, 23),
  'contract-first': DateTime.utc(2026, 9, 6, 20),
  // One earned and one locked per tier in the contract hall (D449 close-up).
  'contract-tsg-complete': DateTime.utc(2026, 9, 9, 20),
  'contract-tsg-swift': DateTime.utc(2026, 9, 10, 20),
  for (final stage in [1, 2, 3, 5, 7])
    'contract-gauntlet-$stage': DateTime.utc(2026, 9, 12 + stage, 20),
  'hangar-home-1': DateTime.utc(2026, 9, 2, 20),
  'hangar-home-2': DateTime.utc(2026, 9, 2, 20),
  'hangar-home-3': DateTime.utc(2026, 9, 2, 20),
  'hangar-collection-1': DateTime.utc(2026, 9, 2, 20),
  'hangar-collection-2': DateTime.utc(2026, 9, 2, 20),
  'hangar-paths-1': DateTime.utc(2026, 9, 2, 20),
};

// --dart-define=ACHIEVEMENT_CAPTURE_FULL_JOURNEY=true: the journey set is complete.
const _fullJourney = bool.fromEnvironment('ACHIEVEMENT_CAPTURE_FULL_JOURNEY');
Map<String, DateTime> get _earnedNow => {
  ..._earned,
  if (_fullJourney)
    for (final id in [
      'journey-area18',
      'journey-levski',
      'journey-pyro-majors',
      'journey-pyro-all',
    ])
      id: DateTime.utc(2026, 9, 20, 20),
};

class _Own implements AchievementCollectionPort {
  @override
  Future<AchievementCollection> read({required int generation}) async =>
      AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        earnedAt: _earnedNow,
        progress: const {
          'hangar-home': 7,
          'hangar-collection': 6,
          'hangar-paths': 2,
        },
        percentages: const {'hangar-home-3': 5200},
        tiers: const {},
      );
}

class _NoScm implements AchievementCollectionPort {
  @override
  Future<AchievementCollection> read({required int generation}) async =>
      AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        earnedAt: const {},
      );
}

Widget _app(ValueListenable<AccountProjection> account, AppearanceMode mode) =>
    RepaintBoundary(
      key: const Key('hall-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(mode),
          const Locale('zh', 'CN'),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: AchievementsPage(
            account: account,
            port: _Own(),
            scmPort: _NoScm(),
          ),
        ),
      ),
    );

Future<void> _fonts(WidgetTester tester) => tester.runAsync(() async {
  for (final font in {
    'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
    'Saira': 'assets/fonts/Saira-VF.ttf',
    'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
    'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
    'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
  }.entries) {
    await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
  }
});

Future<void> _art(WidgetTester tester) => tester.runAsync(() async {
  final context = tester.element(find.byType(AchievementsPage));
  for (final d in achievementCatalog) {
    for (final asset in {
      d.earnedAsset,
      d.lockedAsset,
      ?d.earnedDetailAsset,
      ?d.lockedDetailAsset,
    }) {
      try {
        await precacheImage(AssetImage(asset), context);
      } catch (_) {}
    }
  }
});

Future<void> _shot(WidgetTester tester, String name) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('hall-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('capture achievement hall', (tester) async {
    if (_dir.isEmpty) return;
    await _fonts(tester);
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final (label, width, height) in [
      ('wide', 1920.0, 1080.0),
      ('narrow', 820.0, 1100.0),
    ]) {
      for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(_app(account, mode));
        await _settle(tester);
        await _art(tester);
        await _settle(tester);
        await _art(tester);
        await _settle(tester);
        await _shot(tester, '$_prefix-$label-entry-${mode.name}');
        for (final group in [
          'journey',
          'hangar',
          'contract',
          'flight-school',
        ]) {
          final card = find.byKey(Key('achievement-hall-group-bridge:$group'));
          if (group == 'flight-school') expect(card, findsOneWidget);
          if (card.evaluate().isEmpty) continue;
          await tester.ensureVisible(card.first);
          await tester.pumpAndSettle();
          await tester.tap(card.first);
          await _settle(tester);
          await _art(tester);
          await _settle(tester);
          await _shot(tester, '$_prefix-$label-$group-${mode.name}');
        }
        expect(tester.takeException(), isNull);
      }
    }
  });
}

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
import 'package:starbridge_flutter/features/achievements/swift_leaderboard.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

export 'achievement_hall_test_helpers.dart';

import 'scm_achievements_test.dart' as scm_fixture;

class PageTestOfflineMode extends ChangeNotifier
    implements ConnectionModeControl {
  @override
  ConnectionModeSnapshot snapshot = ConnectionModeSnapshot(
    scope: 1,
    revision: 4,
    state: ConnectionModeState.offline,
    offlineAccount: OfflineAccountDisplay('Pilot', DateTime.utc(2026, 9, 4)),
  );
  @override
  bool get failed => false;
  @override
  bool get busy => false;
  @override
  bool get allowsOnlineTraffic => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
  void clear() {
    snapshot = const ConnectionModeSnapshot(state: ConnectionModeState.local);
    notifyListeners();
  }
}

class PageTestRecords implements AchievementCollectionPort {
  PageTestRecords(this.awards, [this.progress, this.cachedAtUtc]);
  final Map<String, DateTime> awards;
  final Map<String, int>? progress;
  final DateTime? cachedAtUtc;
  @override
  Future<AchievementCollection> read({required int generation}) async =>
      AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        earnedAt: awards,
        progress: progress,
        cachedAtUtc: cachedAtUtc,
      );
}

class PageTestScmRecords implements AchievementCollectionPort {
  const PageTestScmRecords({this.total = 129});
  final int total;

  @override
  Future<AchievementCollection> read({required int generation}) =>
      scm_fixture.read(
        first: scm_fixture.page(0, total: total),
        next: (offset, _) async => scm_fixture.page(offset, total: total),
      );
}

// 紧凑布局夹具包括初入星海和整个机库分组。
final _compactCatalog = achievementCatalog
    .where((d) => d.id == 'first-entry' || d.groupId == 'hangar')
    .toList();

Widget achievementPageTestApp({
  required ValueListenable<AccountProjection> account,
  AchievementCollectionPort port = const UnavailableAchievementCollection(),
  AchievementCollectionPort? scmPort,
  SwiftLeaderboardController? leaderboard,
  List<AchievementDefinition>? catalog,
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode appearance = AppearanceMode.dark,
  double textScale = 1,
  ConnectionModeControl? mode,
  GameTelemetryPort? telemetry,
}) => RepaintBoundary(
  key: const Key('achievement-capture'),
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(
      FutureRestraintStyle.resolve(appearance),
      locale,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: true,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: AchievementsPage(
        account: account,
        port: port,
        scmPort: scmPort,
        leaderboard: leaderboard,
        catalog: catalog ?? _compactCatalog,
        mode: mode,
        telemetry: telemetry,
      ),
    ),
  ),
);

Future<void> settleAchievementHall(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

void sizeAchievementPageTest(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> captureAchievementPageTest(
  WidgetTester tester,
  String name,
) async {
  const directory = String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR');
  if (directory.isEmpty) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('achievement-capture')),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> loadAchievementPagePreviewMaterial(WidgetTester tester) async {
  if (const String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR').isEmpty) return;
  await tester.runAsync(() async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
      'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
    final context = tester.element(find.byType(AchievementsPage));
    for (final definition in achievementCatalog) {
      for (final asset in [definition.lockedAsset, definition.earnedAsset]) {
        await precacheImage(AssetImage(asset), context);
      }
    }
  });
  await tester.pumpAndSettle();
}

// Deliberately synthetic and test-only: never added to the product catalog.
List<AchievementDefinition> futureAchievementPageCatalog(
  int count, {
  required int groupCount,
}) => List.generate(
  count,
  (i) => AchievementDefinition(
    id: 'future-$i',
    nameKey: 'Future $i',
    conditionKey: 'Archive requirement $i',
    memoryKey: achievementCatalog.first.memoryKey,
    earnedAsset: achievementCatalog.first.earnedAsset,
    lockedAsset: achievementCatalog.first.lockedAsset,
    groupId: 'g${i % groupCount}',
    groupNameKey: 'Group ${i % groupCount}',
    target: 100,
  ),
);

import 'dart:ui' show Locale;

import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/bridge_achievement_collection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';

import '../../_support/restricted_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final flightSchool = achievementCatalog
      .where((entry) => entry.groupId == 'flight-school')
      .toList();
  final expectedIds = [
    for (var stage = 1; stage <= 8; stage++) 'contract-gauntlet-$stage',
    'contract-gauntlet-graduate',
  ];

  test('Flight School is a distinct group after Contracts', () {
    expect(flightSchool.map((entry) => entry.id), expectedIds);
    expect(achievementCatalog.map((entry) => entry.groupId).toSet().toList(), [
      'journey',
      'contract',
      'flight-school',
      'hangar',
      'adventures',
      'collection',
    ]);
    final strings = AppStrings.resolve(const Locale('en', 'US'));
    expect(strings.text('achievements.group.flightSchool'), 'Flight School');
    for (var index = 0; index < flightSchool.length; index++) {
      final entry = flightSchool[index];
      expect(entry.source, AchievementSource.bridge);
      expect(entry.groupNameKey, 'achievements.group.flightSchool');
      expect(entry.target, isNull);
      expect(
        achievementQualityPoints(achievementQuality(entry)),
        [250, 250, 250, 250, 600, 600, 1500, 1500, 1500][index],
      );
      expect(
        strings.text(entry.nameKey),
        index < 8 ? 'Combat Gauntlet · ${index + 1}' : 'Honor Graduate',
      );
      expect(
        strings.text(entry.conditionKey),
        index < 8
            ? "Complete Gilly Flight School's Combat Gauntlet - Scenario #${index + 1}"
            : 'Complete all eight Combat Gauntlet scenarios',
      );
    }
  });

  test(
    'confirmed Flight School awards resolve in rarity and visitor views',
    () {
      final at = DateTime.utc(2026, 9, 1).toIso8601String();
      final collection = BridgeAchievementCollection.parseCollection({
        'earnedAt': {for (final id in expectedIds) id: at},
        'rarityState': 'ready',
        'rarity': {
          'schemaVersion': 1,
          'windowDays': 30,
          'activeAccounts': 100,
          'computedAt': at,
          'percentages': {for (final id in expectedIds) id: 100},
          'tiers': {for (final id in expectedIds) id: 'rare'},
        },
      }, 1);
      expect(collection.earnedAt.keys, unorderedEquals(expectedIds));
      expect(collection.percentages, {for (final id in expectedIds) id: 100});
      expect(collection.tiers, {for (final id in expectedIds) id: 'rare'});
      final visible = profileVisitorAchievements([
        for (final id in expectedIds)
          PersonalProfilePublicAchievement(id, DateTime.parse(at)),
      ]);
      expect(visible.map((item) => item.definition.id), expectedIds);
    },
  );

  const artTest = 'Flight School art pairs are declared and bundled';
  final paths = [
    for (final id in expectedIds)
      for (final state in ['earned', 'locked'])
        for (final suffix in ['-192.webp', '-512.webp', '.png'])
          'assets/achievements/$id-$state$suffix',
  ];
  final skip = paths
      .map((path) => restrictedFileSkip(artTest, 'media', path))
      .whereType<String>()
      .firstOrNull;
  test(artTest, () async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = manifest.listAssets().toSet();
    for (final entry in flightSchool) {
      final path = 'assets/achievements/${entry.id}';
      expect(entry.earnedAsset, '$path-earned-192.webp');
      expect(entry.earnedDetailAsset, '$path-earned-512.webp');
      expect(entry.lockedAsset, '$path-locked-192.webp');
      expect(entry.lockedDetailAsset, '$path-locked-512.webp');
    }
    expect(assets, containsAll(paths));
    for (final path in paths) {
      final bytes = await rootBundle.load(path);
      final image = await decodeImageFromList(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      image.dispose();
    }
  }, skip: skip);
}

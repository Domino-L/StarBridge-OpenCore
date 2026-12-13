import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';

void main() {
  test('owner legacy picks resolve to the highest earned level', () {
    final when = DateTime.utc(2026, 11, 8);
    final items = profileOwnerAchievements(
      AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        catalog: achievementCatalog,
        earnedAt: {
          'hangar-home-2': when,
          'hangar-home-4': when,
          'hangar-paths-3': when,
        },
      ),
      [
        'hangar-paths',
        'hangar-home',
        'hangar-collection',
        'hangar-home-2',
        'hangar-home-4',
      ],
    );
    expect(items.map((item) => item.definition.id), [
      'hangar-paths-3',
      'hangar-home-4',
      'hangar-home-2',
    ]);
    expect(items.map((item) => item.earnedAt), [when, when, when]);
  });

  test('visitor showcase resolves each award ID to its own artwork', () {
    final snapshot = parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': false,
      'profile': {
        'isPublic': true,
        'visibility': 'everyone',
        'revision': 1,
        'identity': {
          'callSign': 'Synthetic pilot',
          'gameHandle': 'SyntheticPilot',
        },
        'content': <String, Object?>{},
        'publicAchievements': [
          {'id': 'hangar-home-5', 'earnedAt': '2026-11-08T00:00:00Z'},
          {'id': 'hangar-collection-2', 'earnedAt': '2026-11-08T00:00:00Z'},
          {'id': 'first-entry', 'earnedAt': '2026-11-08T00:00:00Z'},
        ],
      },
    });
    final items = profileVisitorAchievements(
      snapshot.showcaseData.publicAchievements!,
    );
    expect(items.map((item) => item.definition.id), [
      'hangar-home-5',
      'hangar-collection-2',
      'first-entry',
    ]);
    expect(items.take(2).map((item) => item.definition.earnedAsset), [
      'assets/achievements/home-5-192.webp',
      'assets/achievements/collection-2-192.webp',
    ]);
  });
}

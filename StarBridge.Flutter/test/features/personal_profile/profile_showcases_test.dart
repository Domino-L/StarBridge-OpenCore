import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_edit_groups.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module_grid.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_copy.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_side_rail.dart';

import 'package:starbridge_flutter/features/personal_profile/profile_showcase_extensions.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_next_bands.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';

import '../gameplay_time/gameplay_time_test.dart' as support;
import 'profile_polish_regression_test.dart' as localized;

Map<String, Object?> _payload({
  required bool editable,
  Map<String, Object?> content = const {},
  Object? publicAchievements,
}) => {
  'schemaVersion': 1,
  'editable': editable,
  'profile': {
    'isPublic': true,
    'visibility': 'everyone',
    'revision': 3,
    'identity': {'callSign': 'Showcase Pilot', 'gameHandle': 'Showcase_Pilot'},
    'content': {
      'introduction': 'Hello',
      'modules': [
        {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 0},
        {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 3},
        {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 6},
      ],
      ...content,
    },
    'publicAchievements': ?publicAchievements,
  },
};

List<String> _order(List<PersonalProfileModuleLayoutItem> layout) {
  final visible =
      PersonalProfileLayout.singleColumn(layout)
          .where((e) => e.isVisible)
          .toList()
        ..sort((a, b) => a.position.compareTo(b.position));
  return [for (final item in visible) item.moduleId];
}

class _Salutes implements ProfileSalutePort {
  _Salutes(this.answer);
  final ProfileSaluteResult answer;
  int calls = 0;
  @override
  Future<ProfileSaluteResult> salute(String businessSubjectId) async {
    calls++;
    expect(businessSubjectId, 'synthetic');
    return answer;
  }
}

void main() {
  testWidgets('rail switch titles use the profile locale', (tester) async {
    for (final (locale, salute, progress) in const [
      (Locale('zh', 'CN'), '致敬', '成就进度'),
      (Locale('zh', 'TW'), '致敬', '成就進度'),
      (Locale('en', 'US'), 'Salutes', 'Achievement progress'),
    ]) {
      await tester.pumpWidget(
        localized.app(
          Builder(
            builder: (context) => Column(
              children: [
                Text(profileShowcaseCopy(context, 'salute')),
                Text(profileShowcaseCopy(context, 'progress')),
              ],
            ),
          ),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(salute), findsOneWidget);
      expect(find.text(progress), findsOneWidget);
    }
  });

  testWidgets('owner and visitor rail switches are independent', (
    tester,
  ) async {
    final collection = ValueNotifier(
      AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        catalog: [achievementCatalog.first],
        earnedAt: {achievementCatalog.first.id: DateTime.utc(2026)},
      ),
    );
    addTearDown(collection.dispose);
    for (final owner in [false, true]) {
      for (final (salute, progress) in const [
        (false, true),
        (true, false),
        (false, false),
        (true, true),
      ]) {
        final scenario = 'owner=$owner salute=$salute progress=$progress';
        final payload = _payload(
          editable: owner,
          content: {
            'showcases': [
              {'id': 'salute', 'isVisible': salute},
              {'id': 'achievement-progress', 'isVisible': progress},
            ],
          },
        );
        (payload['profile'] as Map).addAll(<String, Object>{
          'salute': {'count': 1, 'thisWeek': 1, 'salutedToday': false},
          if (!owner)
            'achievementProgress': [
              {'groupId': 'journey', 'earned': 1, 'total': 3},
            ],
        });
        final rail = PersonalProfileSideRail(
          projection: PersonalProfileProjection.fromSnapshot(
            parsePersonalProfileSnapshot(payload),
          ),
          isSelf: owner,
        );
        await tester.pumpWidget(
          support.app(
            owner
                ? ProfileAchievementsScope(
                    collection: collection,
                    activate: () async {},
                    child: rail,
                  )
                : rail,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(PersonalProfileSideRail),
          findsOneWidget,
          reason: scenario,
        );
        expect(
          find.byType(ProfileSaluteBand),
          salute ? findsOneWidget : findsNothing,
          reason: scenario,
        );
        expect(
          find.byType(ProfileProgressSection),
          progress ? findsOneWidget : findsNothing,
          reason: scenario,
        );
        expect(
          find.byKey(const Key('profile-rail-achievement-progress')),
          progress ? findsOneWidget : findsNothing,
          reason: scenario,
        );
      }
    }
  });

  test('extra groups follow ids through layout edits and explicit clears', () {
    final record = parsePersonalProfileSnapshot(
      _payload(
        editable: true,
        content: {
          'showcases': [
            for (final id in ProfileAchievementSlots.ids)
              {'id': id, 'isVisible': id != 'achievements-3'},
          ],
          'achievementShowcase': ['first-entry'],
          'achievementShowcaseExtras': [
            ['journey-area18'],
            ['journey-lorville'],
            [],
            [for (var i = 0; i < 12; i++) 'id-$i'],
            ['overflow'],
          ],
        },
      ),
    );
    final layout = PersonalProfileLayout.singleColumn(record.moduleLayout);
    expect(ProfileAchievementSlots.groups(layout), hasLength(4));
    expect(ProfileAchievementSlots.groups(layout).last, hasLength(9));
    expect(
      layout.firstWhere((item) => item.moduleId == 'achievements-3').isVisible,
      isFalse,
    );
    Map<String, Object?> save(List<PersonalProfileModuleLayoutItem> next) =>
        personalProfileEditGroups(
          record,
          PersonalProfileEdit(
            callSign: record.callSign,
            about: record.about,
            avatarStyle: record.avatarStyle,
            wallpaperId: record.wallpaperId,
            visibility: record.visibility,
            moduleLayout: next,
            achievementShowcase: const ['journey-orison'],
          ),
        )['layout']!;
    final promoted = ProfileAchievementSlots.remove(layout, 'achievements');
    expect(
      promoted.firstWhere((e) => e.moduleId == 'achievements').achievementIds,
      isNull,
    );
    expect(ProfileAchievementSlots.groups(promoted).first, [
      'journey-lorville',
    ]);
    final changed = save(
      ProfileAchievementSlots.remove(layout, 'achievements-2'),
    );
    expect(changed['achievementShowcase'], ['journey-orison']);
    expect((changed['achievementShowcaseExtras'] as List).first, [
      'journey-lorville',
    ]);
    expect(
      (changed['showcases'] as List)
          .where((e) => e['id'] == 'achievements-2')
          .single['isVisible'],
      false,
    );
    final clear = save(
      layout
          .where((item) => !ProfileAchievementSlots.isExtra(item.moduleId))
          .toList(),
    );
    expect(clear['achievementShowcaseExtras'], isEmpty);
  });

  testWidgets('old profile has one slot and neither new band', (tester) async {
    for (final editable in [false, true]) {
      final record = parsePersonalProfileSnapshot(_payload(editable: editable));
      expect(ProfileAchievementSlots.count(record.moduleLayout), 1);
      await tester.pumpWidget(
        support.app(
          SingleChildScrollView(
            child: PersonalProfileSideRail(
              projection: PersonalProfileProjection.fromSnapshot(record),
              isSelf: editable,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PersonalProfileSideRail), findsOneWidget);
      expect(find.byType(ProfileSaluteBand), findsNothing);
      expect(find.byType(ProfileAchievementProgressBand), findsNothing);
    }
  });

  testWidgets(
    'owner progress uses the shared collection and each extra has its own picker',
    (tester) async {
      final payload = _payload(
        editable: true,
        content: {
          'showcases': [
            for (final id in [
              'achievements',
              'achievements-2',
              'achievements-3',
            ])
              {'id': id, 'isVisible': true},
          ],
          'achievementShowcase': ['first-entry'],
          'achievementShowcaseExtras': [
            ['journey-lorville'],
            <String>[],
          ],
        },
      );
      (payload['profile'] as Map)['salute'] = <String, Object>{
        'count': 0,
        'thisWeek': 0,
        'salutedToday': false,
      };
      final profile = parsePersonalProfileSnapshot(payload);
      final projection = PersonalProfileProjection.fromSnapshot(profile);
      var layout = PersonalProfileLayout.normalize(profile.moduleLayout);
      final collection = ValueNotifier(
        AchievementCollection(
          generation: 1,
          status: AchievementCollectionStatus.ready,
          catalog: achievementCatalog
              .where(
                (d) => [
                  'journey-lorville',
                  'first-entry',
                  'journey-area18',
                ].contains(d.id),
              )
              .toList(),
          earnedAt: {
            'first-entry': DateTime.utc(2026),
            'journey-lorville': DateTime.utc(2026),
          },
        ),
      );
      addTearDown(collection.dispose);
      await tester.binding.setSurfaceSize(const Size(970, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        support.app(
          ProfileAchievementsScope(
            collection: collection,
            activate: () async {},
            child: StatefulBuilder(
              builder: (context, update) => Column(
                children: [
                  ProfileProgressSection(
                    data: profile.showcaseData,
                    owner: true,
                  ),
                  PersonalProfileModuleGrid(
                    projection: projection,
                    visitorView: false,
                    editing: true,
                    layout: layout,
                    achievementPicks: const ['first-entry'],
                    onAchievementPicksChanged: (_) =>
                        fail('First group must not change'),
                    onLayoutChanged: (next) => update(() => layout = next),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 3 · 66%'), findsWidgets);
      expect(find.text('0 / 9'), findsOneWidget);
      final picker = find.byKey(
        const Key('profile-module-edit-achievements-3'),
      );
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('profile-achievement-picker')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('profile-achievement-pick-first-entry')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('profile-achievement-picker-apply')),
      );
      await tester.pumpAndSettle();
      expect(ProfileAchievementSlots.groups(layout), [
        ['journey-lorville'],
        ['first-entry'],
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('visitor progress, rail order, and track beneath fill', (
    tester,
  ) async {
    final payload = _payload(editable: false);
    (payload['profile'] as Map).addAll(<String, Object>{
      'salute': {'count': 5, 'thisWeek': 2, 'salutedToday': false},
      'achievementProgress': [
        {'groupId': 'journey', 'earned': 3, 'total': 3},
        {'groupId': 'contract', 'earned': 1, 'total': 3},
      ],
    });
    final profile = parsePersonalProfileSnapshot(payload);
    await tester.pumpWidget(
      support.app(
        SingleChildScrollView(
          child: PersonalProfileSideRail(
            projection: PersonalProfileProjection.fromSnapshot(profile),
            isSelf: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final salute = find.byType(ProfileSaluteBand),
        progress = find.byType(ProfileAchievementProgressBand);
    expect(
      tester.getBottomLeft(salute).dy,
      lessThanOrEqualTo(tester.getTopLeft(progress).dy),
    );
    expect(find.text('全收集'), findsOneWidget);
    expect(find.text('4 / 6 · 66%'), findsOneWidget);
    final stacks = find.descendant(of: progress, matching: find.byType(Stack));
    expect(stacks, findsNWidgets(2));
    for (final stack in tester.widgetList<Stack>(stacks)) {
      expect(stack.children.first, isA<ColoredBox>());
      expect(stack.children.last, isA<FractionallySizedBox>());
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'salutes handle success, repeat, refusal, outage and signed-out visitors',
    (tester) async {
      expect(
        BridgeUserInteraction.saluteFailure(403),
        ProfileSaluteResult.denied,
      );
      expect(
        BridgeUserInteraction.saluteFailure(503),
        ProfileSaluteResult.unavailable,
      );
      expect(
        BridgeUserInteraction.saluteFailure(400),
        ProfileSaluteResult.self,
      );
      for (final answer in ProfileSaluteResult.values) {
        final port = _Salutes(answer);
        await tester.pumpWidget(
          support.app(
            UserProfileTargetScope(
              target: const UserTarget('friend', 'opaque'),
              salutePort: port,
              child: ProfileSaluteBand(
                key: ValueKey(answer),
                summary: const (count: 5, thisWeek: 2, salutedToday: false),
                businessSubjectId: 'synthetic',
                isSelf: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final action = find.byKey(const Key('profile-send-salute'));
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(port.calls, 1);
        final created = answer == ProfileSaluteResult.created;
        expect(find.text(created ? '6' : '5'), findsOneWidget);
        expect(find.text(created ? '本周 +3' : '本周 +2'), findsOneWidget);
        expect(
          find.text(switch (answer) {
            ProfileSaluteResult.created ||
            ProfileSaluteResult.alreadyToday => '今天已经敬过礼了，明天还能再敬',
            ProfileSaluteResult.login => '登录后可用',
            ProfileSaluteResult.denied => '你没有向此人敬礼的权限',
            ProfileSaluteResult.self => '不能向自己敬礼',
            ProfileSaluteResult.unavailable => '敬礼服务暂不可用，请稍后再试',
          }),
          findsOneWidget,
        );
        if (created) {
          await tester.tap(action, warnIfMissed: false);
          await tester.pump();
          expect(port.calls, 1);
        }
      }
      await tester.pumpWidget(
        support.app(
          const ProfileSaluteBand(
            summary: (count: 5, thisWeek: 2, salutedToday: true),
            isSelf: false,
          ),
        ),
      );
      expect(find.text('今天已经敬过礼了，明天还能再敬'), findsOneWidget);
      await tester.pumpWidget(
        support.app(
          const ProfileSaluteBand(
            summary: (count: 5, thisWeek: 2, salutedToday: false),
            isSelf: true,
          ),
        ),
      );
      expect(find.text('本次浏览隐藏致敬栏'), findsNothing);
      expect(find.text('显示致敬栏'), findsNothing);
      expect(find.text('收到的敬礼'), findsOneWidget);
    },
  );
  test(
    'without a saved list the trading card ends; playtime is in the rail',
    () {
      final snapshot = parsePersonalProfileSnapshot(_payload(editable: true));
      final layout = PersonalProfileLayout.normalize(snapshot.moduleLayout);
      // User 11-11: the playtime showcase is retired; the side rail leads with it.
      expect(layout.where((e) => e.moduleId == 'gameplay-time'), isEmpty);
      expect(_order(layout), [
        'favorite-ships',
        'hangar-summary',
        'skilled-roles',
        'trade-card',
      ]);
      expect(
        layout.where((e) => e.moduleId == 'achievements').single.isVisible,
        isFalse,
      );
      // 11-08: the organization showcase is retired; the rail shows them.
      expect(layout.where((e) => e.moduleId == 'organizations'), isEmpty);
      // Released clients never see a showcase-only id in `modules`.
      expect(
        PersonalProfileShowcases.modulesOf(layout).map((e) => e.moduleId),
        isNot(contains('achievements')),
      );
    },
  );

  test('a saved list sets the order and the showcase-only switches', () {
    final snapshot = parsePersonalProfileSnapshot(
      _payload(
        editable: true,
        content: {
          'showcases': [
            {'id': 'achievements', 'isVisible': true},
            {'id': 'skilled-roles', 'isVisible': true},
            {'id': 'trade-card', 'isVisible': false},
            {'id': 'favorite-ships', 'isVisible': true},
            {'id': 'unknown-future', 'isVisible': true},
            {'id': 'achievements', 'isVisible': false},
          ],
          'achievementShowcase': ['journey-area18', 'first-entry', 'BAD ID'],
        },
      ),
    );
    final layout = PersonalProfileLayout.normalize(snapshot.moduleLayout);
    expect(_order(layout), [
      'achievements',
      'skilled-roles',
      'favorite-ships',
      'hangar-summary',
    ]);
    // A list saved while the playtime showcase existed is read without it.
    final placed = parsePersonalProfileSnapshot(
      _payload(
        editable: true,
        content: {
          'showcases': [
            {'id': 'hangar-summary', 'isVisible': true},
            {'id': 'favorite-ships', 'isVisible': true},
            {'id': 'skilled-roles', 'isVisible': true},
            {'id': 'gameplay-time', 'isVisible': true},
          ],
        },
      ),
    );
    expect(
      _order(PersonalProfileLayout.normalize(placed.moduleLayout)).take(3),
      ['hangar-summary', 'favorite-ships', 'skilled-roles'],
    );
    expect(
      PersonalProfileLayout.normalize(placed.moduleLayout)
          .where((e) => e.moduleId == 'gameplay-time'),
      isEmpty,
    );
    // Merging again without a list never brings it back.
    final remerged = PersonalProfileShowcases.merge(
      PersonalProfileLayout.normalize(placed.moduleLayout),
      null,
    );
    expect(remerged.where((e) => e.moduleId == 'gameplay-time'), isEmpty);
    expect(snapshot.showcaseData.achievementShowcase, [
      'journey-area18',
      'first-entry',
    ]);
    expect(snapshot.showcaseData.publicAchievements, isNull);
  });

  test('a visitor read keeps only the server public list, never picks', () {
    final valid = parsePersonalProfileSnapshot(
      _payload(
        editable: false,
        content: {
          'achievementShowcase': ['first-entry'],
        },
        publicAchievements: [
          {'id': 'journey-area18', 'earnedAt': '2026-09-21T12:00:00Z'},
        ],
      ),
    );
    expect(valid.showcaseData.achievementShowcase, isNull);
    expect(valid.showcaseData.publicAchievements!.single.id, 'journey-area18');
    for (final bad in [
      [
        {'id': 'journey-area18', 'earnedAt': '2026-09-21T12:00:00'},
      ],
      [
        {'id': 'Bad Id', 'earnedAt': '2026-09-21T12:00:00Z'},
      ],
      [
        for (var i = 0; i < 10; i++)
          {'id': 'a$i', 'earnedAt': '2026-09-21T12:00:00Z'},
      ],
    ]) {
      expect(
        parsePersonalProfileSnapshot(
          _payload(editable: false, publicAchievements: bad),
        ).showcaseData.publicAchievements,
        isNull,
      );
    }
  });

  test('edits send the showcase list and picks in the layout group only', () {
    final displayed = parsePersonalProfileSnapshot(_payload(editable: true));
    PersonalProfileEdit edit(
      List<PersonalProfileModuleLayoutItem> layout, [
      List<String>? picks,
    ]) => PersonalProfileEdit(
      callSign: displayed.callSign,
      about: displayed.about,
      avatarStyle: displayed.avatarStyle,
      wallpaperId: displayed.wallpaperId,
      visibility: displayed.visibility,
      moduleLayout: layout,
      achievementShowcase: picks,
    );
    final same = PersonalProfileLayout.normalize(displayed.moduleLayout);
    expect(personalProfileEditGroups(displayed, edit(same)), isEmpty);

    final shown = PersonalProfileLayout.show(
      PersonalProfileLayout.singleColumn(same),
      'achievements',
      requestedPosition: 15,
    ).layout;
    final groups = personalProfileEditGroups(
      displayed,
      edit(PersonalProfileLayout.singleColumn(shown), ['first-entry']),
    );
    final layoutGroup = groups['layout']!;
    expect((layoutGroup['showcases'] as List).first, {
      'id': 'favorite-ships',
      'isVisible': true,
    });
    expect(
      (layoutGroup['showcases'] as List),
      contains(equals({'id': 'achievements', 'isVisible': true})),
    );
    expect(layoutGroup['achievementShowcase'], ['first-entry']);
    for (final module in (layoutGroup['modules'] as List? ?? const [])) {
      expect(
        PersonalProfileShowcaseIds.isShowcaseOnly(
          (module as Map)['id'] as String,
        ),
        isFalse,
      );
    }
  });

  testWidgets('a visitor sees only the achievements the server allowed', (
    tester,
  ) async {
    Future<void> pump(Object? publicAchievements) async {
      final snapshot = parsePersonalProfileSnapshot(
        _payload(
          editable: false,
          content: {
            'showcases': [
              {'id': 'achievements', 'isVisible': true},
            ],
          },
          publicAchievements: publicAchievements,
        ),
      );
      final projection = PersonalProfileProjection.fromSnapshot(snapshot);
      await tester.binding.setSurfaceSize(const Size(1100, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        support.app(
          SingleChildScrollView(
            child: PersonalProfileModuleGrid(
              projection: projection,
              visitorView: true,
              isVisitor: true,
              editing: false,
              layout: PersonalProfileLayout.normalize(projection.moduleLayout),
              onLayoutChanged: (_) => fail('Visitor must not edit'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump([
      {'id': 'journey-area18', 'earnedAt': '2026-09-21T12:00:00Z'},
      {'id': 'first-entry', 'earnedAt': '2026-08-01T12:00:00Z'},
    ]);
    expect(find.byKey(const Key('profile-achievement-hero')), findsOneWidget);
    expect(
      find.byKey(const Key('profile-achievement-first-entry')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    expect(find.text('空位'), findsNothing);
    // No public list for this viewer: the showcase is left out entirely.
    await pump(null);
    expect(find.byKey(const Key('profile-module-achievements')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the owner showcase shows picks from the shared collection', (
    tester,
  ) async {
    final snapshot = parsePersonalProfileSnapshot(
      _payload(
        editable: true,
        content: {
          'showcases': [
            {'id': 'achievements', 'isVisible': true},
          ],
        },
      ),
    );
    final projection = PersonalProfileProjection.fromSnapshot(snapshot);
    final collection = ValueNotifier(
      AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        catalog: achievementCatalog,
        earnedAt: {
          'first-entry': DateTime.utc(2026, 8, 1),
          'journey-area18': DateTime.utc(2026, 9, 21),
          'journey-lorville': DateTime.utc(2026, 9, 1),
        },
      ),
    );
    addTearDown(collection.dispose);
    await tester.binding.setSurfaceSize(const Size(1100, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      support.app(
        ProfileAchievementsScope(
          collection: collection,
          activate: () async {},
          child: SingleChildScrollView(
            child: PersonalProfileModuleGrid(
              projection: projection,
              visitorView: false,
              editing: false,
              layout: PersonalProfileLayout.normalize(projection.moduleLayout),
              achievementPicks: const ['journey-lorville', 'first-entry'],
              onLayoutChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Picks in pick order; an earned achievement not picked is left out.
    expect(
      find.byKey(const Key('profile-achievement-first-entry')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('profile-achievement-journey-area18')),
      findsNothing,
    );
    expect(find.text('2 / 9'), findsOneWidget);
    expect(find.text('空位'), findsNWidgets(7));
    final art = find.byType(AchievementArt);
    expect(
      tester.getRect(art.first).overlaps(tester.getRect(art.last)),
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  // User 11-08: "我觉得组织不应该单独一个展柜，默认右侧显示就行了".
  testWidgets('a saved organization showcase is ignored; the rail shows them', (
    tester,
  ) async {
    final snapshot = parsePersonalProfileSnapshot(
      _payload(
        editable: true,
        content: {
          'showcases': [
            {'id': 'organizations', 'isVisible': true},
            {'id': 'gameplay-time', 'isVisible': true},
          ],
        },
      ),
    );
    final layout = PersonalProfileLayout.normalize(snapshot.moduleLayout);
    expect(layout.map((e) => e.moduleId), isNot(contains('organizations')));
    expect(layout.map((e) => e.moduleId), isNot(contains('gameplay-time')));
    expect(PersonalProfileShowcaseIds.isShowcaseOnly('organizations'), isFalse);
    await tester.pumpWidget(
      support.app(
        PersonalProfileSideRail(
          projection: PersonalProfileProjection.fromSnapshot(snapshot),
          isSelf: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-rail-organizations')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

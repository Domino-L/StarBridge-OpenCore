import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_edit_groups.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_local_projection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module_grid.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_presentation.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_achievement_uniqueness.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_picker_widgets.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_showcase_extensions.dart';

import 'profile_picker_test_support.dart';

PersonalProfileSnapshot _page({bool owner = true}) =>
    parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': owner,
      'profile': {
        'revision': 3,
        'isPublic': true,
        'visibility': 'everyone',
        'identity': {'callSign': 'Showcase', 'gameHandle': 'Showcase'},
        'avatarStyle': 0,
        'wallpaperId': 'none',
        if (owner)
          'presentation': {
            'schemaVersion': 1,
            'sourceVersion': null,
            'origins': {
              for (final group in PersonalProfilePresentation.groups)
                group: 'custom',
            },
          },
        if (!owner)
          'publicAchievements': [
            for (final id in [earned.first, earned.first, earned[1]])
              {'id': id, 'earnedAt': '2026-09-21T12:00:00Z'},
          ],
        'content': {
          'modules': <Object>[],
          'showcases': [
            for (final id in ['achievements-2', 'achievements'])
              {'id': id, 'isVisible': true},
          ],
          if (owner)
            'achievementShowcase': [earned.first, earned.first, earned[1]],
          'achievementShowcaseExtras': [
            [earned.first, earned[2], earned[2]],
          ],
        },
      },
    });

void main() {
  test('stable numbering, gaps, repeated picks and null groups', () {
    List<List<String>> clean(List<List<String>?> input) =>
        uniqueAchievementGroups(input, (id) => id);
    expect(clean([]), isEmpty);
    expect(
      clean([
        null,
        [],
        ['c'],
      ]),
      [
        [],
        [],
        ['c'],
      ],
    );
    final separate = [
      ['b', 'a'],
      ['c'],
      ['d'],
    ];
    expect(clean(separate), separate);
    expect(
      clean([
        ['a', 'a'],
        ['b', 'a', 'c'],
        ['c', 'd', 'b'],
      ]),
      [
        ['a'],
        ['b', 'c'],
        ['d'],
      ],
    );
  });

  test('automatic and series display never rewrite extra picks', () {
    final data = collection();
    final extras = [
      [earned.first, earned.last],
    ];
    for (final main in <List<String>?>[null, []]) {
      final shown = profileOwnerAchievementGroups(data, main, extras);
      expect(shown.first, hasLength(9));
      expect(shown.last.single.definition.id, earned.last);
      expect(extras.single, [earned.first, earned.last]);
    }
    final series = data.catalog.firstWhere((d) => d.seriesId != null).seriesId!;
    final levels = data.catalog.where((d) => d.seriesId == series).toList()
      ..sort((a, b) => b.level!.compareTo(a.level!));
    final seriesData = AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      catalog: levels,
      earnedAt: {for (final level in levels) level.id: DateTime.utc(2026)},
    );
    final shown = profileOwnerAchievementGroups(
      seriesData,
      [series],
      [
        [levels.first.id],
      ],
    );
    expect(shown.first.single.definition.id, levels.first.id);
    expect(shown.last, isEmpty);
  });

  test('local projection and merged partial saves keep lowest number', () {
    final page = _page();
    final local = projectLocalProfile(
      page,
      {
        'achievementShowcase': [earned.first],
        'modules': [
          for (final i in [3, 2])
            {
              'id': 'achievements-$i',
              'span': 3,
              'position': (i - 2) * 3,
              'isVisible': true,
              'achievementIds': [
                earned.first,
                earned[2],
                if (i == 3) earned[3],
              ],
            },
        ],
      },
      null,
      null,
      legacyAccount: true,
    );
    expect(ProfileAchievementSlots.groups(local.moduleLayout), [
      [earned[2]],
      [earned[3]],
    ]);
    final presentation = page.presentation!;
    final request = presentation.editRequest({
      'introduction': {'introduction': 'New'},
    })!;
    final content = request['content'] as Map;
    expect(content['achievementShowcase'], earned.take(2).toList());
    expect(content['achievementShowcaseExtras'], [
      [earned[2]],
    ]);
    expect(request['editedGroups'], ['introduction']);
    final partial = presentation.editRequest({
      'layout': {
        'achievementShowcase': [earned[1]],
      },
    })!;
    expect((partial['content'] as Map)['achievementShowcaseExtras'], [
      [earned[2]],
    ]);
    final edits = personalProfileEditGroups(
      page,
      PersonalProfileEdit(
        callSign: page.callSign,
        about: page.about,
        avatarStyle: page.avatarStyle,
        wallpaperId: page.wallpaperId,
        visibility: page.visibility,
        moduleLayout: page.moduleLayout,
        achievementShowcase: [earned[2], earned[2]],
      ),
    );
    final saved = presentation.editRequest(edits)!['content'] as Map;
    expect(saved['achievementShowcase'], [earned[2]]);
    expect(saved['achievementShowcaseExtras'], [[]]);
  });

  for (final owner in [true, false]) {
    testWidgets('unique page, owner=$owner', (t) async {
      final page = _page(owner: owner);
      final projection = PersonalProfileProjection.fromSnapshot(page);
      final data = ValueNotifier(collection());
      addTearDown(data.dispose);
      var main = page.showcaseData.achievementShowcase;
      var layout = page.moduleLayout;
      await mountPicker(
        t,
        size: const Size(1060, 1600),
        body: ProfileAchievementsScope(
          collection: data,
          activate: () async {},
          child: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, update) => PersonalProfileModuleGrid(
                projection: projection,
                visitorView: !owner,
                isVisitor: !owner,
                editing: owner,
                layout: layout,
                achievementPicks: main,
                onAchievementPicksChanged: (value) =>
                    update(() => main = value),
                onLayoutChanged: (value) => update(() => layout = value),
              ),
            ),
          ),
        ),
      );
      final items = t
          .widgetList<ProfileAchievementShowcase>(
            find.byType(ProfileAchievementShowcase),
          )
          .expand((showcase) => showcase.items)
          .map((e) => e.definition.id);
      expect(items, unorderedEquals(earned.take(3)));
      if (!owner) return;
      expect(find.text('2 / 9'), findsOneWidget);
      expect(find.text('1 / 9'), findsOneWidget);
      await tap(t, keyed('profile-module-edit-achievements'));
      await tap(t, achievement('slot-0'));
      await tap(t, achievement('slot-remove-0'));
      await tap(t, achievement('apply'));
      expect(main, [earned[1]]);
      await tap(t, keyed('profile-module-edit-achievements-2'));
      await tap(t, medal(earned.first));
      await tap(t, achievement('apply'));
      expect(ProfileAchievementSlots.groups(layout), [
        [earned[2], earned.first],
      ]);
      expect(t.takeException(), isNull);
    });
  }

  for (final (locale, mode, badge, reason) in [
    (zh, AppearanceMode.dark, '已在展柜 4', '这个成就已在成就展柜 4，先从那里拿出来才能放到这里。'),
    (
      const Locale('zh', 'TW'),
      AppearanceMode.light,
      '已在展櫃 4',
      '這個成就已在成就展櫃 4，先從那裡拿出來才能放到這裡。',
    ),
    (
      const Locale('en'),
      AppearanceMode.dark,
      'In showcase 4',
      'This achievement is already in achievement showcase 4. Take it out there first.',
    ),
  ]) {
    testWidgets('blocked click and drag, narrow $locale', (t) async {
      final context = await mountPicker(
        t,
        size: const Size(680, 820),
        locale: locale,
        mode: mode,
      );
      if (!context.mounted) fail('Missing host');
      final result = showProfileAchievementPicker(
        context,
        collection: collection(),
        selected: [earned[1]],
        usedElsewhere: {earned.first: 4},
      );
      await t.pumpAndSettle();
      expect(find.text(badge), findsOneWidget);
      final selected = t.widget<ProfilePickerCard>(
        find.ancestor(
          of: medal(earned[1]),
          matching: find.byType(ProfilePickerCard),
        ),
      );
      expect(selected.enabled, isTrue);
      expect(selected.order, 1);
      await tap(t, medal(earned.first));
      expect(find.text(reason), findsWidgets);
      await drop(t, await carry(t, medal(earned.first), achievement('slot-1')));
      await tap(t, achievement('apply'));
      expect(await result, [earned[1]]);
      expect(t.takeException(), isNull);
    });
  }
}

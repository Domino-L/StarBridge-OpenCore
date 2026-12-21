import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_presentation.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_edit_groups.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_collaboration.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_auto_import_validation.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';

void main() {
  test(
    'rail switches round-trip without adding implicit defaults or modules',
    () {
      const ids = ['salute', 'achievement-progress'];
      for (final id in ids) {
        expect(
          isCanonicalProfileImportGroup('layout', {
            'modules': [
              {'id': id, 'span': 3, 'isVisible': true, 'position': 0},
            ],
          }),
          isFalse,
        );
      }
      for (final saved in [false, true]) {
        final profile = readPersonalProfileShowcases(
          modules: const [],
          profile: const {},
          editable: true,
          content: {
            'showcases': [
              {'id': 'trade-card', 'isVisible': true},
              if (saved) ...[
                {'id': 'salute', 'isVisible': true},
                {'id': 'salute', 'isVisible': false},
                {'id': 'achievement-progress', 'isVisible': false},
              ],
            ],
          },
        );
        expect(profile.data.saluteVisible, isTrue);
        expect(profile.data.achievementProgressVisible, !saved);
        final layout = PersonalProfileLayout.normalize(profile.layout);
        final wire = PersonalProfileShowcases.wire([
          for (final item in layout)
            ids.contains(item.moduleId)
                ? item.copyWith(isVisible: !item.isVisible)
                : item,
        ]);
        expect(wire.where((e) => ids.contains(e['id'])), [
          if (saved) ...[
            {'id': 'achievement-progress', 'isVisible': true},
            {'id': 'salute', 'isVisible': false},
          ],
        ]);
        expect(
          PersonalProfileShowcases.modulesOf(layout)
              .where((e) => ids.contains(e.moduleId)),
          isEmpty,
        );
      }
    },
  );

  test(
    'schedule wire days use Monday-first order regardless of click order',
    () {
      const baseline = PersonalProfileSnapshot.signedOut();
      const window = PersonalProfileAvailabilityWindow(
        days: [0, 5, 1],
        startTime: '19:00',
        endTime: '22:00',
      );
      final groups = personalProfileEditGroups(
        baseline,
        const PersonalProfileEdit(
          callSign: '',
          about: '',
          avatarStyle: 0,
          wallpaperId: 'none',
          visibility: PersonalProfileVisibility.onlyMe,
          moduleLayout: [],
          schedule: PersonalProfileSchedule(
            timeZoneId: 'UTC',
            rhythm: PersonalProfileActivityRhythm.casual,
            windows: [window],
          ),
        ),
      );
      final windows = groups['schedule']!['availabilityWindows']! as List;
      expect(windows.single['days'], [1, 5, 0]);
      expect(window.days, [0, 5, 1]);
    },
  );
  final modules = List.generate(
    64,
    (index) => PersonalProfileModuleLayoutItem(
      moduleId: index == 0 ? 'favorite-ships' : 'favorite-ships-$index',
      size: PersonalProfileModuleSize.one,
      isVisible: false,
      position: -1,
      favoriteShipIds: [index.toRadixString(16).padLeft(32, '0')],
    ),
  );
  final displayed = PersonalProfileSnapshot.available(
    callSign: 'Existing',
    gameHandle: 'Synthetic',
    about: 'Visible introduction',
    avatarStyle: 2,
    wallpaperId: 'none',
    visibility: PersonalProfileVisibility.onlyMe,
    presenceIntent: PersonalProfilePresenceIntent.busy,
    affiliations: const [],
    availabilityWindows: const [
      PersonalProfileAvailabilityWindow(
        days: [2],
        startTime: '20:00',
        endTime: '21:00',
      ),
    ],
    timeZoneLabel: 'UTC',
    gameplayMinutes: 0,
    activityRhythm: PersonalProfileActivityRhythm.casual,
    roles: const [
      PersonalProfileTagValue(
        labelKey: '',
        displayLabel: 'Existing role',
        category: PersonalProfileTagCategory.command,
      ),
    ],
    participationInterests: const [],
    supportCapabilities: const [],
    shipWishlist: const [],
    favoriteShips: const [],
    hangarSummary: const PersonalProfileHangarSummary.empty(),
    moduleLayout: modules,
  );
  PersonalProfileEdit edit({
    String? about,
    List<PersonalProfileModuleLayoutItem>? layout,
    PersonalProfilePlayStyle? style,
    PersonalProfileSchedule? schedule,
  }) => PersonalProfileEdit(
    callSign: 'Changed through another authority',
    about: about ?? displayed.about,
    avatarStyle: displayed.avatarStyle,
    wallpaperId: displayed.wallpaperId,
    visibility: PersonalProfileVisibility.everyone,
    moduleLayout: layout ?? modules,
    playStyle: style,
    schedule: schedule,
  );

  test(
    'unchanged displayed page does not freeze layout or write identity/privacy',
    () {
      expect(personalProfileEditGroups(displayed, edit()), isEmpty);
      expect(personalProfileEditGroups(displayed, edit(about: '')), {
        'introduction': {'introduction': ''},
      });
    },
  );

  test('layout edits retain all hidden instance selections', () {
    final changed = [...modules];
    changed[63] = changed[63].copyWith(isVisible: true, position: 0);
    final groups = personalProfileEditGroups(displayed, edit(layout: changed));
    expect(groups.keys, ['layout']);
    final wire = groups['layout']!['modules']! as List;
    expect(wire, hasLength(64));
    for (var index = 0; index < wire.length; index++) {
      expect(wire[index]['favoriteShipIds'], modules[index].favoriteShipIds);
      expect(wire[index]['order'], index);
    }
    expect(wire.first['isVisible'], isFalse);
    expect(wire.last['isVisible'], isTrue);
    expect(modules.last.isVisible, isFalse);
  });

  test(
    'actual editor groups produce the cross-language synthetic fixture',
    () async {
      final source = PersonalProfilePresentation.fromProfile({
        'revision': 7,
        'avatarStyle': 2,
        'wallpaperId': 'none',
        'presentation': {
          'schemaVersion': 1,
          'sourceVersion': 'a' * 64,
          'origins': {
            for (final group in PersonalProfilePresentation.groups)
              group: 'default',
          },
        },
        'content': {
          'showOnlineTime': false,
          'onlineTimeStart': '19:00',
          'onlineTimeEnd': '22:00',
          'activityRhythm': '休闲',
          'introduction': '',
          'skilledRoles': [],
          'supportCapabilities': [],
          'participationInterests': [],
          'shipWishlist': [],
          'favoriteShipCodes': [],
          'modules': [],
          'availabilityTimeZoneId': null,
          'availabilityWindows': [],
        },
      })!;
      final changed = [...modules];
      changed[63] = changed[63].copyWith(isVisible: true, position: 0);
      final groups = personalProfileEditGroups(
        displayed,
        edit(
          about: '中文 — synthetic 👩‍🚀',
          layout: changed,
          schedule: const PersonalProfileSchedule(
            timeZoneId: 'UTC',
            rhythm: PersonalProfileActivityRhythm.casual,
            windows: [
              PersonalProfileAvailabilityWindow(
                days: [0, 5, 1],
                startTime: '19:00',
                endTime: '22:00',
              ),
            ],
          ),
        ),
      );
      final request = source.editRequest(groups)!;
      expect(request['editedGroups'], ['introduction', 'layout', 'schedule']);
      expect((request['content']! as Map)['modules'], hasLength(64));
      // Optional test artifact only; never reads account data or changes product files.
      final destination = Platform.environment['STARBRIDGE_PAGE_EDIT_OUTPUT'];
      if (destination != null) {
        await File(destination)
            .writeAsString(jsonEncode(request), encoding: utf8);
      }
    },
  );

  group('TODO 43 saved showcases', () {
    PersonalProfileSnapshot pageWith(
      List<Map<String, Object?>> showcases, {
      String? mainRole,
      List<PersonalProfileTagValue> roles = const [],
    }) => PersonalProfileSnapshot.available(
      presentation: PersonalProfilePresentation.fromProfile({
        'revision': 7,
        'avatarStyle': 2,
        'wallpaperId': 'none',
        'presentation': {
          'schemaVersion': 1,
          'sourceVersion': 'a' * 64,
          'origins': {
            for (final group in PersonalProfilePresentation.groups)
              group: 'custom',
          },
        },
        'content': {
          'introduction': '',
          'modules': [],
          'showcases': showcases,
          'skilledRoles': [?mainRole],
          'mainRole': ?mainRole,
          'availabilityTimeZoneId': null,
          'availabilityWindows': [],
        },
      })!,
      callSign: displayed.callSign,
      gameHandle: displayed.gameHandle,
      about: displayed.about,
      avatarStyle: displayed.avatarStyle,
      wallpaperId: displayed.wallpaperId,
      visibility: displayed.visibility,
      presenceIntent: displayed.presenceIntent,
      affiliations: const [],
      availabilityWindows: displayed.availabilityWindows,
      timeZoneLabel: displayed.timeZoneLabel,
      gameplayMinutes: 0,
      activityRhythm: displayed.activityRhythm,
      roles: roles,
      participationInterests: const [],
      supportCapabilities: const [],
      shipWishlist: const [],
      favoriteShips: const [],
      hangarSummary: const PersonalProfileHangarSummary.empty(),
      moduleLayout: modules,
    );
    PersonalProfileEdit picksOnly(PersonalProfileSnapshot page) =>
        PersonalProfileEdit(
          callSign: page.callSign,
          about: page.about,
          avatarStyle: page.avatarStyle,
          wallpaperId: page.wallpaperId,
          visibility: page.visibility,
          moduleLayout: modules,
          achievementShowcase: const ['first-flight'],
        );

    test('a picks-only layout write drops never-shown entries, keeping order '
        'and switches (R1)', () {
      const kept = [
        {'id': 'achievements', 'isVisible': true},
        {'id': 'favorite-ships', 'isVisible': false},
        {'id': 'trade-card', 'isVisible': false},
        {'id': 'favorite-ships-2', 'isVisible': true},
      ];
      final page = pageWith([
        kept[0],
        {'id': 'gameplay-time', 'isVisible': true},
        kept[1],
        {'id': 'organizations', 'isVisible': true},
        kept[2],
        {'id': 'favorite-ships-99', 'isVisible': true},
        kept[3],
      ]);
      final groups = personalProfileEditGroups(page, picksOnly(page));
      expect(groups['layout']!['achievementShowcase'], ['first-flight']);
      expect(groups['layout']!['showcases'], kept);
      final request = page.presentation!.editRequest(groups)!;
      expect((request['content']! as Map)['showcases'], kept);
    });

    test(
      'a full saved list of 64 shown entries is not grown or resent (R1)',
      () {
        final full = [
          for (final item in modules) {'id': item.moduleId, 'isVisible': false},
        ];
        expect(full, hasLength(64));
        final page = pageWith(full);
        final groups = personalProfileEditGroups(page, picksOnly(page));
        expect(groups['layout']!.containsKey('showcases'), isFalse);
        final request = page.presentation!.editRequest(groups)!;
        expect((request['content']! as Map)['showcases'], hasLength(64));
      },
    );

    test('a role list sent as ids carries a localized main role as its id '
        '(R1)', () {
      final page = pageWith(
        const [],
        mainRole: '驾驶员',
        roles: ProfileCollaboration.tags(['驾驶员'], 'roles')!,
      );
      final groups = personalProfileEditGroups(
        page,
        edit(style: const PersonalProfilePlayStyle(roles: ['pilot', 'gunner'])),
      );
      expect(groups['playStyle'], {
        'skilledRoles': ['pilot', 'gunner'],
        'mainRole': 'pilot',
      });
    });
  });

  test('explicit style and schedule clears stay within their own groups', () {
    final groups = personalProfileEditGroups(
      displayed,
      edit(
        style: const PersonalProfilePlayStyle(roles: []),
        schedule: const PersonalProfileSchedule(
          timeZoneId: '',
          rhythm: PersonalProfileActivityRhythm.casual,
          windows: [],
        ),
      ),
    );
    expect(groups.keys, ['playStyle', 'schedule']);
    expect(groups['playStyle'], {'skilledRoles': []});
    expect(groups['schedule'], {
      'showOnlineTime': false,
      'onlineTimeStart': '19:00',
      'onlineTimeEnd': '22:00',
      'availabilityTimeZoneId': null,
      'availabilityWindows': [],
      'activityRhythm': '休闲',
    });
  });
}

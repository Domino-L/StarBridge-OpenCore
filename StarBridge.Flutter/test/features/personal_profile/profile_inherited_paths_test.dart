import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile_rebase.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_edit_groups.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_owner_lock.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'local_personal_profile_test.dart' show shipA, shipB;
import 'profile_inherited_autosave_test.dart'
    show
        InheritedProfileHarness,
        favoriteModule,
        hangarModule,
        profileEdit,
        sentPicks,
        tagIds;

// The review of 12-22: ways an old value could still leave the device unseen.
void main() {
  group('automatic save', () {
    test('an old main role in another spelling is still an old one', () async {
      final h = InheritedProfileHarness()
        ..oldTags(roles: ['驾驶员'])
        ..connection.pageFields['mainRole'] = '驾驶员'
        ..localTags({
          'roles': ['pilot', 'gunner'],
        });
      await h.main.read();
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
    });

    test('local roles without the old main role are still saved', () async {
      final h = InheritedProfileHarness()
        ..oldTags(roles: ['驾驶员'])
        ..connection.pageFields['mainRole'] = '驾驶员'
        ..localTags({
          'roles': ['gunner'],
        });
      await h.main.read();
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(h.sent['skilledRoles'], ['gunner']);
      expect(h.sent['mainRole'], '');
    });

    test('old extra achievements do not follow a local main group', () async {
      final h = InheritedProfileHarness()
        ..connection.groupOrigins['layout'] = 'linkedLegacy'
        ..connection.pageFields['achievementShowcaseExtras'] = [
          ['old-achievement'],
        ]
        ..connection.content!['achievementShowcase'] = ['my-achievement'];
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test('an old showcase does not surface a ship hidden here', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          favoriteModule([shipB]),
        ])
        ..localLayout([
          favoriteModule(const []),
          {
            ...favoriteModule([shipB]),
            'id': 'favorite-ships-1',
            'isVisible': false,
            'position': -1,
          },
          hangarModule,
        ]);
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test(
      'an old arrangement without picks gives way to the local one',
      () async {
        final h = InheritedProfileHarness()
          ..oldLayout([hangarModule])
          ..localLayout([
            favoriteModule([shipA]),
          ]);
        await h.main.read();
        expect(h.connection.writtenGroups, [
          ['layout'],
        ]);
        expect(sentPicks(h.sent), [shipA]);
      },
    );

    test('a page that caught up meanwhile shows no pending hint', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
        });
      h.connection
        ..groupOrigins['introduction'] = 'linkedLegacy'
        ..content!['introduction'] = 'Written here'
        ..afterWrite = () =>
            h.connection.pageFields['participationInterests'] = ['mining'];
      final read = await h.main.read();
      expect(h.connection.writtenGroups, [
        ['introduction'],
      ]);
      expect(read.local?.autoImportPending, isFalse);
      await h.main.save(profileEdit(read));
      expect(h.connection.writes, hasLength(1));
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
    });
  });

  group('saving what is on screen', () {
    test('old modules stay while a local achievement waits', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([hangarModule])
        ..connection.content!['achievementShowcase'] = ['my-achievement'];
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      expect(shown.local?.autoImportPending, isTrue);
      expect(shown.showcaseData.achievementShowcase, ['my-achievement']);
      bool visible(PersonalProfileSnapshot page) => page.moduleLayout.any(
        (item) => item.moduleId == 'hangar-summary' && item.isVisible,
      );
      expect(visible(shown), isTrue);
      await h.main.save(profileEdit(shown));
      expect(h.connection.writtenGroups, [
        ['layout'],
      ]);
      expect(visible(await h.main.read()), isTrue);
    });

    test('a list shown empty is saved empty', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
          'support': <String>[],
        });
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      final support = tagIds(shown.supportCapabilities, 'support');
      await h.main.save(profileEdit(shown));
      expect(support, isEmpty);
      expect(h.sent['supportCapabilities'], support);
      expect(h.sent['participationInterests'], ['mining']);
    });

    test('a single old fourth ship in a hidden showcase is cleared', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          {...favoriteModule(const []), 'isVisible': false, 'position': -1},
          hangarModule,
        ])
        ..connection.pageFields.addAll({
          'mainRole': '',
          'favoriteShowcaseExtra': [shipA],
        });
      final shown = await h.main.read();
      await h.main.save(
        profileEdit(shown, layout: _hide(shown, 'hangar-summary')),
      );
      expect(h.connection.writtenGroups, [
        ['layout'],
      ]);
      expect(h.sent['favoriteShowcaseExtra'], isEmpty);
    });

    test('a visible fourth ship is kept', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([favoriteModule(const []), hangarModule])
        ..connection.pageFields['favoriteShowcaseExtras'] = {
          'favorite-ships': shipA,
        };
      final shown = await h.main.read();
      await h.main.save(
        profileEdit(shown, layout: _hide(shown, 'hangar-summary')),
      );
      expect(h.sent['favoriteShowcaseExtras'], {'favorite-ships': shipA});
    });

    test('undoing a saved change does not bring hidden ships back', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          {
            ...favoriteModule([shipB]),
            'isVisible': false,
            'position': -1,
          },
          hangarModule,
        ]);
      final shown = await h.main.read();
      final draft = _Draft(h, shown);
      expect(
        await draft.save(
          profileEdit(shown, layout: _hide(shown, 'hangar-summary')),
        ),
        PersonalProfileActionOutcome.completed,
      );
      expect(
        await draft.save(profileEdit(shown)),
        PersonalProfileActionOutcome.completed,
      );
      expect(h.connection.writes, hasLength(2));
      expect(sentPicks(h.sent), isEmpty);
      // The same draft again has nothing left to send.
      expect(draft.pending(profileEdit(shown)), isEmpty);
    });

    test('a conflict confirms the tags on screen, not newer ones', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
        });
      final shown = await h.main.read();
      h.connection
        ..pageFields['supportCapabilities'] = ['supply']
        ..pageRevision += 1;
      final first = await h.main.save(profileEdit(shown));
      expect(first.failureKey, 'profile.error.confirmConflictingGroups');
      expect(h.connection.writes, isEmpty);
      final second = await h.main.save(profileEdit(shown));
      expect(second.outcome, PersonalProfileActionOutcome.completed);
      expect(h.sent['supportCapabilities'], ['medical']);
      expect(h.sent['participationInterests'], ['mining']);
    });

    test(
      'an achievement another device added is not confirmed unseen',
      () async {
        final h = InheritedProfileHarness()
          ..oldLayout([
            favoriteModule([shipB]),
            hangarModule,
          ]);
        final shown = await h.main.read();
        final edit = profileEdit(shown, layout: _hide(shown, 'hangar-summary'));
        h.connection
          ..pageFields.addAll({
            'achievementShowcase': ['newer'],
            'achievementShowcaseExtras': [
              ['newer-extra'],
            ],
          })
          ..pageRevision += 1;
        final first = await h.main.save(edit);
        expect(first.failureKey, 'profile.error.confirmConflictingGroups');
        final second = await h.main.save(edit);
        expect(second.outcome, PersonalProfileActionOutcome.completed);
        expect(h.sent.toString(), isNot(contains('newer')));
        expect(sentPicks(h.sent), [shipB]);
      },
    );

    test('a group that became the old page meanwhile is not saved', () async {
      final h = InheritedProfileHarness()
        ..connection.pageFields.addAll({
          'skilledRoles': <String>[],
          'participationInterests': ['pve'],
          'supportCapabilities': <String>[],
        })
        ..connection.modules = [
          {
            ...favoriteModule([shipA]),
            'isVisible': false,
            'position': -1,
            'order': 0,
          },
          {...hangarModule, 'order': 1},
        ];
      for (final group in ['playStyle', 'layout']) {
        final shown = await h.main.read();
        h.connection
          ..groupOrigins[group] = 'linkedLegacy'
          ..pageRevision += 1;
        final result = await h.main.save(
          group == 'layout'
              ? profileEdit(shown, layout: _hide(shown, 'hangar-summary'))
              : profileEdit(
                  shown,
                  playStyle: const PersonalProfilePlayStyle(
                    interests: ['mining'],
                  ),
                ),
        );
        expect(result.failureKey, 'profile.error.refreshBeforeSave');
        expect(result.requiresReload, isTrue);
        expect(h.connection.writes, isEmpty, reason: group);
        h.connection.groupOrigins.remove(group);
      }
    });

    test('a server that changed what it can hold needs a new read', () async {
      const each = <String, Object?>{
        'favoriteShowcaseExtras': <String, String>{},
      };
      const single = <String, Object?>{'favoriteShowcaseExtra': <String>[]};
      const role = <String, Object?>{'mainRole': ''};
      for (final (before, after) in [
        ({...role, ...single}, {...role, ...each}),
        ({...role, ...each}, {...role, ...single}),
        ({...role, ...each}, const <String, Object?>{}),
      ]) {
        final h = InheritedProfileHarness()
          ..oldLayout([
            favoriteModule([shipB]),
            hangarModule,
          ])
          ..connection.pageFields.addAll(before);
        final shown = await h.main.read();
        h.connection
          ..pageFields.removeWhere((field, _) => before.containsKey(field))
          ..pageFields.addAll(after)
          ..pageRevision += 1;
        final result = await h.main.save(
          profileEdit(shown, layout: _hide(shown, 'hangar-summary')),
        );
        expect(result.failureKey, 'profile.error.refreshBeforeSave');
        expect(h.connection.writes, isEmpty, reason: '$after');
      }
    });

    test('a server that lost the main role needs a new read', () async {
      final h = InheritedProfileHarness()
        ..oldTags(roles: ['pilot'], support: ['medical'])
        ..connection.pageFields['mainRole'] = 'pilot';
      final shown = await h.main.read();
      h.connection
        ..pageFields.remove('mainRole')
        ..pageRevision += 1;
      final result = await h.main.save(
        profileEdit(
          shown,
          playStyle: const PersonalProfilePlayStyle(support: ['supply']),
        ),
      );
      expect(result.failureKey, 'profile.error.refreshBeforeSave');
      expect(h.connection.writes, isEmpty);
    });

    test('hidden old achievements stay out next to an own one', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([hangarModule])
        ..connection.showcases = [
          {'id': 'hangar-summary', 'isVisible': true},
          {'id': 'achievements', 'isVisible': true},
          {'id': 'achievements-2', 'isVisible': false},
        ]
        ..connection.pageFields['achievementShowcaseExtras'] = [
          ['shared', 'unseen'],
        ]
        ..connection.content!['achievementShowcase'] = ['shared'];
      final shown = await h.main.read();
      expect(shown.local?.autoImportPending, isTrue);
      await h.main.save(profileEdit(shown));
      expect(h.connection.writtenGroups, [
        ['layout'],
      ]);
      expect(h.sent['achievementShowcase'], ['shared']);
      expect(h.sent.toString(), isNot(contains('unseen')));
    });

    test('own choices in a hidden showcase are kept', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([favoriteModule(const []), hangarModule])
        ..connection.pageFields.addAll({
          'mainRole': '',
          'favoriteShowcaseExtra': [shipA],
          'achievementShowcase': ['shared'],
        })
        ..connection.content!['achievementShowcase'] = ['shared']
        ..localLayout([
          favoriteModule(const []),
          {
            ...favoriteModule([shipA]),
            'id': 'favorite-ships-1',
            'isVisible': false,
            'position': -1,
          },
          hangarModule,
        ]);
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      await h.main.save(
        profileEdit(shown, layout: _hide(shown, 'hangar-summary')),
      );
      final sent = {
        for (final module in (h.sent['modules'] as List).cast<Map>())
          module['id']: module['favoriteShipIds'],
      };
      expect(sent['favorite-ships-1'], [shipA]);
      expect(sent['favorite-ships'], isEmpty);
      expect(h.sent['favoriteShowcaseExtra'], isEmpty);
      expect(h.sent['achievementShowcase'], ['shared']);
      // What the page holds now is what an own fresh read shows.
      final again = await h.main.read();
      final kept = again.moduleLayout.singleWhere(
        (item) => item.moduleId == 'favorite-ships-1',
      );
      expect(kept.favoriteShipIds, [shipA]);
      expect(kept.isVisible, isFalse);
    });

    test('a full old layout can still be saved', () async {
      final ids = [
        'favorite-ships',
        for (var index = 1; index < 64; index++) 'favorite-ships-$index',
      ];
      final h = InheritedProfileHarness()
        ..oldLayout([
          for (final id in ids)
            {
              ...favoriteModule(const []),
              'id': id,
              'isVisible': false,
              'position': -1,
            },
        ])
        // The other list holds switches of its own, and is within its limit.
        ..connection.showcases = [
          {'id': 'trade-card', 'isVisible': false},
          {'id': 'achievements', 'isVisible': true},
        ];
      final shown = await h.main.read();
      final result = await h.main.save(
        profileEdit(shown, achievementShowcase: ['my-achievement']),
      );
      expect(result.outcome, PersonalProfileActionOutcome.completed);
      expect(h.sent['achievementShowcase'], ['my-achievement']);
      expect(
        (h.sent['modules'] as List).map((module) => (module as Map)['id']),
        containsAll(ids),
      );
      expect(
        h.sent['showcases'],
        containsAll([
          {'id': 'trade-card', 'isVisible': false},
          {'id': 'achievements', 'isVisible': true},
        ]),
      );
    });

    test('the main role follows the spelling that is kept', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..connection.pageFields['mainRole'] = ''
        ..localTags({
          'roles': ['Own role', 'own role'],
        }, mainRole: 'own role');
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      await h.main.save(
        profileEdit(
          shown,
          playStyle: const PersonalProfilePlayStyle(support: ['supply']),
        ),
      );
      expect(h.sent['skilledRoles'], ['Own role']);
      expect(h.sent['mainRole'], 'Own role');
    });

    test('an odd local tag does not block the save', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..localTags({
          'interests': ['mining', ' own words ', 'OWN WORDS'],
        });
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      await h.main.save(
        profileEdit(
          shown,
          playStyle: const PersonalProfilePlayStyle(support: ['supply']),
        ),
      );
      expect(h.sent['participationInterests'], ['mining', 'own words']);
      expect(h.sent['supportCapabilities'], ['supply']);
    });

    test('taking back a saved call sign does not confirm the tags', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..localTags({
          'interests': ['mining'],
        });
      h.session.acceptHostCapabilities([
        'personalProfile.presentation.write.v1',
        'account.callSign',
      ]);
      h.connection.callSign = h.connection.pageName;
      final shown = await h.main.read();
      // The name goes through, the local file does not: the editor stays open.
      h.connection
        ..revision += 1
        ..pendingLocalReadErrors.add('profile_local.read_failed');
      final first = await h.main.save(profileEdit(shown, callSign: 'Renamed'));
      expect(first.failureKey, 'profile.error.retryLocalDraft');
      expect(h.connection.callSign, 'Renamed');
      // Taken back, and the local file fails once more.
      h.connection.pendingLocalReadErrors.add('profile_local.read_failed');
      final second = await h.main.save(profileEdit(shown));
      expect(second.failureKey, 'profile.error.retryLocalDraft');
      expect(h.connection.callSign, shown.callSign);
      final third = await h.main.save(profileEdit(shown));
      expect(third.outcome, PersonalProfileActionOutcome.completed);
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
    });
  });
}

List<PersonalProfileModuleLayoutItem> _hide(
  PersonalProfileSnapshot shown,
  String id,
) => PersonalProfileLayout.normalize([
  for (final item in shown.moduleLayout)
    item.moduleId == id ? item.copyWith(isVisible: false) : item,
]);

/// One open editor whose page save went through while the local one did not.
final class _Draft {
  _Draft(InheritedProfileHarness h, this._shown)
    : _remote = BridgePersonalProfileAdapter(h.session),
      _baseline = VersionedProfileEditBaseline.of(_shown)! {
    addTearDown(_remote.close);
  }

  final PersonalProfileSnapshot _shown;
  final BridgePersonalProfileAdapter _remote;
  final VersionedProfileEditBaseline _baseline;

  Map<String, Map<String, Object?>> pending(PersonalProfileEdit edit) =>
      _baseline.pendingGroups(edit, personalProfileEditGroups(_shown, edit));

  Future<PersonalProfileActionOutcome> save(PersonalProfileEdit edit) async =>
      (await _baseline.save(
        owner: PersonalProfileOwnerLock(
          const BridgeAccountContext(
            environment: 'test',
            authority: 'issuer',
            subject: 'owner',
          ),
          7,
        ),
        writer: _remote,
        readLatest: _remote.read,
        current: () => true,
        sameOwner: () => true,
        groups: pending(edit),
      )).outcome;
}

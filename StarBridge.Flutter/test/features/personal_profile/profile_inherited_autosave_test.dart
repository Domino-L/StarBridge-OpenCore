import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_collaboration.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_layout.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import 'local_personal_profile_test.dart' show SavedHangar, shipA, shipB;
import 'personal_profile_auto_import_bridge_fixture.dart';

// A group read from the linked old page is shown to its owner only. Saving the
// group makes all of it the owner's public page, so an automatic save must not
// carry values the owner never changed.
void main() {
  group('automatic save of a group from the old page', () {
    test('old support tags keep the whole group on this device', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
        });
      final read = await h.main.read();
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
      expect(read.local?.autoImportPending, isTrue);
      // Nothing disappears for the owner.
      expect(tagIds(read.participationInterests, 'interests'), ['mining']);
      expect(tagIds(read.supportCapabilities, 'support'), ['medical']);
    });

    test('an old main role alone also keeps the group here', () async {
      final h = InheritedProfileHarness()
        ..oldTags(interests: ['pve'])
        ..connection.pageFields['mainRole'] = 'pilot'
        ..localTags({
          'interests': ['mining'],
        });
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test('old roles are not sent along with a local main role', () async {
      final h = InheritedProfileHarness()
        ..oldTags(roles: ['pilot', 'gunner'])
        ..connection.pageFields['mainRole'] = 'pilot'
        ..localTags(const {}, mainRole: 'gunner');
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test('a group with every old value replaced is still saved', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
          'support': ['supply'],
        });
      final read = await h.main.read();
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(h.sent['participationInterests'], ['mining']);
      expect(h.sent['supportCapabilities'], ['supply']);
      expect(read.local?.autoImportPending, isFalse);
    });

    test('an old field the owner cleared does not hold the group', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
          'support': <String>[],
        });
      h.connection.content!['fieldStates'] = {'support': true};
      await h.main.read();
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(h.sent['supportCapabilities'], isEmpty);
    });

    test('a page that never had old data saves as before', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..connection.groupOrigins['playStyle'] = 'default'
        ..localTags({
          'interests': ['mining'],
        });
      await h.main.read();
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
    });

    test('a held group does not stop the introduction', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..localTags({
          'interests': ['mining'],
        });
      h.connection
        ..groupOrigins['introduction'] = 'linkedLegacy'
        ..content!['introduction'] = 'Written here';
      final read = await h.main.read();
      expect(h.connection.writtenGroups, [
        ['introduction'],
      ]);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
      expect(read.local?.autoImportPending, isTrue);
      expect(tagIds(read.participationInterests, 'interests'), ['mining']);
    });

    test('old ships do not fill a local showcase without picks', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          favoriteModule([shipB]),
        ])
        // Unlike the default page, so that it counts as an own layout.
        ..localLayout([
          favoriteModule(const []),
          {...hangarModule, 'span': 2},
        ]);
      await h.main.read();
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['layout'], 'linkedLegacy');
    });

    test('old achievements keep a changed layout here', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          favoriteModule([shipB]),
        ])
        ..connection.pageFields['achievementShowcase'] = ['old-achievement']
        ..localLayout([
          favoriteModule([shipA]),
          hangarModule,
        ]);
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test('any old ship keeps a layout chosen here', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          favoriteModule([shipB]),
        ])
        ..localLayout([
          favoriteModule([shipA]),
          hangarModule,
        ]);
      await h.main.read();
      expect(h.connection.writes, isEmpty);
    });

    test('an old time zone is not sent with local activity times', () async {
      for (final zone in [null, 'Asia/Tokyo']) {
        final h = InheritedProfileHarness();
        h.connection
          ..groupOrigins['schedule'] = 'linkedLegacy'
          ..pageFields.addAll({
            'showOnlineTime': false,
            'onlineTimeStart': '19:00',
            'onlineTimeEnd': '22:00',
            'activityRhythm': '休闲',
            'availabilityTimeZoneId': 'Europe/Berlin',
            'availabilityWindows': <Object?>[],
          })
          ..content!['schedule'] = {
            'timeZoneId': ?zone,
            'rhythm': 'regular',
            'windows': <Object?>[],
          };
        await h.main.read();
        expect(
          h.connection.writtenGroups,
          zone == null
              ? isEmpty
              : [
                  ['schedule'],
                ],
        );
      }
    });
  });

  group('saving from the editor', () {
    test('changing one tag saves the group as it was shown', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'], roles: ['pilot'])
        ..localTags({
          'interests': ['mining'],
          'roles': ['gunner'],
        });
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      final result = await h.main.save(
        profileEdit(
          shown,
          playStyle: const PersonalProfilePlayStyle(
            interests: ['mining', 'salvage'],
          ),
        ),
      );
      expect(result.outcome, PersonalProfileActionOutcome.completed);
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(h.sent['participationInterests'], ['mining', 'salvage']);
      expect(h.sent['skilledRoles'], ['gunner']);
      expect(h.sent['supportCapabilities'], ['medical']);
      final read = await h.main.read();
      expect(tagIds(read.roles, 'roles'), ['gunner']);
      expect(read.local?.autoImportPending, isFalse);
      expect(h.connection.writes, hasLength(1));
    });

    test('changing only the introduction leaves the old tags out', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..localTags({
          'interests': ['mining'],
        });
      final shown = await h.main.read();
      await h.main.save(profileEdit(shown, about: 'New words'));
      expect(h.connection.writtenGroups, [
        ['introduction'],
      ]);
      final read = await h.main.read();
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
      expect(read.local?.autoImportPending, isTrue);
      expect(tagIds(read.participationInterests, 'interests'), ['mining']);
    });

    test('saving without a change confirms what was shown', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
        });
      final shown = await h.main.read();
      expect(shown.local?.autoImportPending, isTrue);
      final result = await h.main.save(profileEdit(shown));
      expect(result.outcome, PersonalProfileActionOutcome.completed);
      expect(h.connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(h.sent['participationInterests'], ['mining']);
      expect(h.sent['supportCapabilities'], ['medical']);
      final read = await h.main.read();
      expect(read.local?.autoImportPending, isFalse);
      expect(tagIds(read.participationInterests, 'interests'), ['mining']);
      expect(tagIds(read.supportCapabilities, 'support'), ['medical']);
      expect(h.connection.writes, hasLength(1));
    });

    test('changing who can see the page does not confirm it', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'])
        ..localTags({
          'interests': ['mining'],
        });
      final shown = await h.main.read();
      expect(shown.visibility, isNot(PersonalProfileVisibility.onlyMe));
      await h.main.save(
        profileEdit(shown, visibility: PersonalProfileVisibility.onlyMe),
      );
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
    });

    test('a page with nothing left here shows no pending hint', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve']);
      final shown = await h.main.read();
      expect(shown.local?.autoImportPending, isFalse);
      await h.main.save(profileEdit(shown));
      expect(h.connection.writes, isEmpty);
      expect(h.connection.groupOrigins['playStyle'], 'linkedLegacy');
    });

    test('ships in a hidden old showcase are not saved', () async {
      for (final showsIt in [false, true]) {
        final h = InheritedProfileHarness()
          ..oldLayout([
            {
              ...favoriteModule([shipB]),
              'isVisible': false,
            },
            hangarModule,
          ])
          ..connection.pageFields['favoriteShowcaseExtras'] = {
            'favorite-ships': shipA,
          };
        final shown = await h.main.read();
        final next = showsIt
            ? PersonalProfileLayout.show(
                shown.moduleLayout,
                'favorite-ships',
              ).layout
            : [
                for (final item in shown.moduleLayout)
                  item.moduleId == 'hangar-summary'
                      ? item.copyWith(isVisible: false)
                      : item,
              ];
        await h.main.save(profileEdit(shown, layout: next));
        expect(h.connection.writtenGroups, [
          ['layout'],
        ]);
        expect(sentPicks(h.sent), showsIt ? [shipB] : isEmpty);
        if (!showsIt) {
          expect(h.sent['favoriteShowcaseExtras'], isEmpty);
          expect(
            h.sent.toString(),
            allOf(isNot(contains(shipA)), isNot(contains(shipB))),
          );
        }
      }
    });

    test('going back to an old tag saves that tag', () async {
      final h = InheritedProfileHarness()
        ..oldTags(support: ['medical'], interests: ['pve'])
        ..localTags({
          'interests': ['mining'],
        });
      final shown = await h.main.read();
      await h.main.save(
        profileEdit(
          shown,
          playStyle: const PersonalProfilePlayStyle(interests: ['pve']),
        ),
      );
      expect(h.sent['participationInterests'], ['pve']);
    });

    test('changing the layout saves the one on screen', () async {
      final h = InheritedProfileHarness()
        ..oldLayout([
          favoriteModule([shipB]),
        ])
        ..connection.pageFields['achievementShowcase'] = ['old-achievement']
        ..localLayout([
          favoriteModule([shipA]),
        ]);
      final shown = await h.main.read();
      expect(h.connection.writes, isEmpty);
      final next = PersonalProfileLayout.show(
        shown.moduleLayout,
        'hangar-summary',
      );
      await h.main.save(profileEdit(shown, layout: next.layout));
      expect(h.connection.writtenGroups, [
        ['layout'],
      ]);
      expect(sentPicks(h.sent), [shipA]);
      expect(
        (h.sent['modules'] as List).cast<Map>().singleWhere(
          (module) => module['id'] == 'hangar-summary',
        )['isVisible'],
        isTrue,
      );
    });
  });
}

List<String> tagIds(List<PersonalProfileTagValue> tags, String group) =>
    ProfileCollaboration.ids(tags, group);

List<Object?> sentPicks(Map content) => [
  for (final module in (content['modules'] as List).cast<Map>())
    ...module['favoriteShipIds'] as List? ?? const [],
];

Map<String, Object?> favoriteModule(List<String> picks) => {
  'id': 'favorite-ships',
  'span': 3,
  'isVisible': true,
  'position': 0,
  'favoriteShipIds': picks,
};

const hangarModule = <String, Object?>{
  'id': 'hangar-summary',
  'span': 3,
  'isVisible': true,
  'position': 3,
};

PersonalProfileEdit profileEdit(
  PersonalProfileSnapshot shown, {
  String? about,
  PersonalProfilePlayStyle? playStyle,
  List<PersonalProfileModuleLayoutItem>? layout,
  PersonalProfileVisibility? visibility,
  String? callSign,
  List<String>? achievementShowcase,
}) => PersonalProfileEdit(
  callSign: callSign ?? shown.callSign,
  about: about ?? shown.about,
  avatarStyle: shown.avatarStyle,
  wallpaperId: shown.wallpaperId,
  visibility: visibility ?? shown.visibility,
  moduleLayout: layout ?? shown.moduleLayout,
  playStyle: playStyle,
  achievementShowcase: achievementShowcase,
);

class InheritedProfileHarness {
  InheritedProfileHarness() {
    connection.eligibleGroup = null;
    session = BridgeClientSession(connection: connection, sessionGeneration: 7);
    session.acceptHostCapabilities(['personalProfile.presentation.write.v1']);
    main = BridgeLocalPersonalProfile(
      session,
      remote: BridgePersonalProfileAdapter(session),
      hangar: SavedHangar.new,
    );
    addTearDown(() async {
      await main.close();
      await session.close();
    });
  }

  final connection = AutoImportPageConnection();
  late final BridgeClientSession session;
  late final BridgeLocalPersonalProfile main;

  Map get sent => connection.writes.last.payload['content'] as Map;

  void oldTags({
    List<String> roles = const [],
    List<String> interests = const [],
    List<String> support = const [],
  }) {
    connection
      ..groupOrigins['playStyle'] = 'linkedLegacy'
      ..pageFields.addAll({
        'skilledRoles': roles,
        'participationInterests': interests,
        'supportCapabilities': support,
      });
  }

  void localTags(Map<String, Object?> style, {String? mainRole}) {
    connection.content!.addAll({'playStyle': style, 'mainRole': ?mainRole});
  }

  void oldLayout(List<Map<String, Object?>> modules) {
    connection
      ..groupOrigins['layout'] = 'linkedLegacy'
      ..modules = [
        for (final (index, module) in modules.indexed)
          {...module, 'order': index},
      ];
  }

  void localLayout(List<Map<String, Object?>> modules) {
    // The Host keeps the flat list equal to what the modules hold.
    connection.content!.addAll({
      'modules': modules,
      'favoriteShipIds': [
        for (final module in modules)
          ...module['favoriteShipIds'] as List? ?? const [],
      ],
    });
  }
}

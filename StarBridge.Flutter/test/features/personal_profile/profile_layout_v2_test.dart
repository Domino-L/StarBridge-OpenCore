import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart'
    show parsePersonalProfileSnapshot;
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_collaboration.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_main_role.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_public_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';

import 'local_personal_profile_test.dart' show Harness;
import 'profile_polish_regression_test.dart' show app;

const skilledRoles = {
  'id': 'skilled-roles',
  'span': 2,
  'isVisible': true,
  'position': 10,
};
const tradeCard = {'id': 'trade-card', 'isVisible': false};
const _facts = PersonalProfilePublicFacts(
  reputation: 128,
  completedTrades: 31,
  sellOrders: 5,
  buyOrders: 3,
  lastOnlineDay: '2026-11-08',
  siteRegisteredDay: '2025-03-12',
  gameRegisteredDay: '2018-11-03',
);

Finder key(String value) => find.byKey(Key(value));

class _ProfilePort implements PersonalProfilePort {
  _ProfilePort(this.snapshot);

  final PersonalProfileSnapshot snapshot;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<PersonalProfileSnapshot> read() async => snapshot;

  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) =>
      throw UnsupportedError('read-only fixture');

  @override
  Future<void> close() async {}
}

Future<PersonalProfileSnapshot> _snapshot({
  bool visible = true,
  bool empty = false,
  bool restricted = false,
}) async {
  final adapter = InMemoryPersonalProfileAdapter.forReview(signedIn: true);
  final base = await adapter.read();
  await adapter.close();
  final roles = ProfileCollaboration.tags(['pilot', 'gunner'], 'roles')!;
  return PersonalProfileSnapshot.available(
    callSign: 'Synthetic profile',
    gameHandle: '',
    about: '',
    avatarStyle: 0,
    wallpaperId: 'none',
    visibility: PersonalProfileVisibility.everyone,
    presenceIntent: base.presenceIntent,
    affiliations: const [],
    availabilityWindows: const [],
    timeZoneLabel: '',
    gameplayMinutes: 7200,
    activityRhythm: empty
        ? PersonalProfileActivityRhythm.casual
        : PersonalProfileActivityRhythm.regular,
    roles: empty ? const [] : ProfileMainRole.mark(roles, 'gunner'),
    participationInterests: empty
        ? const []
        : ProfileCollaboration.tags(['pve'], 'interests')!,
    supportCapabilities: empty
        ? const []
        : ProfileCollaboration.tags(['pilot', 'medic'], 'support')!,
    shipWishlist: const [],
    favoriteShips: base.favoriteShips,
    hangarSummary: base.hangarSummary,
    moduleLayout: [
      ...base.moduleLayout.where(
        (item) =>
            item.moduleId != 'skilled-roles' && item.moduleId != 'trade-card',
      ),
      PersonalProfileModuleLayoutItem(
        moduleId: 'skilled-roles',
        size: PersonalProfileModuleSize.two,
        isVisible: visible,
        position: visible ? 10 : -1,
      ),
      const PersonalProfileModuleLayoutItem(
        moduleId: 'trade-card',
        size: PersonalProfileModuleSize.three,
        isVisible: true,
        position: 12,
      ),
    ],
    restricted: restricted,
    publicTradeWindow: const PersonalProfilePublicTradeWindow(
      days: [true, false, true, false, false, false, false],
      start: '19:30',
      end: '23:00',
    ),
    publicFacts: _facts,
    accountFacts: restricted
        ? const PersonalProfilePublicFacts(reputation: 999)
        : _facts,
  );
}

PersonalProfileSnapshot _hkVisitorWithCasualRhythm() =>
    parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': false,
      'profile': {
        'visibility': 'public',
        'identity': {'callSign': 'Synthetic visitor', 'gameHandle': ''},
        'content': {
          'activityRhythm': '休闲',
          'modules': [skilledRoles],
        },
      },
    });

void _size(WidgetTester tester, {double width = 1440}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1600);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mount(
  WidgetTester tester,
  PersonalProfilePort port, {
  bool visitor = false,
  Locale locale = const Locale('zh', 'CN'),
}) async {
  final module = createPersonalProfileModule(port);
  addTearDown(module.dispose);
  await tester.runAsync(module.initialize);
  await tester.pumpWidget(
    app(
      PersonalProfilePage(module: module, isVisitor: visitor),
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String name) async {
  final control = key(name);
  await tester.ensureVisible(control);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

Harness _savedProfile({
  List<Map<String, Object?>>? modules,
  List<Map<String, Object?>>? showcases,
}) {
  final harness = Harness();
  harness.connection
    ..revision = 1
    ..operation = '0' * 32
    ..content = {
      'callSign': 'Synthetic',
      'introduction': '',
      'avatarStyle': 0,
      'wallpaperId': 'none',
      'preserveEmptyFields': true,
      'favoriteShipIds': <String>[],
      'modules':
          modules ??
          [
            {
              'id': 'hangar-summary',
              'span': 3,
              'isVisible': true,
              'position': 0,
            },
            {
              'id': 'favorite-ships',
              'span': 3,
              'isVisible': true,
              'position': 3,
            },
            skilledRoles,
          ],
      'showcases':
          showcases ??
          [
            {'id': 'hangar-summary', 'isVisible': true},
            tradeCard,
            {'id': 'favorite-ships', 'isVisible': true},
            {'id': 'skilled-roles', 'isVisible': true},
          ],
      'schedule': {
        'timeZoneId': 'UTC',
        'rhythm': 'casual',
        'windows': [
          {
            'days': [1, 3],
            'startTime': '19:00',
            'endTime': '22:00',
          },
        ],
      },
    };
  return harness;
}

/// R1 P1-1: visible modules never share a cell.
void _expectNoOverlap(Object? modules) {
  final taken = <int>{};
  for (final module in (modules as List).whereType<Map>()) {
    if (module['isVisible'] != true) continue;
    for (var cell = 0; cell < (module['span'] as int); cell++) {
      expect(
        taken.add((module['position'] as int) + cell),
        isTrue,
        reason: '$modules',
      );
    }
  }
}

Map _entry(Map<String, Object?> content, String field, String id) =>
    (content[field] as List).whereType<Map>().singleWhere(
      (entry) => entry['id'] == id,
    );

void main() {
  for (final width in [1440.0, 800.0]) {
    testWidgets('profile sections keep their rail order at width $width', (
      tester,
    ) async {
      _size(tester, width: width);
      await _mount(tester, _ProfilePort(await _snapshot()), visitor: true);
      final rail = key('profile-side-rail');
      final grid = key('profile-module-grid');
      final sections = [
        'profile-showcase-gameplay',
        'profile-rail-status',
        'profile-rail-trade',
        'profile-rail-play-style',
        'profile-rail-organizations',
        'profile-rail-stats',
      ];
      for (final section in sections) {
        expect(
          find.descendant(of: rail, matching: key(section)),
          findsOneWidget,
        );
      }
      for (var i = 1; i < sections.length; i++) {
        expect(
          tester.getTopLeft(key(sections[i])).dy,
          greaterThan(tester.getTopLeft(key(sections[i - 1])).dy),
        );
      }
      if (width < 860) {
        expect(
          tester.getTopLeft(rail).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(grid).dy),
        );
      } else {
        expect(
          tester.getTopLeft(rail).dx,
          greaterThan(tester.getTopRight(grid).dx),
        );
      }
      expect(key('profile-module-skilled-roles'), findsNothing);
      expect(key('profile-module-trade-card'), findsNothing);
      expect(
        find.descendant(
          of: key('profile-identity-header'),
          matching: find.text('主岗位'),
        ),
        findsNothing,
      );
      expect(key('profile-play-style-main-role'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'trading groups known values, public window and account dates once',
    (tester) async {
      _size(tester);
      await _mount(tester, _ProfilePort(await _snapshot()), visitor: true);
      final trade = key('profile-rail-trade');
      for (final value in [
        '交易',
        '来自 SCM',
        '128',
        'SCM 信誉',
        '已成交',
        '31',
        '出售订单',
        '5',
        '求购订单',
        '3',
        '交易日与时段',
        '始终公开',
        '19:30–23:00',
        'SCM 注册',
        '2025 年 3 月 12 日',
        '游戏注册',
        '2018 年 11 月 3 日',
      ]) {
        expect(
          find.descendant(of: trade, matching: find.text(value)),
          findsOneWidget,
          reason: value,
        );
      }
      for (final label in ['SCM 信誉', '已成交', '出售订单', '求购订单']) {
        expect(find.text(label), findsOneWidget);
        expect(
          find.descendant(
            of: key('profile-rail-stats'),
            matching: find.text(label),
          ),
          findsNothing,
        );
      }
      final strip = key('profile-trade-strip');
      expect(
        find.descendant(of: strip, matching: find.text('一')),
        findsOneWidget,
      );
      expect(
        tester.getBottomLeft(key('profile-trade-summary')).dy,
        lessThan(tester.getTopLeft(strip).dy),
      );
      expect(
        tester.getBottomLeft(strip).dy,
        lessThan(tester.getTopLeft(find.text('账号资料')).dy),
      );
    },
  );

  for (final (name, visitor, visible, empty, restricted, expected, hint) in [
    ('owner visible', false, true, false, false, true, false),
    ('owner hidden', false, false, false, false, false, false),
    ('owner empty', false, true, true, false, true, true),
    ('visitor visible', true, true, false, false, true, false),
    ('visitor hidden', true, false, false, false, false, false),
    ('visitor empty', true, true, true, false, false, false),
    ('restricted visitor', true, true, false, true, false, false),
  ]) {
    testWidgets('Play style visibility: $name', (tester) async {
      _size(tester);
      await _mount(
        tester,
        _ProfilePort(
          await _snapshot(
            visible: visible,
            empty: empty,
            restricted: restricted,
          ),
        ),
        visitor: visitor,
      );
      expect(
        key('profile-rail-play-style'),
        expected ? findsOneWidget : findsNothing,
      );
      expect(
        key('profile-play-style-empty-hint'),
        hint ? findsOneWidget : findsNothing,
      );
      if (restricted) {
        expect(find.text('19:30–23:00'), findsOneWidget);
        expect(key('profile-trade-summary'), findsOneWidget);
        expect(key('profile-visitor-account-facts'), findsOneWidget);
      }
    });
  }

  testWidgets('restricted visitors see one copy of available public facts', (
    tester,
  ) async {
    _size(tester);
    await _mount(
      tester,
      _ProfilePort(await _snapshot(restricted: true)),
      visitor: true,
    );
    final trade = key('profile-rail-trade');
    for (final part in [
      'profile-trade-summary',
      'profile-trade-strip',
      'profile-visitor-account-facts',
    ]) {
      expect(find.descendant(of: trade, matching: key(part)), findsOneWidget);
    }
    for (final value in [
      'SCM 信誉',
      '128',
      '已成交',
      '31',
      '出售订单',
      '求购订单',
      '始终公开',
      '19:30–23:00',
      'SCM 注册',
      '游戏注册',
    ]) {
      expect(
        find.descendant(of: trade, matching: find.text(value)),
        findsOneWidget,
      );
      expect(find.text(value), findsOneWidget, reason: value);
    }
    expect(find.text('999'), findsNothing);
    expect(
      tester.getBottomLeft(key('profile-trade-summary')).dy,
      lessThan(tester.getTopLeft(key('profile-trade-strip')).dy),
    );
    expect(
      tester.getBottomLeft(key('profile-trade-strip')).dy,
      lessThan(tester.getTopLeft(key('profile-visitor-account-facts')).dy),
    );
  });

  testWidgets('an HK visitor sees the explicitly selected casual rhythm', (
    tester,
  ) async {
    _size(tester);
    final snapshot = _hkVisitorWithCasualRhythm();
    expect(snapshot.hasActivityRhythm, isTrue);
    await _mount(tester, _ProfilePort(snapshot), visitor: true);
    final playStyle = key('profile-rail-play-style');
    for (final text in ['活动节奏', '休闲']) {
      expect(
        find.descendant(of: playStyle, matching: find.text(text)),
        findsOneWidget,
      );
    }
  });

  test(
    'the menu profile preserves an explicit casual rhythm across a round trip',
    () {
      final encoded = MenuProfileView.encode(_hkVisitorWithCasualRhythm());
      final roundTrip = MenuProfileView.parse(encoded).snapshot!;
      expect(roundTrip.activityRhythm, PersonalProfileActivityRhythm.casual);
      expect(roundTrip.hasActivityRhythm, isTrue);

      final legacy = MenuProfileView.parse(
        {...encoded}..remove('hasActivityRhythm'),
      ).snapshot!;
      expect(legacy.activityRhythm, PersonalProfileActivityRhythm.casual);
      expect(legacy.hasActivityRhythm, isFalse);
    },
  );

  for (final (locale, trade, playStyle) in const [
    (Locale('zh', 'CN'), '交易', '游戏偏好'),
    (Locale('zh', 'TW'), '交易', '遊戲偏好'),
    (Locale('en', 'US'), 'Trading', 'Play style'),
  ]) {
    testWidgets('new titles in $locale', (tester) async {
      _size(tester);
      await _mount(
        tester,
        _ProfilePort(await _snapshot()),
        visitor: true,
        locale: locale,
      );
      expect(
        find.descendant(
          of: key('profile-rail-trade'),
          matching: find.text(trade),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('profile-rail-play-style'),
          matching: find.text(playStyle),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('reordering a showcase preserves legacy layout entries', (
    tester,
  ) async {
    _size(tester);
    final harness = _savedProfile();
    addTearDown(harness.close);
    await _mount(tester, harness.port);
    await _tap(tester, 'profile-edit');
    await _tap(tester, 'profile-module-up-favorite-ships');
    await _tap(tester, 'profile-save');
    final saved = harness.connection.content!;
    expect(_entry(saved, 'modules', 'favorite-ships')['position'], 0);
    expect(_entry(saved, 'modules', 'skilled-roles'), skilledRoles);
    expect(_entry(saved, 'showcases', 'trade-card'), tradeCard);
    expect(
      (saved['showcases'] as List).indexOf(
        _entry(saved, 'showcases', 'trade-card'),
      ),
      1,
    );
  });

  testWidgets('the editor switch is a draft until saved', (tester) async {
    _size(tester);
    final harness = _savedProfile();
    addTearDown(harness.close);
    await _mount(tester, harness.port);
    bool value() => tester
        .widget<StarBridgeSwitch>(
          find
              .ancestor(
                of: key('profile-play-style-visible'),
                matching: find.byType(StarBridgeSwitch),
              )
              .first,
        )
        .value;
    await _tap(tester, 'profile-edit');
    expect(value(), isTrue);
    await _tap(tester, 'profile-play-style-visible');
    expect(value(), isFalse);
    expect(key('profile-roles-editor'), findsOneWidget);
    expect(key('profile-rail-play-style'), findsOneWidget);
    expect(
      _entry(harness.connection.content!, 'modules', 'skilled-roles'),
      skilledRoles,
    );
    await _tap(tester, 'profile-edit-cancel');
    await _tap(tester, 'profile-edit');
    expect(value(), isTrue);
    await _tap(tester, 'profile-play-style-visible');
    await _tap(tester, 'profile-save');
    final saved = harness.connection.content!;
    expect(_entry(saved, 'modules', 'skilled-roles'), {
      ...skilledRoles,
      'isVisible': false,
    });
    expect(_entry(saved, 'showcases', 'trade-card'), tradeCard);
    expect(key('profile-rail-play-style'), findsNothing);
  });

  group('R1 storage', () {
    test('a kept skilled-roles entry moves off a taken position', () {
      final kept = PersonalProfileShowcases.preserveSideRailEntry(
        [
          {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 9},
          {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 3},
          {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 6},
        ],
        [
          {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 0},
          {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 3},
          {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 6},
        ],
        modules: true,
      );
      _expectNoOverlap(kept);
      // Its own cell is taken by the hangar, so the editor's cell is used.
      expect(
        kept.singleWhere((e) => e['id'] == 'skilled-roles')['position'],
        6,
      );
      final crowded = PersonalProfileShowcases.preserveSideRailEntry(
        [
          {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 0},
          {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 3},
          {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 0},
        ],
        [
          {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 3},
        ],
        modules: true,
      );
      _expectNoOverlap(crowded);
      expect(
        crowded.singleWhere((e) => e['id'] == 'skilled-roles')['position'],
        6,
        reason: 'neither cell is free, so it goes after everything else',
      );
    });

    test('the switch alone is recognized and changes only its bit', () {
      PersonalProfileModuleLayoutItem item(
        String id,
        int position, {
        bool visible = true,
        PersonalProfileModuleSize size = PersonalProfileModuleSize.three,
      }) => PersonalProfileModuleLayoutItem(
        moduleId: id,
        size: size,
        isVisible: visible,
        position: position,
      );
      final before = [
        item('hangar-summary', 0),
        item('skilled-roles', 3, size: PersonalProfileModuleSize.two),
      ];
      final off = [
        item('hangar-summary', 0),
        item(
          'skilled-roles',
          3,
          visible: false,
          size: PersonalProfileModuleSize.two,
        ),
      ];
      expect(PersonalProfileShowcases.skilledRolesToggle(before, off), isFalse);
      expect(PersonalProfileShowcases.skilledRolesToggle(off, before), isTrue);
      expect(
        PersonalProfileShowcases.skilledRolesToggle(before, [
          item('hangar-summary', 6),
          off.last,
        ]),
        isNull,
        reason: 'another module moved too',
      );
      expect(
        PersonalProfileShowcases.skilledRolesToggle(before, before),
        isNull,
      );

      final stored = [
        {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 3},
        {'id': 'skilled-roles', 'span': 2, 'isVisible': false, 'position': 3},
      ];
      final showcases = [
        {'id': 'skilled-roles', 'isVisible': false},
        tradeCard,
        {'id': 'hangar-summary', 'isVisible': true},
      ];
      final on = PersonalProfileShowcases.toggleSkilledRoles(
        stored,
        showcases,
        visible: true,
      )!;
      expect(on.modules.first, stored.first);
      _expectNoOverlap(on.modules);
      expect(on.showcases, [
        {'id': 'skilled-roles', 'isVisible': true},
        tradeCard,
        {'id': 'hangar-summary', 'isVisible': true},
      ]);
      expect(
        PersonalProfileShowcases.toggleSkilledRoles(stored, [
          tradeCard,
        ], visible: true)!.showcases,
        isNull,
        reason: 'a list without the entry is not rewritten',
      );
    });

    test('legacy spans and full grids never hang or leave 0..191', () {
      bool legal(Object? position) =>
          position is int && position >= -1 && position <= 191;
      // A span the grid cannot hold: no endless search, no visible write.
      final wide = PersonalProfileShowcases.preserveSideRailEntry(
        [
          {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 0},
          {'id': 'skilled-roles', 'span': 4, 'isVisible': true, 'position': 0},
        ],
        [
          {'id': 'skilled-roles', 'span': 4, 'isVisible': true, 'position': 0},
        ],
        modules: true,
      );
      final kept = wide.singleWhere((e) => e['id'] == 'skilled-roles');
      expect(kept['isVisible'], isFalse);
      expect(kept['position'], -1);
      expect(
        PersonalProfileShowcases.toggleSkilledRoles(
          [
            {
              'id': 'skilled-roles',
              'span': 4,
              'isVisible': false,
              'position': -1,
            },
          ],
          null,
          visible: true,
        ),
        isNull,
        reason: 'an invalid span takes the ordinary path',
      );
      expect(
        PersonalProfileShowcases.toggleSkilledRoles(
          [
            {
              'id': 'favorite-ships',
              'span': 4,
              'isVisible': true,
              'position': 0,
            },
            {
              'id': 'skilled-roles',
              'span': 2,
              'isVisible': false,
              'position': -1,
            },
          ],
          null,
          visible: true,
        ),
        isNull,
      );
      // R2 example: the last row is taken and so is the editor's cell, so
      // the search goes back to the first free place instead of 192.
      final last = PersonalProfileShowcases.toggleSkilledRoles(
        [
          {
            'id': 'favorite-ships',
            'span': 3,
            'isVisible': true,
            'position': 189,
          },
          {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 6},
          {
            'id': 'skilled-roles',
            'span': 2,
            'isVisible': false,
            'position': 189,
          },
        ],
        null,
        visible: true,
        fallbackPosition: 6,
      )!;
      _expectNoOverlap(last.modules);
      for (final module in last.modules) {
        expect(legal(module['position']), isTrue, reason: '$module');
      }
      expect(
        last.modules.singleWhere((e) => e['id'] == 'skilled-roles')['position'],
        0,
      );
    });

    test('a stored layout that already overlaps is not kept as it is', () {
      expect(
        PersonalProfileShowcases.toggleSkilledRoles(
          [
            {
              'id': 'favorite-ships',
              'span': 3,
              'isVisible': true,
              'position': 0,
            },
            {
              'id': 'hangar-summary',
              'span': 3,
              'isVisible': true,
              'position': 0,
            },
            {
              'id': 'skilled-roles',
              'span': 2,
              'isVisible': true,
              'position': 3,
            },
          ],
          null,
          visible: false,
        ),
        isNull,
        reason: 'the ordinary path lays the page out again',
      );
    });

    testWidgets('switching off and on again restores the stored layout', (
      tester,
    ) async {
      _size(tester);
      final harness = _savedProfile();
      addTearDown(harness.close);
      final modules = jsonEncode(harness.connection.content!['modules']);
      final showcases = jsonEncode(harness.connection.content!['showcases']);
      await _mount(tester, harness.port);
      await _tap(tester, 'profile-edit');
      await _tap(tester, 'profile-play-style-visible');
      await _tap(tester, 'profile-save');
      final off = harness.connection.content!;
      expect(_entry(off, 'modules', 'skilled-roles')['isVisible'], isFalse);
      expect(_entry(off, 'showcases', 'skilled-roles')['isVisible'], isFalse);
      expect((off['showcases'] as List).map((e) => (e as Map)['id']).toList(), [
        'hangar-summary',
        'trade-card',
        'favorite-ships',
        'skilled-roles',
      ], reason: 'the switch keeps the stored showcase order');
      await _tap(tester, 'profile-edit');
      await _tap(tester, 'profile-play-style-visible');
      await _tap(tester, 'profile-save');
      final on = harness.connection.content!;
      expect(jsonEncode(on['modules']), modules);
      expect(jsonEncode(on['showcases']), showcases);
    });

    testWidgets('an introduction-only save writes no layout', (tester) async {
      _size(tester);
      final harness = _savedProfile();
      addTearDown(harness.close);
      final modules = jsonEncode(harness.connection.content!['modules']);
      final showcases = jsonEncode(harness.connection.content!['showcases']);
      await _mount(tester, harness.port);
      await _tap(tester, 'profile-edit');
      await tester.enterText(key('profile-about-field'), 'New introduction');
      await _tap(tester, 'profile-save');
      final saved = harness.connection.content!;
      expect(saved['introduction'], 'New introduction');
      expect(jsonEncode(saved['modules']), modules);
      expect(jsonEncode(saved['showcases']), showcases);
    });

    testWidgets('reordering around a taken legacy position never overlaps', (
      tester,
    ) async {
      _size(tester);
      final harness = _savedProfile(
        modules: [
          {'id': 'favorite-ships', 'span': 3, 'isVisible': true, 'position': 0},
          {'id': 'skilled-roles', 'span': 2, 'isVisible': true, 'position': 3},
          {'id': 'hangar-summary', 'span': 3, 'isVisible': true, 'position': 6},
        ],
        showcases: [
          {'id': 'trade-card', 'isVisible': true},
          {'id': 'favorite-ships', 'isVisible': true},
          {'id': 'skilled-roles', 'isVisible': true},
          {'id': 'hangar-summary', 'isVisible': true},
        ],
      );
      addTearDown(harness.close);
      await _mount(tester, harness.port);
      await _tap(tester, 'profile-edit');
      await _tap(tester, 'profile-module-up-hangar-summary');
      await _tap(tester, 'profile-save');
      final saved = harness.connection.content!;
      _expectNoOverlap(saved['modules']);
      expect(
        _entry(saved, 'modules', 'hangar-summary')['position'] as int,
        lessThan(_entry(saved, 'modules', 'favorite-ships')['position'] as int),
      );
    });
  });

  testWidgets('activity rhythm alone saves through the schedule', (
    tester,
  ) async {
    _size(tester);
    final harness = _savedProfile();
    addTearDown(harness.close);
    await _mount(tester, harness.port);
    await _tap(tester, 'profile-edit');
    final rhythm = key('profile-schedule-rhythm-trigger');
    expect(rhythm, findsOneWidget);
    expect(
      tester.getTopLeft(rhythm).dy,
      greaterThan(tester.getTopLeft(key('profile-interests-editor')).dy),
    );
    expect(
      tester.getTopLeft(rhythm).dy,
      lessThan(tester.getTopLeft(key('profile-schedule-editor')).dy),
    );
    await _tap(tester, 'profile-schedule-rhythm-trigger');
    final regular = find.byKey(
      const ValueKey<Object>((
        'profile-schedule-rhythm',
        PersonalProfileActivityRhythm.regular,
      )),
    );
    await tester.tap(regular);
    await tester.pumpAndSettle();
    await _tap(tester, 'profile-save');
    expect(harness.connection.content!['schedule'], {
      'timeZoneId': 'UTC',
      'rhythm': 'regular',
      'windows': [
        {
          'days': [1, 3],
          'startTime': '19:00',
          'endTime': '22:00',
        },
      ],
    });
    expect(key('profile-editor-panel'), findsNothing);
  });
}

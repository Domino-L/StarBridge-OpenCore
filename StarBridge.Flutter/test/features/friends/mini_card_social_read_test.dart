import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';

import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';

import 'social_layout_test.dart' show app, loadFonts;

PersonalProfileSnapshot _snapshot({
  bool restricted = false,
  bool masked = false,
  bool editable = false,
  bool? reveal,
}) => PersonalProfileSnapshot.available(
  callSign: 'Peer',
  gameHandle: 'Profile_Handle',
  about: '',
  avatarStyle: 0,
  wallpaperId: reveal == null ? 'formation-flight' : 'w55',
  visibility: PersonalProfileVisibility.everyone,
  presenceIntent: PersonalProfilePresenceIntent.none,
  affiliations: const [],
  availabilityWindows: const [],
  timeZoneLabel: '',
  gameplayMinutes: null,
  activityRhythm: PersonalProfileActivityRhythm.casual,
  roles: const [],
  participationInterests: const [],
  supportCapabilities: const [],
  shipWishlist: const [],
  favoriteShips: reveal == null
      ? const []
      : const [
          PersonalProfileShipSummary(
            identity: PersonalProfileShipIdentity(
              runtimeId: 'ship',
              englishName: 'Test ship',
              simplifiedChineseName: '测试船',
              traditionalChineseName: '測試船',
            ),
            manufacturer: '',
            imageAsset: '',
            roleKey: '',
            crewLabel: '',
            sizeKey: '',
            valueLabel: '',
          ),
        ],
  hangarSummary: const PersonalProfileHangarSummary.empty(),
  moduleLayout: reveal == null
      ? const []
      : [
          for (final id in ['favorite-ships', 'achievements'])
            PersonalProfileModuleLayoutItem(
              moduleId: id,
              size: PersonalProfileModuleSize.three,
              // The achievement showcase is independent of progress.
              isVisible: id == 'achievements' ? !reveal : reveal,
              position: 0,
            ),
        ],
  showcaseData: reveal == null
      ? PersonalProfileShowcaseData.none
      : PersonalProfileShowcaseData(
          saluteVisible: reveal,
          achievementProgressVisible: reveal,
          salute: (count: 12, thisWeek: 2, salutedToday: false),
          achievementProgress: const [
            (groupId: 'journey', earned: 1, total: 4),
          ],
        ),
  allowEditing: editable,
  restricted: restricted,
  nameMasked: masked,
);

FriendRow _row({
  String relationship = 'none',
  String id = '',
  String? presence,
}) => FriendRow(
  'Peer',
  id,
  relationship,
  DateTime.utc(2026),
  targetRef: 'c' * 32,
  chatTargetRef: 'd' * 32,
  actions: const ['send', 'accept', 'reject', 'cancel'],
  shared: {'presence': ?presence},
);

class _Port implements UserInteractionPort {
  final changes = StreamController<void>.broadcast();
  final reads = <String>[];
  FriendRow? row = _row();
  PersonalProfileSnapshot snapshot = _snapshot();
  Completer<PersonalProfileSnapshot>? held;
  bool failProfile = false;
  int writes = 0;
  @override
  Stream<void> get invalidations => changes.stream;
  @override
  Future<FriendRow?> social(UserTarget target) async {
    reads.add('social');
    if (target.source == 'officialFleet' || target.source == 'market') {
      throw StateError('This Host source rejects social discovery');
    }
    return row;
  }

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async {
    reads.add('profile');
    if (failProfile) throw StateError('Synthetic failure');
    return held?.future ?? snapshot;
  }

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    writes++;
    return const FriendCommandResult('rejected');
  }

  @override
  Future<void> close() => changes.close();
}

const _target = UserTarget('friend', 'a-public-test-reference');

Future<void> _mount(
  WidgetTester t,
  _Port port, {
  UserTarget target = _target,
  String? presence,
  bool excluded = true,
  bool nameLink = false,
  List<AvatarMenuAction> actions = const [],
  VoidCallback? onViewProfile,
}) async {
  addTearDown(port.close);
  await t.pumpWidget(
    app(
      UserInteractionScope(
        port: port,
        navigation: UserPageNavigation()..open = (_, _, _) async {},
        child: Builder(
          builder: (context) => Center(
            child: UserAvatarMenu(
              name: 'Peer',
              target: target,
              listPresenceKey: presence,
              includeSocialActions: !excluded,
              onViewProfile: onViewProfile,
              actions: actions,
              child: nameLink
                  ? const Text('Peer')
                  : const SizedBox(width: 48, height: 48),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t) async {
  await t.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
  await t.pumpAndSettle();
}

ProfileCardHeader _header(WidgetTester t) =>
    t.widget<ProfileCardHeader>(find.byType(ProfileCardHeader));
String _wallpaper(WidgetTester t) => t
    .widget<PersonalProfileWallpaperBackdrop>(
      find.byType(PersonalProfileWallpaperBackdrop),
    )
    .wallpaperId;

void _expectPresence(WidgetTester t, String? key) {
  expect(_header(t).presenceKey, key);
  expect(
    _header(t).status,
    key == null
        ? null
        : AppStrings.of(t.element(find.byType(ProfileCardHeader))).text(key),
  );
}

void _noSocialActions(WidgetTester t) {
  final strings = AppStrings.of(t.element(find.byType(ProfileCardHeader)));
  expect(find.text(strings.text('avatar.sendMessage')), findsNothing);
  expect(
    find.byKey(const ValueKey<Object>('avatar-send-message')),
    findsNothing,
  );
  for (final action in ['send', 'accept', 'reject', 'cancel']) {
    expect(find.text(strings.text('friends.action.$action')), findsNothing);
    expect(
      find.byKey(ValueKey<Object>(('avatar-social', action))),
      findsNothing,
    );
  }
}

void main() {
  setUpAll(loadFonts);
  for (final reveal in [true, false]) {
    testWidgets('name hover waits 500 ms and respects visible rows: $reveal', (
      tester,
    ) async {
      final port = _Port()..snapshot = _snapshot(reveal: reveal);
      await _mount(tester, port, nameLink: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Peer')));
      await tester.pump(const Duration(milliseconds: 499));
      expect(find.byType(ProfileCardHeader), findsNothing);
      expect(port.reads, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileCardHeader), findsOneWidget);
      expect(port.reads, ['social', 'profile']);
      expect(
        tester
            .widget<WallpaperPickerThumbnail>(
              find.byType(WallpaperPickerThumbnail),
            )
            .id,
        'w55',
      );
      for (final key in ['flagship', 'progress', 'saluteCount']) {
        expect(
          find.byKey(ValueKey('profile-mini-$key')),
          reveal ? findsOneWidget : findsNothing,
        );
      }
      if (reveal) {
        expect(find.text('1 / 4 · 25%'), findsOneWidget);
        final art = tester.getRect(find.byType(WallpaperPickerThumbnail));
        final row = tester.getRect(
          find.byKey(const ValueKey('profile-mini-flagship')),
        );
        expect(art.bottom, lessThan(row.top));
      }
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(find.byType(ProfileCardHeader), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  test('friend list maps invisible to offline before forwarding', () {
    expect(
      friendSharedConversationPresence(
        _row(relationship: 'friend', presence: 'Invisible'),
      ),
      'offline',
    );
  });

  testWidgets(
    'excluded card reads wallpaper ID and status but no social actions',
    (t) async {
      final port = _Port()..row = _row(id: 'Social_Handle');
      await _mount(t, port, presence: 'presence.away');
      expect(port.reads, isEmpty);
      await _open(t);
      expect(port.reads, ['social', 'profile']);
      expect(_wallpaper(t), 'formation-flight');
      expect(_header(t).handle, 'Social_Handle');
      _expectPresence(t, 'presence.away');
      _noSocialActions(t);
      expect(port.writes, 0);
    },
  );

  testWidgets('excluded card keeps the actions its caller supplies', (t) async {
    await _mount(
      t,
      _Port(),
      actions: [AvatarMenuAction('Caller action', () {})],
    );
    await _open(t);
    expect(find.text('Caller action'), findsOneWidget);
  });

  for (final source in ['officialFleet', 'market']) {
    for (final excluded in [false, true]) {
      testWidgets(
        '$source excluded=$excluded reads profile directly without failure',
        (t) async {
          final port = _Port();
          await _mount(
            t,
            port,
            target: UserTarget(source, 'test-reference'),
            excluded: excluded,
            presence: 'presence.online',
          );
          await _open(t);
          expect(port.reads, ['profile']);
          expect(_wallpaper(t), 'formation-flight');
          expect(_header(t).handle, 'Profile_Handle');
          _expectPresence(t, 'presence.online');
          expect(
            find.byKey(const ValueKey<Object>('avatar-retry')),
            findsNothing,
          );
          final strings = AppStrings.of(
            t.element(find.byType(ProfileCardHeader)),
          );
          expect(find.text(strings.text('avatar.socialFailed')), findsNothing);
          _noSocialActions(t);
        },
      );
    }
  }

  for (final mode in [
    'restricted',
    'notVisible',
    'unavailable',
    'editable',
    'failed',
  ]) {
    testWidgets('$mode snapshot keeps default wallpaper and no profile ID', (
      t,
    ) async {
      final port = _Port()
        ..snapshot = switch (mode) {
          'restricted' => _snapshot(restricted: true),
          'notVisible' => const PersonalProfileSnapshot.unavailable(
            failureKey: 'profile.visitor.notVisible',
          ),
          'unavailable' => const PersonalProfileSnapshot.unavailable(),
          'editable' => _snapshot(editable: true),
          _ => _snapshot(),
        }
        ..failProfile = mode == 'failed';
      await _mount(t, port);
      await _open(t);
      expect(_wallpaper(t), PersonalProfileWallpaperCatalog.pageDefaultId);
      expect(_header(t).handle, '');
      expect(port.reads, ['social', 'profile']);
      if (mode == 'restricted' || mode == 'notVisible') {
        final view = find.byKey(const ValueKey<Object>('avatar-view-profile'));
        expect(t.widget<MenuItemButton>(view).onPressed, isNull);
      }
    });
  }

  for (final query in ['', 'List_Handle']) {
    for (final masked in [false, true]) {
      testWidgets(
        'hidden name masked=$masked preserves only list ID "$query"',
        (t) async {
          final port = _Port()
            ..row = _row(id: 'Must_Not_Leak')
            ..snapshot = _snapshot(restricted: !masked, masked: masked);
          await _mount(
            t,
            port,
            target: UserTarget('friend', 'test', query: query),
          );
          await _open(t);
          expect(_header(t).handle, query);
        },
      );
    }
  }

  for (final (socialId, query, expected) in [
    ('Social_Handle', 'List_Handle', 'Social_Handle'),
    ('', 'List_Handle', 'List_Handle'),
    ('', '', 'Profile_Handle'),
  ]) {
    testWidgets('ID precedence social="$socialId" list="$query"', (t) async {
      final port = _Port()..row = _row(id: socialId);
      await _mount(t, port, target: UserTarget('friend', 'test', query: query));
      await _open(t);
      expect(_header(t).handle, expected);
    });
  }

  for (final (relationship, shared, list, expected) in [
    ('none', 'InGame', 'presence.away', 'presence.away'),
    ('none', 'InGame', null, null),
    ('none', null, 'presence.invisible', 'presence.offline'),
    ('friend', 'Invisible', 'presence.online', 'presence.offline'),
    ('friend', 'InGame', 'presence.away', 'presence.inGame'),
    ('friend', null, 'presence.online', 'presence.online'),
  ]) {
    testWidgets('presence $relationship shared=$shared list=$list', (t) async {
      final port = _Port()
        ..row = _row(relationship: relationship, presence: shared);
      await _mount(t, port, presence: list);
      await _open(t);
      _expectPresence(t, expected);
    });
  }

  testWidgets(
    'friend with no shared or list presence has no dot and relation fallback',
    (t) async {
      final port = _Port()..row = _row(relationship: 'friend');
      await _mount(t, port);
      await _open(t);
      expect(_header(t).presenceKey, isNull);
      final strings = AppStrings.of(t.element(find.byType(ProfileCardHeader)));
      expect(_header(t).status, strings.text('friends.friends'));
    },
  );

  testWidgets('build hover and primary click admit no mini card reads', (
    t,
  ) async {
    final port = _Port();
    var opened = 0;
    await _mount(t, port, onViewProfile: () => opened++);
    expect(port.reads, isEmpty);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(find.byType(UserAvatarMenu)));
    await t.pump(const Duration(seconds: 1));
    expect(port.reads, isEmpty);
    await t.tap(find.byType(UserAvatarMenu));
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(port.reads, isEmpty);
    await mouse.removePointer();
    await _open(t);
    expect(port.reads, ['social', 'profile']);
  });

  for (final relation in ['blocked', 'self']) {
    testWidgets('$relation social verdict reads no visitor profile', (t) async {
      final port = _Port()..row = _row(relationship: relation);
      await _mount(t, port);
      await _open(t);
      expect(port.reads, ['social']);
      expect(_wallpaper(t), PersonalProfileWallpaperCatalog.pageDefaultId);
    });
  }

  testWidgets('unlisted ID waits for the visitor verdict', (t) async {
    final held = Completer<PersonalProfileSnapshot>();
    final port = _Port()
      ..row = _row(id: 'Not_Yet_Cleared')
      ..held = held;
    await _mount(t, port);
    await _open(t);
    expect(_header(t).handle, '');
    held.complete(_snapshot(masked: true));
    await t.pumpAndSettle();
    expect(_header(t).handle, '');
  });

  testWidgets('blocked person shows no unlisted ID and no list presence', (
    t,
  ) async {
    final port = _Port()..row = _row(relationship: 'blocked', id: 'Blocked_Id');
    await _mount(t, port, presence: 'presence.online');
    await _open(t);
    expect(_header(t).handle, '');
    expect(port.reads, ['social']);
    expect(_header(t).presenceKey, isNull);
    final strings = AppStrings.of(t.element(find.byType(ProfileCardHeader)));
    expect(_header(t).status, strings.text('friends.blocked'));
  });

  testWidgets('closed restricted card leaves the primary click working', (
    t,
  ) async {
    final port = _Port()..snapshot = _snapshot(restricted: true);
    var opened = 0;
    await _mount(t, port, onViewProfile: () => opened++);
    await _open(t);
    t.widget<RawMenuAnchor>(find.byType(RawMenuAnchor)).controller.close();
    await t.pumpAndSettle();
    final reads = port.reads.length;
    await t.tap(find.byType(UserAvatarMenu));
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(port.reads.length, reads);
  });

  testWidgets('profile timeout keeps default and ignores late completion', (
    t,
  ) async {
    final held = Completer<PersonalProfileSnapshot>();
    final port = _Port()..held = held;
    await _mount(t, port);
    await _open(t);
    await t.pump(const Duration(seconds: 6));
    held.complete(_snapshot());
    await t.pumpAndSettle();
    expect(_wallpaper(t), PersonalProfileWallpaperCatalog.pageDefaultId);
    expect(_header(t).handle, '');
  });

  testWidgets('closing menu prevents late wallpaper or ID reuse', (t) async {
    final held = Completer<PersonalProfileSnapshot>();
    final port = _Port()..held = held;
    await _mount(t, port);
    await _open(t);
    t.widget<RawMenuAnchor>(find.byType(RawMenuAnchor)).controller.close();
    await t.pumpAndSettle();
    held.complete(_snapshot());
    await t.pumpAndSettle();
    port.snapshot = const PersonalProfileSnapshot.unavailable();
    port.held = null;
    await _open(t);
    expect(_wallpaper(t), PersonalProfileWallpaperCatalog.pageDefaultId);
    expect(_header(t).handle, '');
  });
}

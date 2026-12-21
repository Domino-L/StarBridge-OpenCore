import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_entry.dart';
import 'package:starbridge_flutter/features/common/organization_member_copy.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_views.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_section.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_read_failure.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/shared/embedded_avatar.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

const _image =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
final _reference = 'a' * 64;
const _query = OfficialFleetMemberDirectoryQuery(sourceRef: 'officialFleet:7');

Map<String, Object?> _row(String? state) => {
  'memberRef': _reference,
  'callsign': state == 'starBridge' ? 'StarBridge pilot' : 'SCM pilot',
  'avatarUrl': null,
  'officialRankName': 'Member',
  'officialRankValue': null,
  'presence': 'unknown',
  'starBridgeConnected': state == 'starBridge' ? true : null,
  'identityState': ?state,
  if (state == 'starBridge') ...{
    'avatarImageData': _image,
    'profileTargetRef': _reference,
  },
};

OfficialFleetMemberDirectorySnapshot _snapshot(
  Map<String, Object?> row, [
  OfficialFleetMemberDirectoryQuery query = _query,
]) => parseOfficialFleetMembers({
  'schemaVersion': 1,
  'sourceRef': query.sourceRef,
  'search': query.search,
  'filter': 'all',
  'pageNumber': query.pageNumber,
  'pageSize': query.pageSize,
  'totalCount': 1,
  'totalPages': 1,
  'coverage': 'scmRegisteredMembers',
  'onlineCount': null,
  'inGameCount': null,
  'members': [row],
}, query);

void main() {
  setUpAll(loadFonts);
  for (final (presence, expected) in const [
    (OfficialFleetMemberPresence.online, 'presence.online'),
    (OfficialFleetMemberPresence.inGame, 'presence.inGame'),
    (OfficialFleetMemberPresence.away, 'presence.away'),
    (OfficialFleetMemberPresence.invisible, 'presence.offline'),
    (OfficialFleetMemberPresence.unknown, null),
  ]) {
    testWidgets('member mini card uses public list presence $presence', (
      tester,
    ) async {
      final member = _snapshot(_row('starBridge')).members.single
          .withPresence(presence);
      Future<void> mount(OfficialFleetMember value) async {
        await tester.pumpWidget(
          app(
            SizedBox(
              width: 320,
              child: OfficialFleetMemberRow(
                member: value,
                wide: false,
                onOpen: () {},
                sourceRef: _query.sourceRef,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount(member);
      expect(
        tester
            .widget<UserAvatarMenu>(find.byType(UserAvatarMenu))
            .listPresenceKey,
        expected,
      );
      await mount(member.withoutExpiredRuntime());
      expect(
        tester
            .widget<UserAvatarMenu>(find.byType(UserAvatarMenu))
            .listPresenceKey,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  test(
    'visible linkage, unlinked SCM and restricted identities remain distinct',
    () {
      final linked = _snapshot(_row('starBridge')).members.single;
      expect(linked.identityState, OfficialFleetMemberIdentityState.starBridge);
      expect(linked.callsign, 'StarBridge pilot');
      expect(linked.avatarImageData, _image);
      expect(linked.avatarUrl, isNull);
      expect(linked.profileTargetRef, _reference);
      expect(linked.starBridgeConnected, isTrue);
      expect(linked.presence, OfficialFleetMemberPresence.unknown);
      for (final state in [null, 'scm', 'restricted']) {
        final member = _snapshot(_row(state)).members.single;
        expect(member.profileTargetRef, isNull);
        expect(member.avatarImageData, isNull);
        expect(member.starBridgeConnected, isNull);
        // 调度 11-30: profile visibility gates page modules only, not identity
        expect(member.callsign, 'SCM pilot');
        expect(member.identityState?.name, state);
      }
    },
  );

  for (final patch in <Map<String, Object?>>[
    {'starBridgeConnected': null},
    {'starBridgeConnected': 'true'},
    {'profileTargetRef': null},
    {'profileTargetRef': 'b' * 64},
    {'profileTargetRef': 'a' * 32},
    {'avatarUrl': 'https://example.invalid/avatar.png'},
    {'avatarImageData': ''},
    {'avatarImageData': 'data:image/png;base64,invalid'},
    {'avatarImageData': 'data:image/svg+xml;base64,PHN2Zy8+'},
    {'avatarImageData': 'x' * 4097},
    {'identityState': null},
    {'identityState': 'unknown'},
  ]) {
    test(
      'linked identity rejects conflicting or malformed fields ${patch.map((key, value) => MapEntry(key, value is String && value.length > 200 ? '${value.length} characters' : value))}',
      () {
        expect(
          () => _snapshot({..._row('starBridge'), ...patch}),
          throwsA(isA<BridgeFormatException>()),
        );
      },
    );
  }
  for (final state in [null, 'scm', 'restricted']) {
    for (final patch in <Map<String, Object?>>[
      {'starBridgeConnected': true},
      {'starBridgeConnected': false},
      {'profileTargetRef': _reference},
      {'avatarImageData': _image},
    ]) {
      // 调度 11-30: profile visibility gates page modules only, not identity.
      // A callsign-moderated (restricted) member keeps its permitted avatar.
      if (state == 'restricted' && patch.containsKey('avatarImageData')) {
        continue;
      }
      test('$state cannot claim linked identity with $patch', () {
        expect(
          () => _snapshot({..._row(state), ...patch}),
          throwsA(isA<BridgeFormatException>()),
        );
      });
    }
  }
  test('moderated callsign retains the avatar when available', () {
    // 调度 11-30: profile visibility gates page modules only, not identity
    expect(
      _snapshot({
        ..._row('restricted'),
        'avatarUrl': 'https://example.invalid/photo',
      }).members.single.avatarUrl,
      'https://example.invalid/photo',
    );
    expect(
      _snapshot({
        ..._row('restricted'),
        'callsign': '',
        'avatarImageData': _image,
      }).members.single.avatarImageData,
      _image,
    );
    expect(
      _snapshot({..._row('restricted'), 'callsign': '—'})
          .members
          .single
          .callsign,
      '',
    );
    expect(
      _snapshot({..._row('starBridge'), 'avatarImageData': null})
          .members
          .single
          .profileTargetRef,
      _reference,
    );
  });

  test('one unavailable identity leaves the other runtime rows visible', () {
    // D487: a single member's failure or moderated callsign never hides the whole member or page
    final members = parseOfficialFleetMembers(
      {
        'schemaVersion': 2,
        'sourceRef': _query.sourceRef,
        'search': '',
        'filter': 'all',
        'pageNumber': 1,
        'pageSize': 50,
        'totalCount': 3,
        'totalPages': 1,
        'coverage': 'scmRegisteredMembers',
        'runtimeCapabilities': {
          'presence': true,
          'server': true,
          'ship': true,
          'location': true,
          'onlineCount': false,
          'inGameCount': false,
        },
        'supportedFilters': ['all'],
        'members': [
          {
            ..._row('unavailable'),
            'avatarUrl': 'https://example.invalid/roster-avatar.png',
            'profileEntryAllowed': false,
            'presence': 'unknown',
            'arrivalPending': false,
            for (final key in ['server', 'ship', 'location'])
              key: {'state': 'unknown'},
          },
          for (final shared in [true, false])
            {
              ..._row('callsignModerated'),
              'memberRef': (shared ? 'b' : 'c') * 64,
              'starBridgeConnected': true,
              'profileEntryAllowed': false,
              'presence': shared ? 'inGame' : 'offline',
              'arrivalPending': false,
              'server': {'state': shared ? 'notShared' : 'notInGame'},
              'ship': shared
                  ? {'state': 'value', 'value': 'Shared ship'}
                  : {'state': 'notInGame'},
              'location': shared
                  ? {'state': 'value', 'value': 'Shared location'}
                  : {'state': 'notInGame'},
            },
        ],
      },
      _query,
      runtime: true,
    ).members;
    expect(members, hasLength(3));
    expect(members.every((member) => member.profileTargetRef == null), isTrue);
    expect(members[0].callsign, 'SCM pilot');
    expect(members[0].avatarUrl, 'https://example.invalid/roster-avatar.png');
    expect(members[0].publicPresence, OfficialFleetMemberPresence.unknown);
    expect(members[1].publicPresence, OfficialFleetMemberPresence.inGame);
    expect(members[1].publicShip.value, 'Shared ship');
    expect(members[1].publicLocation.value, 'Shared location');
    expect(members[1].publicServer.value, isNull);
    expect(members[2].publicPresence, OfficialFleetMemberPresence.offline);
    expect(members[2].publicShip.value, isNull);
    expect(members[2].publicLocation.value, isNull);
  });

  test('blocked entry survives linked and moderated member decoding', () {
    for (final state in ['starBridge', 'restricted']) {
      final member = _snapshot({
        ..._row(state),
        'profileTargetRef': null,
        'profileEntryAllowed': false,
      }).members.single;
      expect(member.profileEntryAllowed, isFalse);
      expect(member.profileTargetRef, isNull);
    }
    expect(
      () => _snapshot({..._row('scm'), 'profileEntryAllowed': false}),
      throwsA(isA<BridgeFormatException>()),
    );
  });

  testWidgets('moderated directory callsign cannot reappear or be copied', (
    tester,
  ) async {
    for (final connected in [true, null]) {
      final member = _snapshot({
        ..._row('callsignModerated'),
        'callsign': 'Private callsign',
        'starBridgeConnected': connected,
        'avatarImageData': _image,
        'profileEntryAllowed': false,
      }).members.single;
      expect(member.callsign, '成员');
      late String placeholder;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) {
              placeholder = memberBoardText(context, 'member');
              final entry = officialFleetMemberEntry(
                context,
                member,
                contextMenu: const [],
              );
              expect(entry.contextEntries, isEmpty);
              return OfficialFleetMemberRow(
                member: member,
                wide: true,
                onOpen: () {},
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Private callsign'), findsNothing);
      expect(find.text(placeholder), findsOneWidget);
      expect(find.byType(EmbeddedAvatar), findsOneWidget);
    }
  });

  testWidgets('blocked and moderated restricted row offers no copy callsign', (
    tester,
  ) async {
    final member = _snapshot({
      ..._row('restricted'),
      'callsign': '成员',
      'profileEntryAllowed': false,
    }).members.single;
    late List<Object> entries;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            entries = officialFleetMemberEntry(
              context,
              member,
              contextMenu: const [],
            ).contextEntries;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Only the greyed profile entry (with its reason) remains; no copy-callsign.
    expect(entries, hasLength(1));
    final profile = entries.single as StarBridgeMenuEntry;
    expect(profile.id, startsWith('profile-'));
    expect(profile.disabledReason, isNotNull);
  });

  for (final wide in [false, true]) {
    testWidgets(
      'linked ${wide ? 'wide' : 'compact'} row reuses exact profile target and retires anonymous data',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Widget view(
          String state, {
          bool allowed = true,
          bool blocked = false,
        }) => app(
          Center(
            child: SizedBox(
              width: 1250,
              child: OfficialFleetMemberRow(
                member: _snapshot({
                  ..._row(state),
                  if (blocked) ...{
                    'profileEntryAllowed': false,
                    'profileTargetRef': null,
                  },
                }).members.single,
                wide: wide,
                onOpen: () {},
                sourceRef: _query.sourceRef,
                allowProfile: allowed,
              ),
            ),
          ),
        );
        await tester.pumpWidget(view('starBridge'));
        await tester.pumpAndSettle();
        final menu = tester.widget<UserAvatarMenu>(find.byType(UserAvatarMenu));
        expect(menu.target?.payload, {
          'source': 'officialFleet',
          'reference': _reference,
          'contextRef': _query.sourceRef,
          'query': '',
        });
        // 0.7.4.2 E: main fleet rows open the shared social menu; the host
        // capability (officialFleet.social) decides whether actions appear.
        expect(menu.includeSocialActions, isTrue);
        expect(menu.avatarImageData, _image);
        expect(find.byType(EmbeddedAvatar), findsOneWidget);
        expect(find.byType(RemoteImage), findsNothing);
        await tester.pumpWidget(view('starBridge', allowed: false));
        expect(find.byType(UserAvatarMenu), findsNothing);
        await tester.pumpWidget(view('starBridge', blocked: true));
        await tester.pumpAndSettle();
        expect(find.text('StarBridge pilot'), findsOneWidget);
        expect(
          tester.widget<EmbeddedAvatar>(find.byType(EmbeddedAvatar)).source,
          _image,
        );
        // Unavailable entries stay visible, greyed, with a reason (FIX1).
        expect(find.byType(UserAvatarMenu), findsOneWidget);
        expect(
          tester.widget<UserAvatarMenu>(find.byType(UserAvatarMenu)).target,
          isNull,
        );
        await tester.tap(find.byType(EmbeddedAvatar));
        await tester.pumpAndSettle();
        expect(find.text('无法打开对方的个人页'), findsWidgets);
        await tester.pumpWidget(view('restricted'));
        await tester.pumpAndSettle();
        // 调度 11-30: profile visibility gates page modules only, not identity
        expect(find.text('资料受限的成员'), findsNothing);
        expect(find.text('SCM pilot'), findsOneWidget);
        expect(find.text('StarBridge pilot'), findsNothing);
        expect(find.byType(EmbeddedAvatar), findsNothing);
        expect(find.byType(RemoteImage), findsNothing);
        expect(find.byType(UserAvatarMenu), findsNothing);
        await tester.pumpWidget(view('scm'));
        expect(find.text('SCM pilot'), findsOneWidget);
        // RSI avatars never follow redirects off the validated host.
        await tester.pumpWidget(
          app(
            Center(
              child: SizedBox(
                width: 1250,
                child: OfficialFleetMemberRow(
                  member: _snapshot({
                    ..._row('scm'),
                    'avatarUrl':
                        'https://robertsspaceindustries.com/media/avatar.jpg',
                  }).members.single,
                  wide: wide,
                  onOpen: () {},
                  sourceRef: _query.sourceRef,
                ),
              ),
            ),
          ),
        );
        expect(
          tester.widget<RemoteImage>(find.byType(RemoteImage)).followRedirects,
          isFalse,
        );
        expect(find.byType(UserAvatarMenu), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final tapTarget in ['name', 'avatar']) {
    testWidgets(
      'member $tapTarget reads display on menu open and primary tap adds no discovery',
      (tester) async {
        final port = _ProfilePort();
        addTearDown(port.events.close);
        Widget? opened;
        final navigation = UserPageNavigation()
          ..open = (context, builder, _) async {
            opened = builder(context);
          };
        await tester.pumpWidget(
          app(
            UserInteractionScope(
              navigation: navigation,
              port: port,
              child: SizedBox(
                width: 320,
                child: OfficialFleetMemberRow(
                  member: _snapshot(_row('starBridge')).members.single,
                  wide: false,
                  onOpen: () => fail('The complete row must not be clickable'),
                  sourceRef: _query.sourceRef,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(port.socialCalls, 0);
        expect(port.profileCalls, 0);
        final identity = tapTarget == 'name'
            ? find.text('StarBridge pilot')
            : find.byType(EmbeddedAvatar);
        await tester.tap(identity, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(port.socialCalls, 0);
        expect(port.profileCalls, 1);
        await tester.tap(find.text('查看资料'));
        await tester.pumpAndSettle();
        expect(opened, isA<UserProfilePage>());
        final profile = opened! as UserProfilePage;
        expect(profile.target.payload, {
          'source': 'officialFleet',
          'reference': _reference,
          'contextRef': _query.sourceRef,
          'query': '',
        });
        expect(profile.avatarImageData, _image);
        expect(port.writes, 0);

        opened = null;
        await tester.tap(identity);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(MenuItemButton, '查看资料'), findsNothing);
        expect(opened, isA<UserProfilePage>());
        final directProfile = opened! as UserProfilePage;
        expect(directProfile.target.payload, profile.target.payload);
        expect(directProfile.avatarImageData, _image);
        expect(port.profileCalls, 1);
        expect(port.socialCalls, 0);
        expect(port.writes, 0);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test('blocked identity rejects a profile reference or a non-false flag', () {
    for (final row in [
      {..._row('starBridge'), 'profileEntryAllowed': false},
      {..._row('starBridge'), 'profileEntryAllowed': true},
      {..._row('starBridge'), 'profileEntryAllowed': 'false'},
    ]) {
      expect(() => _snapshot(row), throwsA(isA<BridgeFormatException>()));
    }
  });

  test('identity lookup failure cannot acquire stale-display semantics', () {
    for (final retryable in [false, true]) {
      final error = BridgeRemoteException(
        'official_fleet.identity_unavailable',
        retryable: retryable,
      );
      expect(fleetReadIsTransient(error), isFalse);
      expect(
        fleetReadFailureKey(error, members: true),
        'officialFleet.members.error.unavailable',
      );
    }
  });

  for (final state in ['starBridge', 'scm', 'restricted']) {
    test(
      '$state identity page is removed after an uncertain refresh',
      () async {
        final port = _MembersPort(state);
        final module = createOfficialFleetMembersModule(port);
        addTearDown(module.dispose);
        await module.open(_query.sourceRef);
        final before = module.projection.value.members.single;
        module.selectMember(_reference);
        port.failTransient = true;
        await module.refresh();
        // 0.7.4 #68 (调度 11-22, option 乙): the row stays, the identity page
        // and every identity-linked field are gone.
        final row = module.projection.value.members.single;
        expect(module.projection.value.refreshFailed, isTrue);
        expect(module.selectedMemberRef.value, isNull);
        expect(row.memberRef, before.memberRef);
        expect(row.identityState, before.identityState);
        expect(row.profileTargetRef, isNull);
        expect(row.avatarImageData, isNull);
        expect(row.location.state, OfficialFleetMemberFieldState.unknown);
        expect(row.ship.state, OfficialFleetMemberFieldState.unknown);
        expect(row.server.state, OfficialFleetMemberFieldState.unknown);
        module.selectMember(_reference);
        expect(module.selectedMemberRef.value, isNull);
      },
    );
  }
  testWidgets(
    'refreshing section disables the previously authorized profile target',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final port = _MembersPort('starBridge');
      final module = createOfficialFleetMembersModule(port);
      addTearDown(module.dispose);
      await module.open(_query.sourceRef);
      await tester.pumpWidget(
        app(
          OfficialFleetMembersSection(
            sourceRef: _query.sourceRef,
            module: module,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<UserAvatarMenu>(find.byType(UserAvatarMenu)).target,
        isNotNull,
      );
      port.hold = true;
      final refresh = module.refresh();
      await tester.pump();
      expect(find.byType(UserAvatarMenu), findsNothing);
      port.pending.single.$2.complete(
        OfficialFleetMemberDirectorySnapshot.unavailable(
          query: port.pending.single.$1,
          failureKey: 'officialFleet.members.error.unavailable',
        ),
      );
      await refresh;
      await tester.pumpAndSettle();
      expect(find.byType(UserAvatarMenu), findsNothing);
      await tester.pumpWidget(const SizedBox());
      // The failed read left its bounded retry waiting.
      module.dispose();
    },
  );
  test('retired viewer and source reject a late linked result', () async {
    final port = _MembersPort('starBridge');
    final module = createOfficialFleetMembersModule(port);
    addTearDown(module.dispose);
    await module.open(_query.sourceRef);
    port.hold = true;
    final old = module.refresh();
    module.reset();
    port.hold = false;
    await module.open('officialFleet:8');
    final before = module.projection.value;
    port.pending.single.$2.complete(
      _snapshot(_row('starBridge'), port.pending.single.$1),
    );
    await old;
    expect(module.projection.value, same(before));
    expect(module.projection.value.query?.sourceRef, 'officialFleet:8');
    expect(module.selectedMemberRef.value, isNull);
  });
}

final class _MembersPort implements OfficialFleetMembersPort {
  _MembersPort(this.state);
  final String state;
  bool? failTransient;
  bool hold = false;
  final pending =
      <
        (
          OfficialFleetMemberDirectoryQuery,
          Completer<OfficialFleetMemberDirectorySnapshot>,
        )
      >[];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) async {
    if (hold) {
      final result = Completer<OfficialFleetMemberDirectorySnapshot>();
      pending.add((query, result));
      return result.future;
    }
    if (failTransient != null) {
      return OfficialFleetMemberDirectorySnapshot.unavailable(
        query: query,
        failureKey: 'officialFleet.members.error.unavailable',
        transientFailure: failTransient!,
      );
    }
    return _snapshot(_row(state), query);
  }

  @override
  Future<void> close() async {}
}

final class _ProfilePort implements UserInteractionPort {
  final events = StreamController<void>.broadcast();
  int socialCalls = 0, profileCalls = 0, writes = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async {
    profileCalls++;
    return const PersonalProfileSnapshot.unavailable();
  }

  @override
  Future<FriendRow?> social(UserTarget target) async {
    socialCalls++;
    return null;
  }

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    writes++;
    return const FriendCommandResult('rejected');
  }

  @override
  Future<void> close() async {}
}

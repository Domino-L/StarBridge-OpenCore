import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/revocable_user_interaction_port.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_controller.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_avatar.dart';

import '../communities/community_visitor_profile_test.dart' show VisitorPort;
import '../communities/community_workspace_test.dart' show WorkspaceTestPort;
import '../friends/social_layout_test.dart' show app, loadFonts;

// 0.7.4 TODO 83 (调度 11-22): when a member directory loses its member data,
// profile pages opened from it withdraw the profile and the linked avatar.
// They stay open and show the existing "refresh the member list" notice.

final class _Members implements OfficialFleetMembersPort {
  _Members({InMemoryOfficialFleetMembersAdapter? source})
    : source = source ?? InMemoryOfficialFleetMembersAdapter.forReview();
  InMemoryOfficialFleetMembersAdapter source;
  bool? failTransient;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) async => failTransient == null
      ? source.read(query)
      : OfficialFleetMemberDirectorySnapshot.unavailable(
          query: query,
          failureKey: 'officialFleet.members.error.transient',
          transientFailure: failTransient!,
        );
  @override
  Future<void> close() => source.close();
}

const _legacyMember = OfficialFleetMember(
  memberRef: 'legacy-scm:1',
  callsign: 'Legacy SCM member',
  gameId: '',
  officialRankName: 'Member',
  officialRankValue: 1,
  presence: OfficialFleetMemberPresence.unknown,
  server: OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  ship: OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  location: OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  starBridgeConnected: null,
);

OfficialFleetMember _linked({
  OfficialFleetMemberIdentityState identity =
      OfficialFleetMemberIdentityState.starBridge,
  String? target = 'officialFleet:target-1',
}) => OfficialFleetMember(
  memberRef: 'rsi:linked-1',
  callsign: 'Linked pilot',
  gameId: 'Linked_1',
  officialRankName: 'Member',
  officialRankValue: 1,
  presence: OfficialFleetMemberPresence.online,
  server: const OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  ship: const OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  location: const OfficialFleetMemberField(
    OfficialFleetMemberFieldState.unknown,
  ),
  starBridgeConnected: true,
  identityState: identity,
  profileTargetRef: target,
);

void main() {
  setUpAll(loadFonts);

  testWidgets("menus inside a visitor page use the page's own port (R1)", (
    tester,
  ) async {
    final inner = VisitorPort();
    addTearDown(inner.changes.close);
    final port = RevocableUserInteractionPort(inner);
    await tester.pumpWidget(
      UserInteractionScope(
        navigation: UserPageNavigation(),
        port: inner,
        child: app(
          UserProfilePage(
            port: port,
            target: UserTarget.community('a' * 32, 'b' * 32),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final element = tester.element(
      find.byKey(const Key('visitor-profile-toolbar')),
    );
    expect(
      identical(UserInteractionScope.maybeOf(element)!.port, port),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(port.close);
  });

  group('revocable port', () {
    test('forwards until revoked, then reports the refresh notice', () async {
      final inner = VisitorPort();
      addTearDown(inner.changes.close);
      final port = RevocableUserInteractionPort(inner);
      final target = UserTarget.community('a' * 32, 'b' * 32);
      final events = <void>[];
      final sub = port.invalidations.listen(events.add);
      addTearDown(sub.cancel);
      expect((await port.profile(target)).failureKey, isNull);
      inner.changes.add(null);
      await pumpEventQueue();
      expect(events, hasLength(1), reason: 'inner invalidations pass through');
      port.revoke();
      await pumpEventQueue();
      expect(events, hasLength(2));
      expect(port.revoked, isTrue);
      final after = await port.profile(target);
      expect(after.failureKey, 'profile.visitor.refreshMembers');
      expect(await port.social(target), isNull);
      await port.close();
    });
  });

  testWidgets('an open profile page withdraws profile and avatar on revoke', (
    tester,
  ) async {
    final inner = VisitorPort();
    addTearDown(inner.changes.close);
    final port = RevocableUserInteractionPort(inner);
    await tester.pumpWidget(
      app(
        UserProfilePage(
          port: port,
          target: UserTarget.community('a' * 32, 'b' * 32),
          avatarImageData: 'entry-avatar',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Authorized shared introduction'), findsOneWidget);
    expect(find.byType(PersonalProfileAvatar), findsOneWidget);
    port.revoke();
    await tester.pumpAndSettle();
    expect(find.text('Authorized shared introduction'), findsNothing);
    expect(find.text('Visitor Pilot'), findsNothing);
    expect(find.byType(PersonalProfileAvatar), findsNothing);
    // The page stays open; a refresh cannot bring the content back.
    expect(find.byType(UserProfilePage), findsOneWidget);
    await tester.tap(find.byKey(const Key('visitor-profile-refresh')));
    await tester.pumpAndSettle();
    expect(find.text('Authorized shared introduction'), findsNothing);
    expect(find.byType(PersonalProfileAvatar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    // Closing waits for the done event: run it outside fake time.
    await tester.runAsync(port.close);
  });

  testWidgets('the scope hands out a fresh port after each revocation', (
    tester,
  ) async {
    final inner = VisitorPort();
    addTearDown(inner.changes.close);
    final revocations = StreamController<void>.broadcast();
    addTearDown(revocations.close);
    UserInteractionPort? seen;
    Future<void> pump() => tester.pumpWidget(
      UserInteractionScope(
        navigation: UserPageNavigation(),
        port: inner,
        child: RevocableUserInteractionScope(
          revocations: revocations.stream,
          child: Builder(
            builder: (context) {
              seen = UserInteractionScope.maybeOf(context)!.port;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await pump();
    final first = seen! as RevocableUserInteractionPort;
    expect(first.revoked, isFalse);
    // Rebuilding with the same controller's stream (a new stream object)
    // must not revoke (a 11-22 bug found by the community visitor test).
    await pump();
    expect(first.revoked, isFalse);
    expect(identical(seen, first), isTrue);
    revocations.add(null);
    await tester.pump();
    await tester.pump();
    expect(first.revoked, isTrue);
    final second = seen! as RevocableUserInteractionPort;
    expect(identical(first, second), isFalse);
    expect(second.revoked, isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(second.revoked, isTrue, reason: 'disposing the scope revokes');
  });

  group('fleet member directory revocations', () {
    Future<(OfficialFleetMembersModule, _Members, List<void>)> open({
      InMemoryOfficialFleetMembersAdapter? source,
    }) async {
      final port = _Members(source: source);
      final module = createOfficialFleetMembersModule(port);
      final events = <void>[];
      module.linkedDataRevocations.listen(events.add);
      await module.open('officialFleet:7');
      await pumpEventQueue();
      events.clear();
      return (module, port, events);
    }

    test('identity-aware transient failure revokes', () async {
      final (module, port, events) = await open();
      addTearDown(module.dispose);
      port.failTransient = true;
      await module.refresh();
      await pumpEventQueue();
      expect(events, isNotEmpty);
    });

    test('authorization or identity failure revokes', () async {
      final (module, port, events) = await open();
      addTearDown(module.dispose);
      port.failTransient = false;
      await module.refresh();
      await pumpEventQueue();
      expect(events, isNotEmpty);
    });

    test('legacy SCM-only transient failure keeps the page', () async {
      final (module, port, events) = await open(
        source: const InMemoryOfficialFleetMembersAdapter([_legacyMember]),
      );
      addTearDown(module.dispose);
      port.failTransient = true;
      await module.refresh();
      await pumpEventQueue();
      expect(events, isEmpty);
    });

    test(
      'a search in the same fleet keeps the page; another fleet revokes',
      () async {
        final (module, _, events) = await open();
        addTearDown(module.dispose);
        await module.search('Aster');
        await pumpEventQueue();
        expect(events, isEmpty);
        await module.open('officialFleet:8');
        await pumpEventQueue();
        expect(events, isNotEmpty);
      },
    );

    test(
      "a successful read that withdraws one member's profile revokes (R1)",
      () async {
        final (module, port, events) = await open(
          source: InMemoryOfficialFleetMembersAdapter([_linked()]),
        );
        addTearDown(module.dispose);
        await module.refresh();
        await pumpEventQueue();
        expect(events, isEmpty, reason: 'same data keeps the page');
        port.source = InMemoryOfficialFleetMembersAdapter([
          _linked(
            identity: OfficialFleetMemberIdentityState.restricted,
            target: null,
          ),
        ]);
        await module.refresh();
        await pumpEventQueue();
        expect(events, isNotEmpty);
      },
    );

    test('the same member re-linked to another person revokes (R2)', () async {
      final (module, port, events) = await open(
        source: InMemoryOfficialFleetMembersAdapter([_linked()]),
      );
      addTearDown(module.dispose);
      final relinked = _linked();
      port.source = InMemoryOfficialFleetMembersAdapter([
        OfficialFleetMember(
          memberRef: relinked.memberRef,
          callsign: 'Another pilot',
          gameId: 'Another_2',
          officialRankName: relinked.officialRankName,
          officialRankValue: relinked.officialRankValue,
          presence: relinked.presence,
          server: relinked.server,
          ship: relinked.ship,
          location: relinked.location,
          starBridgeConnected: true,
          identityState: relinked.identityState,
          profileTargetRef: relinked.profileTargetRef,
        ),
      ]);
      await module.refresh();
      await pumpEventQueue();
      expect(events, isNotEmpty);
    });

    test('dispose revokes', () async {
      final (module, _, events) = await open();
      module.dispose();
      await pumpEventQueue();
      expect(events, isNotEmpty);
    });
  });

  group('organization workspace revocations', () {
    test('reference renewal failure and invalidation revoke', () async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      final model = CommunityWorkspaceController(port, 'a' * 32);
      addTearDown(model.dispose);
      final events = <void>[];
      model.memberDataRevocations.listen(events.add);
      await model.load();
      await pumpEventQueue();
      events.clear();
      port.reader = (_, _, _) async =>
          throw const CommunityFailure('unavailable');
      await model.renewReference('c' * 32);
      await pumpEventQueue();
      expect(events, isNotEmpty, reason: 'renewal failure clears');
      events.clear();
      model.invalidate();
      await pumpEventQueue();
      expect(events, isNotEmpty);
    });

    test('a transient failure of the same reference keeps the page', () async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      final model = CommunityWorkspaceController(port, 'a' * 32);
      addTearDown(model.dispose);
      final events = <void>[];
      model.memberDataRevocations.listen(events.add);
      await model.load();
      await pumpEventQueue();
      events.clear();
      port.reader = (_, _, _) async =>
          throw const CommunityFailure('unavailable');
      await model.load();
      await pumpEventQueue();
      expect(model.workspace, isNotNull);
      expect(events, isEmpty);
    });

    test('authorization failure revokes', () async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      final model = CommunityWorkspaceController(port, 'a' * 32);
      addTearDown(model.dispose);
      final events = <void>[];
      model.memberDataRevocations.listen(events.add);
      await model.load();
      await pumpEventQueue();
      events.clear();
      port.reader = (_, _, _) async =>
          throw const CommunityFailure('notAllowed');
      await model.load();
      await pumpEventQueue();
      expect(model.workspace, isNull);
      expect(events, isNotEmpty);
    });
  });
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_overview_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_ships_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_ships_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_ships_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_ships_module.dart';

void main() {
  test('legacy SCM-only member failure preserves the original read time and selection until a hard or query failure', () async {
    var now = DateTime.utc(2026, 10, 15, 1);
    // Older Host projections carry no StarBridge identity authority. Their
    // transient retention policy must not borrow an identity-aware fixture.
    final port = _HeldMembers(
      source: const InMemoryOfficialFleetMembersAdapter([
        OfficialFleetMember(
          memberRef: 'legacy-scm:1',
          callsign: 'Legacy SCM member',
          gameId: '',
          officialRankName: 'Member',
          officialRankValue: 1,
          presence: OfficialFleetMemberPresence.unknown,
          server: OfficialFleetMemberField(
            OfficialFleetMemberFieldState.unknown,
          ),
          ship: OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
          location: OfficialFleetMemberField(
            OfficialFleetMemberFieldState.unknown,
          ),
          starBridgeConnected: null,
        ),
      ]),
    );
    final module = createOfficialFleetMembersModule(port, now: () => now);
    addTearDown(module.dispose);
    await module.open('officialFleet:7');
    expect(
      module.projection.value.members.every(
        (member) => member.identityState == null,
      ),
      isTrue,
    );
    final selected = module.projection.value.members.first.memberRef;
    module.selectMember(selected);
    module.rememberScrollOffset(240);
    final readTime = module.projection.value.lastReadAtUtc;
    now = now.add(const Duration(minutes: 5));
    port.failTransient = true;
    await module.refresh();
    expect(module.projection.value.refreshFailed, isTrue);
    expect(module.projection.value.members, isNotEmpty);
    expect(module.projection.value.lastReadAtUtc, readTime);
    expect(module.selectedMemberRef.value, selected);
    expect(module.scrollOffset, 240);
    await module.refresh();
    expect(module.projection.value.lastReadAtUtc, readTime);
    port.failTransient = null;
    await module.refresh();
    expect(module.projection.value.refreshFailed, isFalse);
    expect(module.projection.value.lastReadAtUtc, now);
    port.failTransient = true;
    await module.search('new query');
    expect(module.projection.value.members, isEmpty);
    expect(module.selectedMemberRef.value, isNull);
    expect(module.projection.value.lastReadAtUtc, isNull);
    await module.search('');
    port.failTransient = null;
    await module.refresh();
    port.failTransient = false;
    await module.refresh();
    expect(module.projection.value.members, isEmpty);
    expect(module.projection.value.refreshFailed, isFalse);
  });
  // 0.7.4 #68 (调度 11-22, option 乙): a transient failure keeps the rows so
  // the list does not go blank, but still clears linked data instead of
  // retaining authorization: the member page closes and every identity-linked
  // field is gone until a successful read.
  test('identity-aware member failure clears linked data instead of retaining authorization', () async {
    final port = _HeldMembers();
    final module = createOfficialFleetMembersModule(port);
    addTearDown(module.dispose);
    await module.open('officialFleet:7');
    final before = module.projection.value.members;
    final linked = before.first;
    expect(linked.identityState, OfficialFleetMemberIdentityState.starBridge);
    module.selectMember(linked.memberRef);
    expect(module.selectedMemberRef.value, linked.memberRef);
    port.failTransient = true;
    await module.refresh();
    final retained = module.projection.value;
    expect(retained.refreshFailed, isTrue);
    expect(module.selectedMemberRef.value, isNull);
    for (final member in retained.members) {
      expect(member.profileTargetRef, isNull, reason: member.memberRef);
      expect(member.avatarImageData, isNull, reason: member.memberRef);
      for (final field in [member.server, member.ship, member.location]) {
        expect(field.state, OfficialFleetMemberFieldState.unknown);
        expect(field.value, isNull);
      }
      expect(member.arrivalPending, isFalse);
      expect(member.arrivalTargetCode, isNull);
      expect(member.serverRegion, isNull);
      expect(member.hasServerSession, isNull);
    }
    // The member page cannot be reopened from retained rows.
    module.selectMember(linked.memberRef);
    expect(module.selectedMemberRef.value, isNull);
    // A successful read brings the linked data back.
    port.failTransient = null;
    await module.refresh();
    expect(module.projection.value.refreshFailed, isFalse);
    expect(module.projection.value.members.first.sameValue(linked), isTrue);
  });
  test(
    'transient member failure keeps the rows: the list does not go blank',
    () async {
      final port = _HeldMembers();
      final module = createOfficialFleetMembersModule(port);
      addTearDown(module.dispose);
      await module.open('officialFleet:7');
      final before = module.projection.value;
      expect(before.members, isNotEmpty);
      port.failTransient = true;
      await module.refresh();
      final after = module.projection.value;
      expect(
        after.availability,
        OfficialFleetMemberDirectoryAvailability.available,
      );
      expect(after.lastReadAtUtc, before.lastReadAtUtc);
      expect(
        [for (final m in after.members) (m.memberRef, m.callsign, m.presence)],
        [for (final m in before.members) (m.memberRef, m.callsign, m.presence)],
      );
      // A non-transient (authorization or identity) failure still clears all.
      port.failTransient = false;
      await module.refresh();
      expect(
        module.projection.value.availability,
        OfficialFleetMemberDirectoryAvailability.unavailable,
      );
      expect(module.projection.value.members, isEmpty);
    },
  );
  test('D487 B runtime expires during a failed read and recovers', () async {
    var now = DateTime.utc(2026, 11, 30);
    final port = _HeldMembers();
    final module = createOfficialFleetMembersModule(port, now: () => now);
    addTearDown(module.dispose);
    await module.open('officialFleet:7');
    final before = module.realtimeSummary.value.visibleOnlineCount!;
    expect(before, greaterThan(0));

    now = now.add(const Duration(seconds: 31));
    port.failTransient = true;
    await module.refresh();
    final stale = module.projection.value;
    expect(stale.members, isNotEmpty);
    // Aged-out rows are unknown, so no count is claimed (never a false 0).
    expect(stale.hasExpiredPresence, isTrue);
    expect(stale.visibleOnlineCount, isNull);
    expect(module.realtimeSummary.value.visibleOnlineCount, isNull);
    for (final row in stale.members.where(
      (row) => row.starBridgeConnected == true,
    )) {
      expect(row.runtimeExpired, isTrue);
      expect(row.publicPresence, OfficialFleetMemberPresence.unknown);
      expect(row.lastOnlineDays, isNull);
      expect(row.publicShip.value, isNull);
      expect(row.publicLocation.value, isNull);
      expect(row.publicServer.value, isNull);
    }
    port.failTransient = null;
    await module.refresh();
    expect(module.realtimeSummary.value.visibleOnlineCount, before);
    expect(
      module.projection.value.members.every((row) => !row.runtimeExpired),
      isTrue,
    );
  });

  test(
    'D487 B summary expires each page before counting unique people',
    () async {
      var now = DateTime.utc(2026, 11, 30);
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      final port = _RuntimeMembers((query) {
        if (query.pageNumber == 1) {
          return _runtimePage(
            query,
            [
              _runtimeMember('stale', 'stale-person'),
              _runtimeMember('older-ref', 'same-person'),
            ],
            totalCount: 3,
            pages: 2,
          );
        }
        now = now.add(const Duration(seconds: 31));
        return _runtimePage(
          query,
          [_runtimeMember('newer-ref', 'same-person')],
          totalCount: 3,
          pages: 2,
        );
      });
      final module = createOfficialFleetMembersModule(port, now: () => now);
      addTearDown(module.dispose);
      module.bindSelfPresence(
        changes,
        (_) => const OfficialFleetSelfPresence(key: 'presence.online'),
      );
      final publishedCounts = <int?>[];
      module.realtimeSummary.addListener(() {
        publishedCounts.add(module.realtimeSummary.value.visibleOnlineCount);
      });
      await module.open('officialFleet:7');

      final summary = module.realtimeSummary.value;
      expect(publishedCounts.whereType<int>(), isEmpty);
      expect(summary.members, hasLength(3));
      for (final row in summary.members.take(2)) {
        expect(row.runtimeExpired, isTrue);
        expect(row.publicPresence, OfficialFleetMemberPresence.unknown);
        expect(row.ship.value, isNull);
        expect(row.location.value, isNull);
        expect(row.server.value, isNull);
      }
      expect(
        summary.members.last.publicPresence,
        OfficialFleetMemberPresence.inGame,
      );
      expect(summary.members.last.ship.value, 'Fixture ship');

      now = now.add(const Duration(seconds: 29));
      changes.value++;
      expect(module.realtimeSummary.value.visibleOnlineCount, isNull);
      now = now.add(const Duration(seconds: 1));
      changes.value++;
      expect(module.realtimeSummary.value.visibleOnlineCount, isNull);
    },
  );

  test(
    'D487 B expired self keeps locally confirmed offline presence',
    () async {
      var now = DateTime.utc(2026, 11, 30);
      final local = ValueNotifier('presence.invisible');
      addTearDown(local.dispose);
      final port = _RuntimeMembers(
        (query) => _runtimePage(
          query,
          [
            _runtimeMember('self', 'viewer', isSelf: true),
            _runtimeMember('remote', 'remote'),
          ],
          totalCount: 2,
          pages: 1,
        ),
      );
      final module = createOfficialFleetMembersModule(port, now: () => now);
      addTearDown(module.dispose);
      module.bindSelfPresence(
        local,
        (_) =>
            OfficialFleetSelfPresence(key: local.value, sharingAllowed: true),
      );
      await module.open('officialFleet:7');
      expect(
        module.projection.value.members.first.publicPresence,
        OfficialFleetMemberPresence.offline,
      );

      Iterable<OfficialFleetMemberDirectoryProjection> projections() => [
        module.projection.value,
        module.realtimeSummary.value,
      ];

      now = now.add(const Duration(seconds: 30));
      local.value = 'presence.offline';
      for (final projection in projections()) {
        final self = projection.members.first;
        final remote = projection.members.last;
        expect(self.runtimeExpired, isTrue);
        expect(self.presenceExpired, isFalse);
        expect(self.publicPresence, OfficialFleetMemberPresence.offline);
        expect(self.ship.value, isNull);
        expect(self.location.value, isNull);
        expect(self.server.value, isNull);
        expect(self.lastOnlineDays, isNull);
        expect(remote.publicPresence, OfficialFleetMemberPresence.unknown);
        expect(remote.presenceExpired, isTrue);
        expect(projection.visibleOnlineCount, isNull);
      }
      local.value = 'presence.online';
      for (final projection in projections()) {
        expect(
          projection.members.first.publicPresence,
          OfficialFleetMemberPresence.unknown,
        );
      }
      local.value = 'presence.invisible';
      for (final projection in projections()) {
        expect(
          projection.members.first.publicPresence,
          OfficialFleetMemberPresence.offline,
        );
      }
    },
  );

  test('ship failure retains one query without extending read time or retaining a different query', () async {
    var now = DateTime.utc(2026, 10, 15, 1);
    final port = _HeldShips();
    final module = createOfficialFleetShipsModule(port, now: () => now);
    addTearDown(module.dispose);
    await module.open('officialFleet:7');
    final readTime = module.projection.value.lastReadAtUtc;
    now = now.add(const Duration(minutes: 5));
    port.failTransient = true;
    await module.refresh();
    expect(module.projection.value.refreshFailed, isTrue);
    expect(module.projection.value.ships, isNotEmpty);
    expect(module.projection.value.lastReadAtUtc, readTime);
    port.failTransient = null;
    await module.refresh();
    expect(module.projection.value.lastReadAtUtc, now);
    port.failTransient = true;
    await module.search('Vulture');
    expect(module.projection.value.ships, isEmpty);
    expect(module.projection.value.lastReadAtUtc, isNull);
  });
  test(
    'overview known failure retains data and a later unknown failure clears it',
    () async {
      final overview = _HeldOverview();
      final module = createOfficialFleetModule(
        _HeldIdentity(),
        overview,
        _HeldMembers(),
        _HeldShips(),
      );
      addTearDown(module.dispose);
      await module.initialize();
      await Future<void>.delayed(Duration.zero);
      final loaded = module.overview.projection.value;
      overview.failTransient = true;
      await module.overview.refresh();
      expect(module.overview.projection.value.metrics, same(loaded.metrics));
      expect(
        module.overview.projection.value.observedAtUtc,
        loaded.observedAtUtc,
      );
      expect(module.overview.projection.value.refreshFailed, isTrue);
      overview.failTransient = false;
      await module.overview.refresh();
      expect(module.overview.projection.value.metrics, isNull);
      expect(module.overview.projection.value.refreshFailed, isFalse);
    },
  );
  for (final part in ['identity', 'overview', 'members', 'ships']) {
    test(
      'manual fleet refresh retains $part while its source read is pending',
      () async {
        final port = _HeldIdentity();
        final module = createOfficialFleetModule(
          port,
          InMemoryOfficialFleetOverviewAdapter.forReview(),
          InMemoryOfficialFleetMembersAdapter.forReview(),
          InMemoryOfficialFleetShipsAdapter.forReview(),
        );
        addTearDown(module.dispose);
        await module.initialize();
        await Future<void>.delayed(Duration.zero);
        expect(module.overview.projection.value.metrics, isNotNull);
        expect(module.members.projection.value.members, isNotEmpty);
        expect(
          module.ships.projection.value.availability,
          OfficialFleetShipsAvailability.available,
        );
        port.hold = Completer<OfficialFleetSnapshot>();
        final pending = module.refresh();
        final repeated = module.refresh();
        expect(identical(pending, repeated), isTrue);
        expect(module.projection.value.isRefreshing, isTrue);
        switch (part) {
          case 'identity':
            expect(
              module.projection.value.availability,
              OfficialFleetAvailability.available,
            );
          case 'overview':
            expect(module.overview.projection.value.metrics, isNotNull);
          case 'members':
            expect(module.members.projection.value.members, isNotEmpty);
          case 'ships':
            expect(
              module.ships.projection.value.availability,
              OfficialFleetShipsAvailability.available,
            );
        }
        port.hold!.complete(await port.source.read());
        await pending;
        expect(module.projection.value.isRefreshing, isFalse);
      },
    );
  }
  for (final part in ['overview', 'members', 'ships']) {
    test(
      'direct $part refresh keeps confirmed content and coalesces reads',
      () async {
        final identity = _HeldIdentity();
        final overview = _HeldOverview();
        final members = _HeldMembers();
        final ships = _HeldShips();
        final module = createOfficialFleetModule(
          identity,
          overview,
          members,
          ships,
        );
        addTearDown(module.dispose);
        await module.initialize();
        await Future<void>.delayed(Duration.zero);
        final selected =
            module.members.projection.value.members.first.memberRef;
        module.members.selectMember(selected);
        module.members.rememberScrollOffset(240);
        overview.hold = members.hold = ships.hold = true;
        final first = switch (part) {
          'overview' => module.overview.refresh(),
          'members' => module.members.refresh(),
          _ => module.ships.refresh(),
        };
        final second = switch (part) {
          'overview' => module.overview.refresh(),
          'members' => module.members.refresh(),
          _ => module.ships.refresh(),
        };
        try {
          switch (part) {
            case 'overview':
              expect(module.overview.projection.value.isRefreshing, isTrue);
              expect(module.overview.projection.value.metrics, isNotNull);
              expect(overview.pending, hasLength(1));
            case 'members':
              expect(module.members.projection.value.isRefreshing, isTrue);
              expect(module.members.projection.value.members, isNotEmpty);
              expect(module.members.selectedMemberRef.value, selected);
              expect(module.members.scrollOffset, 240);
              expect(members.pending, hasLength(1));
            case 'ships':
              expect(module.ships.projection.value.isRefreshing, isTrue);
              expect(module.ships.projection.value.ships, isNotEmpty);
              expect(ships.pending, hasLength(1));
          }
        } finally {
          await overview.complete();
          await members.complete();
          await ships.complete();
          await Future.wait([first, second]);
        }
      },
    );
  }

  test(
    'membership loss clears all children and rejects their late refreshes',
    () async {
      final identity = _HeldIdentity();
      final overview = _HeldOverview();
      final members = _HeldMembers();
      final ships = _HeldShips();
      final module = createOfficialFleetModule(
        identity,
        overview,
        members,
        ships,
      );
      addTearDown(module.dispose);
      await module.initialize();
      await Future<void>.delayed(Duration.zero);
      overview.hold = members.hold = ships.hold = true;
      final childReads = Future.wait([
        module.overview.refresh(),
        module.members.refresh(),
        module.ships.refresh(),
      ]);
      identity.hold = Completer<OfficialFleetSnapshot>();
      final identityRead = module.refresh();
      identity.hold!.complete(
        OfficialFleetSnapshot.notMember(
          freshness: OfficialFleetFreshness.live,
          observedAtUtc: DateTime.utc(2026, 10, 15),
        ),
      );
      await identityRead;
      expect(
        module.projection.value.availability,
        OfficialFleetAvailability.notMember,
      );
      expect(module.overview.projection.value.metrics, isNull);
      expect(module.members.projection.value.members, isEmpty);
      expect(module.ships.projection.value.ships, isEmpty);
      await overview.complete();
      await members.complete();
      await ships.complete();
      await childReads;
      expect(module.overview.projection.value.metrics, isNull);
      expect(module.members.projection.value.members, isEmpty);
      expect(module.ships.projection.value.ships, isEmpty);
    },
  );

  test(
    'another fleet clears query selection and child data before new reads',
    () async {
      final identity = _HeldIdentity();
      final overview = _HeldOverview();
      final members = _HeldMembers();
      final ships = _HeldShips();
      final module = createOfficialFleetModule(
        identity,
        overview,
        members,
        ships,
      );
      addTearDown(module.dispose);
      await module.initialize();
      await Future<void>.delayed(Duration.zero);
      await module.members.search('Alpha');
      module.members.rememberScrollOffset(240);
      overview.hold = members.hold = ships.hold = true;
      identity.hold = Completer<OfficialFleetSnapshot>();
      final pending = module.refresh();
      identity.hold!.complete(
        OfficialFleetSnapshot.available(
          fleet: const OfficialFleetSummary(
            sourceRef: 'officialFleet:8',
            sid: 'SYNTHETIC_OTHER',
            name: 'Other fleet',
            officialRankName: null,
            officialRankValue: null,
          ),
          freshness: OfficialFleetFreshness.live,
          observedAtUtc: DateTime.utc(2026, 10, 15),
        ),
      );
      await pending;
      expect(module.contextRevision, 1);
      expect(module.overview.projection.value.metrics, isNull);
      expect(module.members.projection.value.members, isEmpty);
      expect(
        module.members.projection.value.query?.sourceRef,
        'officialFleet:8',
      );
      expect(module.members.projection.value.query?.search, isEmpty);
      expect(module.members.scrollOffset, 0);
      expect(module.ships.projection.value.ships, isEmpty);
      await overview.complete();
      await members.complete();
      await ships.complete();
    },
  );

  test(
    'new ship query clears old rows and ignores the older pending query',
    () async {
      final port = _HeldShips();
      final module = createOfficialFleetModule(
        _HeldIdentity(),
        _HeldOverview(),
        _HeldMembers(),
        port,
      );
      addTearDown(module.dispose);
      await module.initialize();
      await Future<void>.delayed(Duration.zero);
      port.hold = true;
      final oldRead = module.ships.refresh();
      final newRead = module.ships.search('Vulture');
      expect(module.ships.projection.value.ships, isEmpty);
      expect(module.ships.projection.value.query?.search, 'Vulture');
      final (query, newest) = port.pending.last;
      newest.complete(await port.source.read(query));
      await newRead;
      final newestData = module.ships.projection.value;
      final (oldQuery, oldest) = port.pending.first;
      oldest.complete(await port.source.read(oldQuery));
      await oldRead;
      expect(identical(module.ships.projection.value, newestData), isTrue);
    },
  );
}

OfficialFleetMember _runtimeMember(
  String reference,
  String person, {
  bool isSelf = false,
}) => OfficialFleetMember(
  memberRef: reference,
  callsign: reference,
  gameId: '',
  officialRankName: 'Member',
  officialRankValue: 1,
  presence: OfficialFleetMemberPresence.inGame,
  server: const OfficialFleetMemberField.value('Fixture server'),
  ship: const OfficialFleetMemberField.value('Fixture ship'),
  location: const OfficialFleetMemberField.value('Fixture location'),
  starBridgeConnected: true,
  identityState: OfficialFleetMemberIdentityState.starBridge,
  isSelf: isSelf,
  lastOnlineDays: 1,
  runtimePersonKey: person,
);

OfficialFleetMemberDirectorySnapshot _runtimePage(
  OfficialFleetMemberDirectoryQuery query,
  List<OfficialFleetMember> rows, {
  required int totalCount,
  required int pages,
}) => OfficialFleetMemberDirectorySnapshot.available(
  query: query,
  members: rows,
  totalCount: totalCount,
  totalPages: pages,
  onlineCount: null,
  inGameCount: null,
  runtimeCapabilities: const OfficialFleetMemberRuntimeCapabilities(
    presence: true,
    server: true,
    ship: true,
    location: true,
  ),
);

final class _RuntimeMembers implements OfficialFleetMembersPort {
  _RuntimeMembers(this._read);

  final OfficialFleetMemberDirectorySnapshot Function(
    OfficialFleetMemberDirectoryQuery,
  )
  _read;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) async => _read(query);

  @override
  Future<void> close() async {}
}

final class _HeldIdentity implements OfficialFleetPort {
  final source = InMemoryOfficialFleetAdapter.forReview(signedIn: true);
  Completer<OfficialFleetSnapshot>? hold;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetSnapshot> read() => hold?.future ?? source.read();
  @override
  Future<void> close() => source.close();
}

final class _HeldOverview implements OfficialFleetOverviewPort {
  bool? failTransient;
  bool hold = false;
  final source = InMemoryOfficialFleetOverviewAdapter.forReview();
  final pending = <(String, Completer<OfficialFleetOverviewSnapshot>)>[];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetOverviewSnapshot> read(String ref) {
    if (failTransient != null) {
      return Future.value(
        OfficialFleetOverviewSnapshot.unavailable(
          failureKey: 'officialFleet.error.transient',
          transientFailure: failTransient!,
        ),
      );
    }
    if (!hold) return source.read(ref);
    final completer = Completer<OfficialFleetOverviewSnapshot>();
    pending.add((ref, completer));
    return completer.future;
  }

  Future<void> complete() async {
    for (final (ref, completer) in pending) {
      completer.complete(await source.read(ref));
    }
  }

  @override
  Future<void> close() => source.close();
}

final class _HeldMembers implements OfficialFleetMembersPort {
  _HeldMembers({InMemoryOfficialFleetMembersAdapter? source})
    : source = source ?? InMemoryOfficialFleetMembersAdapter.forReview();
  bool? failTransient;
  bool hold = false;
  final InMemoryOfficialFleetMembersAdapter source;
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
  ) {
    if (failTransient != null) {
      return Future.value(
        OfficialFleetMemberDirectorySnapshot.unavailable(
          query: query,
          failureKey: 'officialFleet.members.error.transient',
          transientFailure: failTransient!,
        ),
      );
    }
    if (!hold) return source.read(query);
    final completer = Completer<OfficialFleetMemberDirectorySnapshot>();
    pending.add((query, completer));
    return completer.future;
  }

  Future<void> complete() async {
    for (final (query, completer) in pending) {
      completer.complete(await source.read(query));
    }
  }

  @override
  Future<void> close() => source.close();
}

final class _HeldShips implements OfficialFleetShipsPort {
  bool? failTransient;
  bool hold = false;
  final source = InMemoryOfficialFleetShipsAdapter.forReview();
  final pending =
      <(OfficialFleetShipsQuery, Completer<OfficialFleetShipsSnapshot>)>[];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetShipsSnapshot> read(OfficialFleetShipsQuery query) {
    if (failTransient != null) {
      return Future.value(
        OfficialFleetShipsSnapshot.unavailable(
          query: query,
          failureKey: 'officialFleet.error.transient',
          transientFailure: failTransient!,
        ),
      );
    }
    if (!hold) return source.read(query);
    final completer = Completer<OfficialFleetShipsSnapshot>();
    pending.add((query, completer));
    return completer.future;
  }

  Future<void> complete() async {
    for (final (query, completer) in pending) {
      completer.complete(await source.read(query));
    }
  }

  @override
  Future<void> close() => source.close();
}

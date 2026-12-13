import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';

import 'official_fleet_runtime_members_test.dart' show query, runtimePage;

void main() {
  testWidgets('pending hint is consumed before summary starts', (tester) async {
    final port = _PagingPort()..holdInitial = true;
    final module = createOfficialFleetMembersModule(
      port,
      now: tester.binding.clock.now,
    );
    addTearDown(module.dispose);
    final opened = module.open(query.sourceRef);
    unawaited(module.refresh(silent: true));
    port.initial.complete(port.snapshot(query));
    await tester.pump();
    expect(port.reads, hasLength(2));
    expect(port.summaryReads, [2]);
    expect(
      module.projection.value.members.first.presence,
      OfficialFleetMemberPresence.online,
    );
    module.dispose();
    await tester.pump(const Duration(seconds: 6));
    await opened;
  });

  testWidgets(
    'inserted read keeps the selected search while root summary continues',
    (tester) async {
      final port = _PagingPort()..pages = 1;
      final module = createOfficialFleetMembersModule(
        port,
        now: tester.binding.clock.now,
      );
      addTearDown(module.dispose);
      await module.open(query.sourceRef);
      await module.search('new');
      port.pages = 6;
      final refreshed = module.refresh(silent: true);
      await tester.pump();
      unawaited(module.refresh(silent: true));
      await tester.pump(const Duration(seconds: 6));
      expect(port.reads, hasLength(4));
      expect(port.reads.last.search, 'new');
      expect(module.projection.value.query?.search, 'new');
      for (var page = 3; page <= 6; page++) {
        await tester.pump(const Duration(seconds: 6));
      }
      await refreshed;
      expect(port.summaryReads, [1, 2, 3, 4, 5, 6]);
      expect(module.realtimeSummary.value.query?.search, isEmpty);
      expect(module.realtimeSummary.value.members, hasLength(300));
      expect(module.realtimeSummary.value.members.first.runtimeExpired, isTrue);
      expect(module.projection.value.members.first.runtimeExpired, isFalse);
      module.dispose();
    },
  );

  testWidgets('hint during inserted read waits for one more summary page', (
    tester,
  ) async {
    final port = _PagingPort()..holdInserted = true;
    final module = createOfficialFleetMembersModule(
      port,
      now: tester.binding.clock.now,
    );
    addTearDown(module.dispose);
    final opened = module.open(query.sourceRef);
    await tester.pump();
    unawaited(module.refresh(silent: true));
    await tester.pump(const Duration(seconds: 6));
    expect(port.reads, hasLength(2));
    unawaited(module.refresh(silent: true));
    port.inserted.complete(port.snapshot(query, presence: 'online'));
    await tester.pump();
    expect(port.reads, hasLength(2));
    expect(port.summaryReads, [2, 3]);
    await tester.pump(const Duration(seconds: 6));
    expect(port.reads, hasLength(3));
    expect(port.summaryReads, [2, 3, 4]);
    module.dispose();
    await tester.pump(const Duration(seconds: 6));
    await opened;
  });

  testWidgets(
    '15-second hints interleave directory reads without restarting six-page summary',
    (tester) async {
      final port = _PagingPort();
      final module = createOfficialFleetMembersModule(
        port,
        now: tester.binding.clock.now,
      );
      addTearDown(module.dispose);
      final expiredFrames = <bool>[];
      module.projection.addListener(() {
        expiredFrames.add(
          module.projection.value.members.any((row) => row.runtimeExpired),
        );
      });
      final opened = module.open(query.sourceRef);
      await tester.pump();
      final hints = Timer.periodic(const Duration(seconds: 15), (_) {
        unawaited(module.refresh(silent: true));
      });
      addTearDown(hints.cancel);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 3));
      expect(port.reads, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
      expect(
        port.reads,
        hasLength(2),
      ); // Page 4 completed at t=18, before page 5.
      expect(port.summaryReads, [2, 3, 4, 5]);
      expect(
        module.projection.value.lastReadAtUtc,
        tester.binding.clock.now().toUtc(),
      );
      expect(
        module.projection.value.members.first.presence,
        OfficialFleetMemberPresence.online,
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 6));
      await opened;
      hints.cancel();
      expect(port.reads, hasLength(3));
      expect(port.summaryReads, [2, 3, 4, 5, 6]);
      expect(module.realtimeSummary.value.members, hasLength(300));
      expect(
        module.realtimeSummary.value.members
            .map((row) => row.memberRef)
            .toSet(),
        hasLength(300),
      );
      final first = module.realtimeSummary.value.members.singleWhere(
        (row) => row.memberRef == 'a' * 64,
      );
      expect(first.presence, OfficialFleetMemberPresence.online);
      expect(first.runtimeExpired, isFalse);
      expect(
        module.realtimeSummary.value.lastReadAtUtc,
        tester.binding.clock.now().toUtc(),
      );
      expect(expiredFrames, isNot(contains(true)));
      // The replaced first page's timestamp, rather than its original t=0 read,
      // must also drive summary expiry after publishing at t=30.
      await tester.pump(const Duration(seconds: 1));
      expect(
        module.realtimeSummary.value.members
            .singleWhere((row) => row.memberRef == 'a' * 64)
            .runtimeExpired,
        isFalse,
      );
      module.dispose();
    },
  );

  for (final change in ['search', 'reset', 'dispose']) {
    testWidgets('late inserted directory read is discarded after $change', (
      tester,
    ) async {
      final port = _PagingPort()..holdInserted = true;
      final module = createOfficialFleetMembersModule(
        port,
        now: tester.binding.clock.now,
      );
      addTearDown(module.dispose);
      final opened = module.open(query.sourceRef);
      await tester.pump();
      unawaited(module.refresh(silent: true));
      await tester.pump(const Duration(seconds: 6));
      expect(port.reads, hasLength(2));
      var notifications = 0;
      module.projection.addListener(() => notifications++);
      module.realtimeSummary.addListener(() => notifications++);
      switch (change) {
        case 'search':
          port.pages = 1;
          await module.search('new');
          expect(module.projection.value.query?.search, 'new');
        case 'reset':
          module.reset();
        case 'dispose':
          module.dispose();
      }
      final before = notifications;
      port.inserted.complete(port.snapshot(port.reads[1], presence: 'offline'));
      await tester.pump();
      await opened;
      expect(notifications, before);
      expect(port.summaryReads.where((page) => page > 2), isEmpty);
      if (change == 'reset') {
        expect(
          module.projection.value.availability,
          OfficialFleetMemberDirectoryAvailability.idle,
        );
        expect(module.realtimeSummary.value.members, isEmpty);
      }
      module.dispose();
    });
  }

  testWidgets('inserted failure retains the previous summary as failed', (
    tester,
  ) async {
    final port = _PagingPort()..pages = 1;
    final module = createOfficialFleetMembersModule(
      port,
      now: tester.binding.clock.now,
    );
    addTearDown(module.dispose);
    await module.open(query.sourceRef);
    expect(module.realtimeSummary.value.members, hasLength(50));
    port.pages = 6;
    port.insertedRead = 3;
    port.insertedFailure = 'transient';
    final refreshed = module.refresh(silent: true);
    await tester.pump();
    unawaited(module.refresh(silent: true));
    await tester.pump(const Duration(seconds: 6));
    await refreshed;
    expect(port.reads, hasLength(3));
    expect(port.summaryReads, [2]);
    expect(module.realtimeSummary.value.members, hasLength(50));
    expect(module.realtimeSummary.value.refreshFailed, isTrue);
    expect(
      module.realtimeSummary.value.members.every(
        (row) => row.profileTargetRef == null,
      ),
      isTrue,
    );
    module.dispose();
  });

  for (final failure in ['transient', 'forbidden', 'throw']) {
    testWidgets(
      'inserted $failure failure aborts summary and preserves retry behavior',
      (tester) async {
        final port = _PagingPort()..insertedFailure = failure;
        final module = createOfficialFleetMembersModule(
          port,
          now: tester.binding.clock.now,
        );
        addTearDown(module.dispose);
        final opened = module.open(query.sourceRef);
        await tester.pump();
        unawaited(module.refresh(silent: true));
        await tester.pump(const Duration(seconds: 6));
        await opened;
        expect(port.reads, hasLength(2));
        expect(port.summaryReads, [2]);
        expect(
          module.realtimeSummary.value.availability,
          isNot(OfficialFleetMemberDirectoryAvailability.available),
        );
        if (failure == 'transient') {
          expect(module.projection.value.refreshFailed, isTrue);
          expect(
            module.projection.value.members.every(
              (row) => row.profileTargetRef == null,
            ),
            isTrue,
          );
        } else {
          expect(
            module.projection.value.availability,
            OfficialFleetMemberDirectoryAvailability.unavailable,
          );
        }
        await tester.pump(const Duration(seconds: 5));
        expect(port.reads, hasLength(failure == 'forbidden' ? 2 : 3));
        module.dispose();
        await tester.pump(const Duration(seconds: 6));
      },
    );
  }
}

final class _PagingPort
    implements
        OfficialFleetMembersPort,
        OfficialFleetMembersSummaryPort,
        OfficialFleetMembersActivityPort {
  final reads = <OfficialFleetMemberDirectoryQuery>[];
  final summaryReads = <int>[];
  final inserted = Completer<OfficialFleetMemberDirectorySnapshot>();
  final initial = Completer<OfficialFleetMemberDirectorySnapshot>();
  bool holdInitial = false;
  bool holdInserted = false;
  String? insertedFailure;
  int insertedRead = 2;
  int pages = 6;

  OfficialFleetMemberDirectorySnapshot snapshot(
    OfficialFleetMemberDirectoryQuery request, {
    String presence = 'inGame',
  }) {
    final payload = runtimePage(presence: presence);
    final template = Map<String, Object?>.from(
      (payload['members'] as List).single as Map,
    );
    final totalPages = request.search.isEmpty ? pages : 1;
    String reference(int index) => request.pageNumber == 1 && index == 0
        ? 'a' * 64
        : (request.pageNumber * 50 + index).toRadixString(16).padLeft(64, '0');
    payload.addAll({
      'search': request.search,
      'pageNumber': request.pageNumber,
      'pageSize': request.pageSize,
      'totalCount': totalPages * 50,
      'totalPages': totalPages,
      'members': [
        for (var i = 0; i < 50; i++)
          {
            ...template,
            'memberRef': reference(i),
            'profileTargetRef': reference(i),
          },
      ],
    });
    return parseOfficialFleetMembers(payload, request, runtime: true);
  }

  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery request,
  ) async {
    reads.add(request);
    if (reads.length == 1 && holdInitial) return initial.future;
    if (reads.length == insertedRead) {
      if (holdInserted) return inserted.future;
      if (insertedFailure == 'throw') throw StateError('synthetic failure');
      if (insertedFailure != null) {
        return OfficialFleetMemberDirectorySnapshot.unavailable(
          query: request,
          failureKey: insertedFailure == 'transient'
              ? 'officialFleet.members.error.transient'
              : 'officialFleet.members.error.forbidden',
          transientFailure: insertedFailure == 'transient',
        );
      }
    }
    return snapshot(request, presence: reads.length == 1 ? 'inGame' : 'online');
  }

  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery request,
  ) async {
    summaryReads.add(request.pageNumber);
    if (request.pageNumber > 1) {
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    return snapshot(request);
  }

  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Stream<void> get runtimeChanges => const Stream.empty();
  @override
  Stream<void> get runtimeScopeInvalidations => const Stream.empty();
  @override
  void setRuntimeActivityVisible(bool visible) {}
  @override
  void retireRuntimeActivity() {}
  @override
  Future<void> close() async {}
}

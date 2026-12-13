import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_sidebar_status.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_reads.dart';

import 'community_workspace_test.dart';

// build112 feedback + 调度 11-24: the sidebar shows online counts without the
// user entering each organization; rounds are sequential, capped and paced.
void main() {
  String ref(int i) => i.toRadixString(16).padLeft(32, '0');
  final targets = [for (var i = 1; i <= 10; i++) ref(i)];

  ({
    CommunityWorkspaceReads reads,
    WorkspaceTestPort port,
    List<String> calls,
    void Function(Duration) advance,
    int Function() maxRunning,
  })
  setUpRound() {
    var clock = DateTime.utc(2026, 11, 24, 8);
    final reads = CommunityWorkspaceReads(() => clock);
    final port = WorkspaceTestPort();
    addTearDown(port.changes.close);
    addTearDown(reads.sidebarPresence.dispose);
    final calls = <String>[];
    var running = 0, maxRunning = 0;
    port.reader = (target, query, offset) async {
      calls.add(target);
      running++;
      if (running > maxRunning) maxRunning = running;
      await Future<void>.delayed(Duration.zero);
      running--;
      return CommunityWorkspace.parse(
        workspacePayload(target: target)
          ..['fetchedAt'] = clock.toIso8601String(),
      );
    };
    return (
      reads: reads,
      port: port,
      calls: calls,
      advance: (d) => clock = clock.add(d),
      maxRunning: () => maxRunning,
    );
  }

  test('a round reads at most eight organizations, one at a time', () async {
    final r = setUpRound();
    await r.reads.presenceRound(r.port, targets, () => true);
    expect(r.calls, targets.take(8).toList());
    expect(r.maxRunning(), 1);
    expect(r.reads.sidebarPresence.count(ref(1)), (inGame: 1, online: 1));
  });

  test(
    'without a push the next round waits five minutes; counts stay',
    () async {
      final r = setUpRound();
      await r.reads.presenceRound(r.port, targets, () => true);
      r.advance(const Duration(minutes: 4, seconds: 59));
      expect(await r.reads.presenceRound(r.port, targets, () => true), isFalse);
      expect(r.calls.length, 8);
      // Between rounds the count stays fresh (调度 11-28: "稍前" showed
      // between rounds when freshness was shorter than the round interval).
      expect(r.reads.sidebarPresence.count(ref(1)), (inGame: 1, online: 1));
      expect(r.reads.sidebarPresence.isStale(ref(1)), isFalse);
      r.advance(const Duration(seconds: 1));
      expect(await r.reads.presenceRound(r.port, targets, () => true), isTrue);
      expect(r.calls.length, 16);
    },
  );

  test('freshness is one fallback round plus a minute', () {
    expect(
      CommunitySidebarPresence.freshness,
      CommunityWorkspaceReads.presenceRoundInterval +
          const Duration(minutes: 1),
    );
  });

  test('a count stays fresh until its turn comes round again', () async {
    // Ten organizations rotate over two rounds: twelve minutes of freshness.
    final r = setUpRound();
    await r.reads.presenceRound(r.port, targets, () => true);
    r.advance(const Duration(minutes: 11, seconds: 59));
    expect(r.reads.sidebarPresence.isStale(ref(1)), isFalse);
    r.advance(const Duration(seconds: 1));
    expect(r.reads.sidebarPresence.isStale(ref(1)), isTrue);
    // Up to eight organizations fit one round: six minutes.
    final few = setUpRound();
    await few.reads.presenceRound(
      few.port,
      targets.take(8).toList(),
      () => true,
    );
    few.advance(const Duration(minutes: 5, seconds: 59));
    expect(few.reads.sidebarPresence.isStale(ref(1)), isFalse);
    few.advance(const Duration(seconds: 1));
    expect(few.reads.sidebarPresence.isStale(ref(1)), isTrue);
  });

  test('after a push the next round may start 60 seconds later', () async {
    final r = setUpRound();
    await r.reads.presenceRound(r.port, targets, () => true);
    r.advance(const Duration(seconds: 59));
    expect(
      await r.reads.presenceRound(
        r.port,
        targets,
        () => true,
        minInterval: CommunityWorkspaceReads.presenceRoundHintInterval,
      ),
      isFalse,
    );
    r.advance(const Duration(seconds: 1));
    expect(
      await r.reads.presenceRound(
        r.port,
        targets,
        () => true,
        minInterval: CommunityWorkspaceReads.presenceRoundHintInterval,
      ),
      isTrue,
    );
    expect(r.calls.length, 16);
  });

  test(
    'a failed read keeps the count as stale; lost access removes it',
    () async {
      final r = setUpRound();
      await r.reads.presenceRound(r.port, targets, () => true);
      expect(r.reads.sidebarPresence.isStale(ref(1)), isFalse);
      r.port.reader = (target, query, offset) async =>
          throw const CommunityFailure('unavailable');
      r.advance(const Duration(seconds: 11));
      await expectLater(
        r.reads.read(r.port, ref(1), '', 0),
        throwsA(isA<CommunityFailure>()),
      );
      expect(r.reads.sidebarPresence.count(ref(1)), (inGame: 1, online: 1));
      expect(r.reads.sidebarPresence.isStale(ref(1)), isTrue);
      r.port.reader = (target, query, offset) async =>
          throw const CommunityFailure('notAllowed');
      await expectLater(
        r.reads.read(r.port, ref(2), '', 0),
        throwsA(isA<CommunityFailure>()),
      );
      expect(r.reads.sidebarPresence.count(ref(2)), isNull);
    },
  );

  test(
    'a round stops when the window or sidebar is hidden and may restart',
    () async {
      final r = setUpRound();
      var visible = true;
      final round = r.reads.presenceRound(r.port, targets, () => visible);
      await Future<void>.delayed(Duration.zero);
      visible = false;
      await round;
      expect(r.calls.length, lessThan(8));
      visible = true;
      await r.reads.presenceRound(r.port, targets, () => visible);
      // The restart reuses the reads it already made (10 s snapshot).
      expect(r.calls, targets.take(8).toList());
    },
  );

  test(
    'concurrent sidebars share one round and an account change ends it',
    () async {
      final r = setUpRound();
      final first = r.reads.presenceRound(r.port, targets, () => true);
      await r.reads.presenceRound(r.port, targets, () => true);
      await Future<void>.delayed(Duration.zero);
      r.reads.clear();
      await first;
      expect(r.calls.length, lessThan(8));
      expect(r.reads.sidebarPresence.count(ref(1)), isNull);
    },
  );

  // Sidebar R1 (11-27).
  test('later rounds rotate past the first eight organizations', () async {
    final r = setUpRound();
    await r.reads.presenceRound(r.port, targets, () => true);
    r.advance(CommunityWorkspaceReads.presenceRoundInterval);
    await r.reads.presenceRound(r.port, targets, () => true);
    expect(r.calls.skip(8).toList(), [ref(9), ref(10), ...targets.take(6)]);
  });

  test('hinted rounds stay within the old hourly read ceiling', () async {
    final r = setUpRound();
    var started = 0;
    for (var minute = 0; minute < 60; minute++) {
      if (await r.reads.presenceRound(
        r.port,
        targets,
        () => true,
        minInterval: CommunityWorkspaceReads.presenceRoundHintInterval,
      )) {
        started++;
      }
      r.advance(const Duration(minutes: 1));
    }
    expect(started, CommunityWorkspaceReads.presenceRoundsPerHour);
    expect(
      r.calls.length,
      CommunityWorkspaceReads.presenceRoundsPerHour *
          CommunityWorkspaceReads.presenceRoundLimit,
    );
  });

  test('lost access on a search or later page removes the count', () async {
    for (final (query, offset) in [('pilot', 0), ('', 20)]) {
      final r = setUpRound();
      await r.reads.presenceRound(r.port, targets, () => true);
      r.port.reader = (target, query, offset) async =>
          throw const CommunityFailure('identityUnavailable');
      await expectLater(
        r.reads.read(r.port, ref(1), query, offset),
        throwsA(isA<CommunityFailure>()),
      );
      expect(r.reads.sidebarPresence.count(ref(1)), isNull);
      // Another failure of a search leaves the count alone.
      r.port.reader = (target, query, offset) async =>
          throw const CommunityFailure('unavailable');
      await expectLater(
        r.reads.read(r.port, ref(2), query, offset),
        throwsA(isA<CommunityFailure>()),
      );
      expect(r.reads.sidebarPresence.count(ref(2)), isNotNull);
      expect(r.reads.sidebarPresence.isStale(ref(2)), isFalse);
    }
  });

  test('an older snapshot does not overwrite a newer count', () {
    final at = DateTime.utc(2026, 11, 24, 8);
    final presence = CommunitySidebarPresence(() => at);
    addTearDown(presence.dispose);
    // Newer: nobody online. Older (30 s before), arriving later: one online.
    presence.observe(
      CommunityWorkspace.parse(
        workspacePayload(target: ref(1))
          ..['fetchedAt'] = at.toIso8601String()
          ..['members'] = const <Object?>[]
          ..['totalCount'] = 0
          ..['matchedCount'] = 0,
      ),
    );
    expect(presence.count(ref(1)), (inGame: 0, online: 0));
    presence.observe(
      CommunityWorkspace.parse(
        workspacePayload(target: ref(1))
          ..['fetchedAt'] = at
              .subtract(const Duration(seconds: 30))
              .toIso8601String(),
      ),
    );
    expect(presence.count(ref(1)), (inGame: 0, online: 0));
  });

  test('organizations gone from the joined list lose their counts', () {
    final at = DateTime.utc(2026, 11, 24, 8);
    final presence = CommunitySidebarPresence(() => at);
    addTearDown(presence.dispose);
    for (final target in [ref(1), ref(2)]) {
      presence.observe(
        CommunityWorkspace.parse(
          workspacePayload(target: target)
            ..['fetchedAt'] = at.toIso8601String(),
        ),
      );
    }
    var notified = 0;
    presence.addListener(() => notified++);
    presence.retain({ref(2)});
    expect(presence.count(ref(1)), isNull);
    expect(presence.count(ref(2)), isNotNull);
    expect(notified, 1);
  });

  // Sidebar R2 (11-27).
  test(
    'a read in flight when access is lost does not restore the count',
    () async {
      final r = setUpRound();
      final gate = Completer<void>();
      final reader = r.port.reader!;
      r.port.reader = (target, query, offset) async {
        if (query.isNotEmpty) throw const CommunityFailure('notAllowed');
        await gate.future;
        return reader(target, query, offset);
      };
      final first = r.reads.read(r.port, ref(1), '', 0);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        r.reads.read(r.port, ref(1), 'pilot', 0),
        throwsA(isA<CommunityFailure>()),
      );
      gate.complete();
      await expectLater(first, throwsA(isA<CommunityFailure>()));
      expect(r.reads.sidebarPresence.count(ref(1)), isNull);
    },
  );

  test('rounds stopped after reading still use the hourly budget', () async {
    final r = setUpRound();
    var started = 0;
    for (var minute = 0; minute < 60; minute++) {
      var reads = 0;
      final before = r.calls.length;
      if (await r.reads.presenceRound(
        r.port,
        targets,
        () => reads++ < 7,
        minInterval: CommunityWorkspaceReads.presenceRoundHintInterval,
      )) {
        started++;
      }
      expect(r.calls.length - before, lessThanOrEqualTo(7));
      r.advance(const Duration(minutes: 1));
    }
    expect(started, CommunityWorkspaceReads.presenceRoundsPerHour);
    expect(
      r.calls.length,
      lessThanOrEqualTo(
        CommunityWorkspaceReads.presenceRoundsPerHour *
            CommunityWorkspaceReads.presenceRoundLimit,
      ),
    );
  });
}

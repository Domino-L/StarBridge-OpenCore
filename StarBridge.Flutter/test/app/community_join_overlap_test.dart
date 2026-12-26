import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_join_answer.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_sharing_dialog.dart';

import '../features/settings/community_sharing_test.dart'
    show membershipTime, target;
import 'community_join_world.dart';
import 'community_sharing_flow_test.dart' show Harness;

const _earlier = '2026-01-01T00:00:00+00:00';
const _failed = CommunityHangarSharingOutcome('unknown');
const _accepted = CommunityHangarSharingOutcome('accepted');
const _changed = '没存上，已显示现在的设置。请重新选择。';

CommunitySharingScope _row(
  int fields, {
  String joinedAt = _earlier,
  bool hidden = false,
}) => CommunitySharingScope(
  code: 'B',
  joinedAt: joinedAt,
  fields: fields,
  administratorsCanView: false,
  allMembersCanView: true,
  memberOverrides: [if (hidden) singledOut('hidden', 0)],
);

/// What overlaps with one press: another choice of his, a try from before, the
/// end of the dialog, a file that cannot be read.
void main() {
  testWidgets('O1 the four items he saves off here meanwhile stay off, though '
      'they never had been chosen', (tester) async {
    final w = await JoinWorld.start(tester);
    expect(w.row, isNull);
    await w.tick('hangar', false);
    await w.tick('events', false);
    bool? saved;
    w.during(
      JoinMoment.readDirectory,
      () => w.port.pause = Future.any([
        w.h.controller.organizationPrivacy
            .save(w.joined.choice(fields: 0))
            .then((ok) => saved = ok),
        Future<void>.delayed(const Duration(seconds: 3)),
      ]),
    );
    await w.press('confirm');
    await w.wait(const Duration(seconds: 4));
    expect(saved, isTrue, reason: 'he switched them off here');
    expect(w.items, 0);
    expect(w.row, isNotNull);
    await w.close();
  });

  testWidgets('O1 and so they do when they were off before as well', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(0, joinedAt: membershipTime),
      pending: const PendingJoinChoice(scopeFields: 3),
    );
    await w.openUnsaved();
    var saved = 0;
    final page = w.h.controller.organizationPrivacy;
    Future<void> onAndOff() async {
      final row = w.row!;
      if (await page.save(row.copyWith(fields: 1))) saved++;
      if (await page.save(row)) saved++;
    }

    w.during(
      JoinMoment.readDirectory,
      () => w.port.pause = Future.any([
        onAndOff(),
        Future<void>.delayed(const Duration(seconds: 3)),
      ]),
    );
    await w.press('confirm');
    await w.wait(const Duration(seconds: 4));
    expect(saved, 2, reason: 'on, and off again');
    expect(w.items, 0);
    await w.close();
  });

  testWidgets('O2 the four items that had to wait are not sent once the '
      'dialog has ended', (tester) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, hidden: true),
      members: {'hidden': membershipTime},
    );
    await w.tick('1', true);
    final read = Completer<void>();
    w.during(JoinMoment.readMembers, () {
      w.port.statusPause = read.future;
      unawaited(w.h.controller.refreshPublication());
    });
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(w.meanwhilePending, isFalse);
    expect(w.items, 0);
    w.h.ready = false;
    w.h.flow.wake();
    await tester.pump();
    read.complete();
    await w.settle();
    expect(w.asked, isFalse);
    expect(w.items, 0);
    await w.close();
  });

  testWidgets('O3 activity is not sent once the dialog has ended', (
    tester,
  ) async {
    Future<JoinWorld> confirmed(int endsAt) async {
      final w = await JoinWorld.start(tester, row: _row(3));
      await w.tick('1', true);
      await w.tick('events', true);
      w.activity.requests.clear();
      w.activity.onRequest = (_) {
        if (w.activity.requests.length != endsAt) return;
        w.h.ready = false;
        w.h.flow.wake();
      };
      await w.press('confirm');
      return w;
    }

    var w = await confirmed(-1);
    expect(w.sharesActivity, isTrue);
    final save = w.activity.requests.indexOf('eventSharing.save');
    expect(w.activity.requests[save - 1], 'account.getCurrent');
    await w.close();
    // The last thing asked before it is sent.
    w = await confirmed(save);
    expect(w.asked, isFalse);
    expect(w.sharesActivity, isFalse);
    expect(w.activity.writes, isEmpty);
    await w.close();
  });

  for (final restarts in [false, true]) {
    testWidgets('O4 a try from before never takes away what he has refused '
        'since: restarts $restarts', (tester) async {
      final w = await JoinWorld.start(
        tester,
        row: _row(3),
        shipsOn: true,
        activityOn: true,
      );
      await w.tick('1', true);
      await w.tick('hangar', true);
      await w.tick('events', false);
      w.activityFails = true;
      await w.press('confirm');
      expect((w.items, w.sharesShips, w.sharesActivity), (1, true, true));
      expect(w.written?.events?.effectiveTypes, 0);
      final answer = Completer<void>();
      w.activityPause = answer.future;
      for (var i = 0; i < 60 && w.activityPause != null; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(w.activityPause, isNull, reason: 'it is being tried again');
      // Saved elsewhere meanwhile, activity is still on there, and the second
      // attempt to switch it off fails as well.
      w.activityElsewhere(true);
      await tester.tap(find.byKey(const Key('community-sharing-none')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(w.written?.scopeFields, 0);
      expect(w.written?.hangar, isFalse);
      void written() {
        expect(w.items == 0 || w.written?.scopeFields == 0, isTrue);
        expect(!w.sharesShips || w.written?.hangar == false, isTrue);
        expect(
          !w.sharesActivity || w.written?.events?.effectiveTypes == 0,
          isTrue,
        );
      }

      answer.complete();
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 1));
        written();
      }
      w.activityFails = false;
      if (restarts) await w.restart();
      for (var i = 0; i < 4; i++) {
        await w.wait(const Duration(minutes: 1));
        written();
      }
      expect(w.seen, isEmpty);
      await w.close();
    });
  }

  group('O5 a file that cannot be read just now', () {
    Future<JoinWorld> held(WidgetTester tester) async {
      final w = await JoinWorld.start(tester, row: _row(3), shipsOn: true);
      w.store.replace(w.owner, {
        ('a', membershipTime): const PendingJoinChoice(hangar: false),
      });
      expect(w.ships.selected, contains('A'));
      w.holdChoices();
      await w.restart();
      return w;
    }

    testWidgets('is not taken for empty', (tester) async {
      final w = await held(tester);
      await w.tick('1', true);
      await w.tick('hangar', true);
      await w.press('confirm');
      expect(w.items, 0, reason: 'nothing is shared that is not written down');
      expect(w.asked, isTrue);
      w.releaseChoices();
      await w.press('confirm');
      expect(w.items, 1);
      expect(w.asked, isFalse);
      await w.restart();
      await w.wait(const Duration(minutes: 1));
      expect(w.ships.selected, {'B'});
      await w.close();
    });

    testWidgets('is read as soon as it can be', (tester) async {
      final w = await held(tester);
      await w.press('later');
      w.releaseChoices();
      await w.wait(const Duration(minutes: 1));
      await w.wait(const Duration(minutes: 1));
      expect(w.ships.selected, {'B'});
      await w.close();
    });

    testWidgets('does not keep him from switching off, and is not lost by it', (
      tester,
    ) async {
      final w = await held(tester);
      w.ships.outcome = _failed;
      await w.press('none');
      expect(w.items, 0);
      expect(w.sharesShips, isTrue);
      w.releaseChoices();
      await w.wait(const Duration(minutes: 1));
      expect(w.written?.hangar, isFalse);
      await w.restart();
      w.ships.outcome = _accepted;
      await w.wait(const Duration(minutes: 1));
      await w.wait(const Duration(minutes: 1));
      expect(w.ships.selected, isEmpty);
      await w.close();
    });
  });

  testWidgets('O6 one broken line in the file costs only that line', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester, row: _row(3), shipsOn: true);
    w.store.replace(w.owner, {
      ('a', membershipTime): const PendingJoinChoice(hangar: false),
      ('c', membershipTime): const PendingJoinChoice(hangar: false),
    });
    final data = jsonDecode(w.store.file.readAsStringSync()) as Map;
    (data['choices'] as List).insert(0, {'code': 'x', 'joinedAt': 5});
    ((data['choices'] as List)[2] as Map)['events'] = 'broken';
    w.store.file.writeAsStringSync(jsonEncode(data));
    await w.restart();
    await w.wait(const Duration(minutes: 1));
    expect(w.ships.selected, {'B'});
    await w.close();
  });

  for (final readable in [true, false]) {
    testWidgets('O7 activity narrowed elsewhere at the last moment is not '
        'widened by a second press: read at once $readable', (tester) async {
      final w = await JoinWorld.start(tester, row: _row(3));
      w.activityElsewhere(true, types: 15);
      await w.restart();
      await w.tick('1', true);
      await w.tick('event-life', true);
      w.during(JoinMoment.saveActivity, () {
        w.activityElsewhere(true, types: 1);
        if (!readable) w.activity.eventsFailure = 'events.unavailable';
      });
      await w.press('confirm');
      expect(w.meanwhilePending, isFalse);
      expect(w.activityTypes, 1);
      expect(w.asked, isTrue);
      if (!readable) {
        w.activity.eventsFailure = null;
        await w.press('confirm');
      }
      expect(w.activityTypes, 1);
      expect(w.asked, isTrue);
      expect(w.ticked('event-presence'), isTrue);
      expect(w.ticked('event-server'), isFalse);
      expect(w.ticked('event-life'), isFalse);
      expect(w.says('选择已保留'), isFalse);
      expect(w.says(_changed), isTrue);
      expect(w.says('其他设备'), isFalse);
      await w.close();
    });
  }

  testWidgets('O8 what is shown as it is now is not called kept', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(0, joinedAt: membershipTime),
      pending: const PendingJoinChoice(scopeFields: 3),
    );
    await w.openUnsaved();
    w.during(
      JoinMoment.readDirectory,
      () => w.elsewhere((row) => row.copyWith(fields: 1)),
    );
    await w.press('confirm');
    expect(w.asked, isTrue);
    expect(w.ticked('1'), isTrue);
    expect(w.ticked('2'), isFalse);
    expect(w.says('共享范围 · 未能保存，选择已保留'), isFalse);
    expect(w.says(_changed), isTrue);
    expect(w.says('其他设备'), isFalse);
    await w.close();
  });

  testWidgets('O9 what he changes again is not called saved any more', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester, row: _row(3));
    w.ships.outcome = _failed;
    w.activityFails = true;
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.tick('events', true);
    await w.press('confirm');
    expect(w.says('共享范围 · 已保存'), isTrue);
    expect(w.says('个人机库 · '), isTrue);
    await w.tick('8');
    expect(w.says('共享范围 · 已保存'), isFalse);
    expect(w.says('个人机库 · '), isTrue);
    await w.tick('hangar');
    expect(w.says('个人机库 · '), isFalse);
    expect(w.says('协作活动事件 · '), isTrue);
    await w.tick('event-life');
    expect(w.says('协作活动事件 · '), isFalse);
    await w.close();
  });

  testWidgets('O10 an error is not called saved where only the rest is asked', (
    tester,
  ) async {
    final h = await Harness.create(tester);
    unawaited(
      showDialog<void>(
        context: h.key.currentContext!,
        builder: (_) => CommunitySharingDialog(
          target: target('B'),
          offersHangar: true,
          shown: () => JoinShown(target('B').choice(fields: 1), locked: true),
          onConfirm: (_, _) => throw StateError('fixture'),
        ),
      ),
    );
    await h.settle(tester);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(find.byType(CommunitySharingDialog), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    expect(find.textContaining('个人机库 · 未能保存'), findsOneWidget);
    Navigator.of(h.key.currentContext!).pop();
    await h.dispose(tester);
  });

  for (var failing = 1; failing <= 4; failing++) {
    testWidgets('O11 activity narrowed elsewhere is not widened by a second '
        'press when only read $failing after it fails', (tester) async {
      final w = await JoinWorld.start(tester, row: _row(3));
      w.activityElsewhere(true, types: 15);
      await w.restart();
      await w.tick('1', true);
      await w.tick('event-life', true);
      w.during(JoinMoment.saveActivity, () {
        w.activityElsewhere(true, types: 1);
        var reads = 0;
        w.activity.onRequest = (name) {
          if (name != 'eventSharing.read') return;
          w.activity.eventsFailure = ++reads == failing
              ? 'events.unavailable'
              : null;
        };
      });
      await w.press('confirm');
      expect(w.meanwhilePending, isFalse);
      w.activity
        ..onRequest = null
        ..eventsFailure = null;
      expect(w.asked, isTrue);
      // Shown after the first press, or else after the second.
      if (w.ticked('event-life')) await w.press('confirm');
      expect(w.activityTypes, 1);
      expect(w.asked, isTrue);
      expect(w.ticked('event-presence'), isTrue);
      expect(w.ticked('event-life'), isFalse);
      expect(w.says(_changed), isTrue);
      await w.press('confirm');
      expect(w.activityTypes, 1);
      await w.close();
    });
  }

  for (var failing = 2; failing <= 4; failing++) {
    testWidgets('O11 ships taken back elsewhere are not shared by a second '
        'press when only read $failing fails', (tester) async {
      final w = await JoinWorld.start(tester, row: _row(3), shipsOn: true);
      await w.tick('1', true);
      await w.tick('hangar', true);
      final reached = w.ships.reached;
      var reads = 0;
      w.ships.reached = (moment) {
        reached?.call(moment);
        if (moment != JoinMoment.readShips) return;
        if (++reads == 2) w.shipsElsewhere(false);
        w.ships.readable = reads != failing;
      };
      await w.press('confirm');
      expect(reads, greaterThanOrEqualTo(2));
      w.ships
        ..reached = reached
        ..readable = true;
      expect(w.asked, isTrue);
      if (w.ticked('hangar')) await w.press('confirm');
      expect(w.sharesShips, isFalse);
      expect(w.asked, isTrue);
      expect(w.ticked('hangar'), isFalse);
      expect(w.says(_changed), isTrue);
      await w.press('confirm');
      expect(w.sharesShips, isFalse);
      await w.close();
    });
  }

  for (final lane in ['events', 'hangar']) {
    for (var failing = 1; failing <= 3; failing++) {
      testWidgets('O11 $lane taken back elsewhere before he pressed is not '
          'shared by a second press when only read $failing fails', (
        tester,
      ) async {
        final w = await JoinWorld.start(tester, row: _row(3), shipsOn: true);
        w.activityElsewhere(true, types: 15);
        await w.restart();
        await w.tick('1', true);
        await w.tick('hangar', lane == 'hangar');
        if (lane == 'events') await w.tick('event-life', true);
        w.activityElsewhere(true, types: 1);
        w.shipsElsewhere(false);
        final reached = w.ships.reached;
        var reads = 0;
        w.ships.reached = (moment) {
          reached?.call(moment);
          if (lane != 'hangar' || moment != JoinMoment.readShips) return;
          w.ships.readable = ++reads != failing;
        };
        w.activity.onRequest = (name) {
          if (lane != 'events' || name != 'eventSharing.read') return;
          w.activity.eventsFailure = ++reads == failing
              ? 'events.unavailable'
              : null;
        };
        await w.press('confirm');
        expect(reads, greaterThanOrEqualTo(1));
        w.ships
          ..reached = reached
          ..readable = true;
        w.activity
          ..onRequest = null
          ..eventsFailure = null;
        final part = lane == 'hangar' ? 'hangar' : 'event-life';
        expect(w.asked, isTrue);
        if (w.ticked(part)) await w.press('confirm');
        expect(lane == 'hangar' ? w.sharesShips : w.activityTypes > 1, isFalse);
        expect(w.asked, isTrue);
        expect(w.ticked(part), isFalse);
        await w.close();
      });
    }
  }

  testWidgets('O12 activity saved by this press and narrowed elsewhere before '
      'it ended is not widened by the next', (tester) async {
    final w = await JoinWorld.start(tester, row: _row(3));
    w.activityElsewhere(true, types: 15);
    await w.restart();
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.tick('event-life', true);
    w.ships.outcome = _failed;
    w.during(JoinMoment.saveShips, () => w.activityElsewhere(true, types: 1));
    await w.press('confirm');
    expect(w.meanwhilePending, isFalse);
    expect(w.asked, isTrue);
    await w.press('confirm');
    expect(w.activityTypes, 1);
    expect(w.ticked('event-life'), isFalse);
    await w.close();
  });
}

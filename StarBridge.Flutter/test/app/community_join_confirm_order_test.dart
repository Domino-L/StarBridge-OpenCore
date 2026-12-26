import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import '../features/settings/community_sharing_test.dart' show membershipTime;
import 'community_join_world.dart';

const _failed = CommunityHangarSharingOutcome('unknown');
const _accepted = CommunityHangarSharingOutcome('accepted');
const _earlier = '2026-01-01T00:00:00+00:00';
const _all = EventSharingChoice(
  enabled: true,
  selectedTypes: EventSharingChoice.allTypes,
);

CommunitySharingScope _row(
  int fields, {
  String joinedAt = membershipTime,
  List<(String, String, int)> people = const [],
}) => CommunitySharingScope(
  code: 'B',
  joinedAt: joinedAt,
  fields: fields,
  administratorsCanView: false,
  allMembersCanView: true,
  memberOverrides: [
    for (final (person, since, fields) in people)
      singledOut(person, fields, since: since),
  ],
);

/// What happens between his press and each answer to it, step by step.
void main() {
  for (final drawn in [true, false]) {
    testWidgets(
      'C-A ships switched off here before the first answer stay off: read when drawn $drawn',
      (tester) async {
        final w = await JoinWorld.start(
          tester,
          row: _row(3, joinedAt: _earlier),
          shipsOn: true,
          shipsReadable: drawn,
        );
        w.ships.readable = true;
        final switchOff = await w.shipsPage();
        await w.tick('1', true);
        await w.tick('hangar', true);
        w.during(
          JoinMoment.readShips,
          () => w.ships.pause = Future.any([
            switchOff(),
            Future<void>.delayed(const Duration(seconds: 3)),
          ]),
        );
        await w.press('confirm');
        expect(w.meanwhilePending, isFalse);
        expect(w.sharesShips, isFalse);
        expect(w.asked, isTrue);
        expect(w.ticked('hangar'), isFalse, reason: 'as it is now');
        expect(w.written?.hangar, isNot(true));
        await w.wait(const Duration(seconds: 3));
        await w.close();
      },
    );
  }

  testWidgets('C-B activity narrowed here before the first answer stays so', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      activityOn: true,
    );
    const few = EventSharingChoice(enabled: true, selectedTypes: 1);
    await w.activity.controller.refresh();
    await w.settle();
    await w.tick('1', true);
    await w.tick('events', true);
    w.during(
      JoinMoment.readDirectory,
      () => w.port.pause = w.activity.controller.saveChoices({'B': few}),
    );
    await w.press('confirm');
    expect(w.meanwhilePending, isFalse);
    expect(w.activityTypes, 1);
    expect(w.asked, isTrue);
    await w.close();
  });

  for (final moment in [JoinMoment.readDirectory, JoinMoment.saveItems]) {
    testWidgets('C-C four items chosen elsewhere at ${moment.name} are kept', (
      tester,
    ) async {
      final w = await JoinWorld.start(
        tester,
        row: _row(0),
        pending: const PendingJoinChoice(scopeFields: 3),
      );
      await w.openUnsaved();
      w.during(moment, () => w.elsewhere((row) => row.copyWith(fields: 1)));
      await w.press('confirm');
      expect(w.meanwhilePending, isFalse);
      expect(w.items, 1);
      expect(w.asked, isTrue);
      expect(w.says('共享范围 · 已保存'), isFalse);
      await w.close();
    });
  }

  testWidgets('C-D what comes back is switched off, with nothing pressed', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      shipsOn: true,
      shipsAvailable: false,
    );
    await w.press('none');
    if (w.asked) await w.press('later');
    final reads = w.ships.reads;
    await w.wait(const Duration(minutes: 10));
    expect(w.ships.reads, reads, reason: 'nothing is asked while it is away');
    w.ships.available = true;
    await w.wait(const Duration(minutes: 5));
    expect(w.sharesShips, isFalse);
    await w.close();
  });

  testWidgets('C-E a refusal is taken over after a restart', (tester) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      activityOn: true,
      shipsOn: true,
    );
    w.ships.outcome = _failed;
    w.activityFails = true;
    await w.press('none');
    expect(w.sharesActivity && w.sharesShips, isTrue);
    await w.restart();
    w.ships.outcome = _accepted;
    w.activityFails = false;
    await w.wait(const Duration(minutes: 1));
    await w.wait(const Duration(minutes: 1));
    expect(w.sharesActivity, isFalse);
    expect(w.sharesShips, isFalse);
    expect(w.written, isNull);
    await w.close();
  });

  testWidgets('C-F an open dialog does not hold up what is switched off', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      activityOn: true,
    );
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.tick('events', false);
    w.ships.outcome = _failed;
    w.activityFails = true;
    await w.press('confirm');
    expect(w.asked, isTrue);
    expect(w.sharesActivity, isTrue);
    w.activityFails = false;
    await w.wait(const Duration(minutes: 2));
    expect(w.asked, isTrue);
    expect(w.sharesActivity, isFalse);
    expect(w.sharesShips, isFalse);
    await w.close();
  });

  testWidgets('C-G a conflict never takes the refusal out of its file', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      activityOn: true,
    );
    final kept = <bool>[];
    w.during(JoinMoment.saveActivity, () {
      w.activityElsewhere(true);
      w.activity.beforeTargetsReply = () async {
        if (w.sharesActivity) {
          kept.add(w.written?.events?.effectiveTypes == 0);
        }
      };
    });
    await w.press('none');
    expect(w.meanwhilePending, isFalse);
    await w.wait(const Duration(minutes: 1));
    expect(kept, isNotEmpty);
    expect(kept, everyElement(isTrue));
    expect(w.sharesActivity, isFalse);
    expect(w.written, isNull);
    await w.close();
  });

  testWidgets('C-H a refusal not written yet is written later', (tester) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3),
      shipsOn: true,
      pending: const PendingJoinChoice(scopeFields: 7, hangar: true),
    );
    await w.openUnsaved();
    w.choicesWritable = false;
    w.ships.outcome = _failed;
    await w.press('none');
    expect(w.written?.hangar, isTrue, reason: 'the file could not be written');
    expect(w.asked, isTrue);
    await w.press('later');
    w.choicesWritable = true;
    await w.wait(const Duration(minutes: 1));
    expect(w.written?.hangar, isFalse);
    await w.restart();
    w.ships.outcome = _accepted;
    await w.wait(const Duration(minutes: 2));
    expect(w.sharesShips, isFalse);
    await w.close();
  });

  testWidgets('C-H nothing is shared that could not be written down', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester, row: _row(3, joinedAt: _earlier));
    await w.tick('1', true);
    await w.tick('hangar', true);
    w.choicesWritable = false;
    await w.press('confirm');
    expect(w.seen, isEmpty);
    expect(w.asked, isTrue);
    w.choicesWritable = true;
    await w.press('confirm');
    expect(w.items, 1);
    expect(w.sharesShips, isTrue);
    expect(w.asked, isFalse);
    await w.close();
  });

  testWidgets('C-I ships never read are not called switched off', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      shipsOn: true,
      shipsAvailable: false,
    );
    await w.press('none');
    expect(w.asked, isTrue);
    expect(find.text('个人机库 · 没存上，稍后自动重试'), findsOneWidget);
    expect(w.written?.hangar, isFalse);
    await w.close();
  });

  for (final (name, since, now, sees) in [
    ('C-J the seventh digit', '.1234561+00:00', '.1234569+00:00', false),
    ('C-K the same moment as Z', '.1234561+00:00', '.1234561Z', true),
  ]) {
    testWidgets('$name tells whether somebody joined again', (tester) async {
      const second = '2026-09-02T00:00:00';
      final w = await JoinWorld.start(
        tester,
        row: _row(0, people: [('named', '$second$since', 1)]),
        members: {'named': '$second$now'},
        pending: const PendingJoinChoice(scopeFields: 3),
      );
      await w.openUnsaved();
      await w.press('confirm');
      expect(w.asked, isFalse);
      expect(w.items, 3);
      expect(w.seen.contains('named:1'), sees);
      expect(w.seen.contains('named:2'), isFalse);
      await w.close();
    });
  }

  testWidgets('C-K another offset is the same moment', (tester) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(0, people: [('named', '2026-09-02T08:00:00+08:00', 1)]),
      members: {'named': '2026-09-02T00:00:00+00:00'},
      pending: const PendingJoinChoice(scopeFields: 3),
    );
    await w.openUnsaved();
    await w.press('confirm');
    expect(w.items, 3);
    expect(w.seen, contains('named:1'));
    await w.close();
  });

  testWidgets('C-L what is so already is saved, and not written again', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester, row: _row(3, joinedAt: _earlier));
    await w.tick('1', true);
    await w.tick('hangar', true);
    w.during(JoinMoment.saveItems, () => w.shipsElsewhere(true));
    await w.press('confirm');
    expect(w.meanwhilePending, isFalse);
    expect(w.asked, isFalse);
    expect(w.sharesShips, isTrue);
    expect(w.ships.writes, 0);
    await w.close();
  });

  testWidgets('C-M a late answer says nothing about the next membership', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      shipsOn: true,
    );
    w.during(JoinMoment.saveShips, w.rejoins);
    await w.press('none');
    expect(w.meanwhilePending, isFalse);
    await w.wait(const Duration(seconds: 6));
    expect(w.seen, isEmpty);
    expect(w.asked, isTrue, reason: 'asked about this membership');
    expect(w.written, isNull);
    expect(w.says('已保存'), isFalse);
    await w.close();
  });

  testWidgets('C-N what is switched off is left alone', (tester) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      shipsOn: true,
      activityOn: true,
    );
    await w.press('none');
    expect(w.asked, isFalse);
    expect(w.seen, isEmpty);
    final writes = (w.ships.writes, w.activity.writes.length, w.port.writes);
    await w.wait(const Duration(minutes: 20));
    expect((w.ships.writes, w.activity.writes.length, w.port.writes), writes);
    await w.close();
  });

  testWidgets('C-O a refusal is in its file before anything is read', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3),
      shipsOn: true,
      activityOn: true,
      pending: const PendingJoinChoice(
        scopeFields: 7,
        hangar: true,
        events: _all,
      ),
    );
    await w.openUnsaved();
    PendingJoinChoice? found;
    w.during(JoinMoment.readDirectory, () => found = w.written);
    await w.press('none');
    expect(w.meanwhilePending, isFalse);
    expect(found?.scopeFields, 0);
    expect(found?.hangar, isFalse);
    expect(found?.events?.effectiveTypes, 0);
    await w.close();
  });

  for (final lane in ['hangar', 'events']) {
    testWidgets(
      'C-R what another device stops before the first answer stays so: $lane',
      (tester) async {
        final w = await JoinWorld.start(
          tester,
          row: _row(3, joinedAt: _earlier),
          shipsOn: lane == 'hangar',
          activityOn: lane == 'events',
        );
        await w.tick('1', true);
        await w.tick('hangar', lane == 'hangar');
        await w.tick('events', lane == 'events');
        w.during(
          JoinMoment.readDirectory,
          () => lane == 'hangar'
              ? w.shipsElsewhere(false)
              : w.activityElsewhere(true, types: 1),
        );
        await w.press('confirm');
        expect(w.meanwhilePending, isFalse);
        expect(w.items, 1);
        expect(w.sharesShips, isFalse);
        expect(w.activityTypes, lane == 'events' ? 1 : 0);
        expect(w.asked, isTrue);
        if (lane == 'hangar') {
          expect(w.ticked('hangar'), isFalse);
          await w.tick('hangar', true);
        } else {
          expect(w.ticked('event-server'), isFalse);
          await w.tick('event-server', true);
        }
        await w.press('confirm');
        expect(w.asked, isFalse);
        if (lane == 'hangar') expect(w.sharesShips, isTrue);
        if (lane == 'events') expect(w.activityTypes, 3);
        await w.close();
      },
    );
  }

  testWidgets('C-P activity ticked again after it was switched off is shared', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      activityOn: true,
    );
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.tick('events', false);
    w.ships.outcome = _failed;
    await w.press('confirm');
    expect(w.sharesActivity, isFalse);
    w.ships.outcome = _accepted;
    await w.tick('events', true);
    await w.press('confirm');
    expect(w.asked, isFalse);
    expect(w.sharesActivity, isTrue);
    expect(w.sharesShips, isTrue);
    await w.close();
  });

  testWidgets(
    'C-Q ships are switched off though the four items are not saved',
    (tester) async {
      final w = await JoinWorld.start(
        tester,
        row: _row(3, joinedAt: _earlier),
        shipsOn: true,
      );
      await w.tick('1', true);
      await w.tick('hangar', false);
      w.port.failSave = true;
      await w.press('confirm');
      expect(w.items, 0);
      expect(w.sharesShips, isFalse);
      expect(w.asked, isTrue);
      await w.close();
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import '../features/settings/community_sharing_test.dart'
    show membershipTime, target;
import 'community_join_world.dart';

const _failed = CommunityHangarSharingOutcome('unknown');
const _accepted = CommunityHangarSharingOutcome('accepted');
const _later = '2026-10-01T00:00:00+00:00';

CommunitySharingScope _row(
  int fields, {
  bool members = true,
  bool administrators = false,
  Map<String, int> people = const {},
  String joinedAt = membershipTime,
}) => CommunitySharingScope(
  code: 'B',
  joinedAt: joinedAt,
  fields: fields,
  administratorsCanView: administrators,
  allMembersCanView: members,
  memberOverrides: [
    for (final entry in people.entries) singledOut(entry.key, entry.value),
  ],
);
final _earlier = '2026-01-01T00:00:00+00:00';

/// Every press starts from what is so now: nothing the dialog remembers from an
/// earlier press, or from when it was opened, decides anything.
void main() {
  testWidgets(
    'N1 a person let in by name before who joined again sees nothing',
    (tester) async {
      final w = await JoinWorld.start(
        tester,
        row: _row(0, people: {'named': 1}),
        members: {'named': _later},
        pending: const PendingJoinChoice(scopeFields: 3),
      );
      await w.openUnsaved();
      await w.press('confirm');
      expect(w.asked, isFalse);
      expect(w.items, 3);
      expect(w.seen, containsAll(['member:1', 'member:2']));
      expect(w.seen.where((entry) => entry.startsWith('named')), isEmpty);
      await w.close();
    },
  );

  testWidgets('N2 what the dialog says after a refusal is what is saved', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, people: {'hidden': 0}, joinedAt: _earlier),
      members: {'hidden': membershipTime},
      shipsOn: true,
    );
    w.port.membersReadable = false;
    w.ships.outcome = _failed;
    await w.press('none');
    expect(w.asked, isTrue, reason: 'ships are still shared');
    w.port.membersReadable = true;
    w.ships.outcome = _accepted;
    await w.tick('1', true);
    final before = w.seen;
    final members = w.says('全体成员都能看到你的状态');
    final administrators = w.says('管理员能看到你的状态');
    await w.press('confirm');
    final more = w.seen.difference(before);
    expect(more.contains('member:1'), members, reason: '$more');
    expect(more.contains('admin:1'), members || administrators);
    expect(more.any((entry) => entry.startsWith('hidden')), isFalse);
    expect(w.items, 1);
    await w.close();
  });

  testWidgets('N3 ships wait for the members on a second press', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, people: {'hidden': 0}, joinedAt: _earlier),
      members: {'hidden': membershipTime},
    );
    w.ships.outcome = _failed;
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.press('confirm');
    expect(w.items, 1);
    expect(w.asked, isTrue);
    w.ships.outcome = _accepted;
    w.port.membersReadable = false;
    await w.press('confirm');
    expect(w.sharesShips, isFalse);
    expect(w.asked, isTrue);
    // Read again: the person who joined again meanwhile stays hidden.
    w.personRejoins('hidden');
    w.port.membersReadable = true;
    await w.press('confirm');
    expect(w.asked, isFalse);
    expect(w.sharesShips, isTrue);
    expect(w.seen.any((entry) => entry.startsWith('hidden')), isFalse);
    await w.close();
  });

  for (final lane in ['hangar', 'events']) {
    testWidgets('N4 what is left waits for the members as well: $lane', (
      tester,
    ) async {
      final w = await JoinWorld.start(
        tester,
        row: _row(3, people: {'hidden': 0}),
        members: {'hidden': membershipTime},
        pending: lane == 'hangar'
            ? const PendingJoinChoice(hangar: true)
            : const PendingJoinChoice(
                events: EventSharingChoice(
                  enabled: true,
                  selectedTypes: EventSharingChoice.allTypes,
                ),
              ),
      );
      bool shared() => lane == 'hangar' ? w.sharesShips : w.sharesActivity;
      w.personRejoins('hidden');
      w.port.membersReadable = false;
      await w.openUnsaved();
      expect(w.locked, isTrue);
      await w.press('confirm');
      expect(shared(), isFalse);
      expect(w.asked, isTrue);
      w.port.membersReadable = true;
      if (lane == 'events') {
        // Nobody knows any more what he was shown when he ticked it, so he
        // sees how it is now and ticks it again.
        expect(w.ticked('events'), isFalse);
        await w.tick('events', true);
      }
      await w.press('confirm');
      expect(w.asked, isFalse);
      expect(shared(), isTrue);
      expect(w.items, 3);
      expect(w.seen.any((entry) => entry.startsWith('hidden')), isFalse);
      await w.close();
    });
  }

  testWidgets('N5 不共享 switches off what was unavailable once it is back', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(0),
      shipsOn: true,
      shipsAvailable: false,
      pending: const PendingJoinChoice(
        hangar: true,
        events: EventSharingChoice(
          enabled: true,
          selectedTypes: EventSharingChoice.allTypes,
        ),
      ),
    );
    await w.openUnsaved();
    expect(w.offers('hangar'), isFalse);
    await w.press('none');
    expect(w.asked, isTrue, reason: 'not switched off yet');
    expect(find.text('个人机库 · 没存上，稍后自动重试'), findsOneWidget);
    await w.press('later');
    w.ships.available = true;
    await w.wait(const Duration(minutes: 5));
    await w.wait(const Duration(minutes: 1));
    expect(w.sharesShips, isFalse);
    expect(w.store.read(w.owner), isEmpty);
    await w.close();
  });

  for (final lane in ['hangar', 'events']) {
    testWidgets(
      'N6 what is switched off elsewhere meanwhile stays off: $lane',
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
          JoinMoment.saveItems,
          () => lane == 'hangar'
              ? w.shipsElsewhere(false)
              : w.activityElsewhere(false),
        );
        await w.press('confirm');
        expect(w.meanwhilePending, isFalse);
        expect(w.items, 1);
        expect(w.sharesShips, isFalse);
        expect(w.sharesActivity, isFalse);
        // It shows what is so now; ticking it again shares it.
        expect(w.asked, isTrue);
        expect(w.ticked(lane), isFalse);
        await w.tick(lane, true);
        await w.press('confirm');
        expect(w.asked, isFalse);
        expect(lane == 'hangar' ? w.sharesShips : w.sharesActivity, isTrue);
        await w.close();
      },
    );
  }

  testWidgets('N7 switching ships off is not called saved when it was not', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, joinedAt: _earlier),
      shipsOn: true,
    );
    w.ships.outcome = const CommunityHangarSharingOutcome(
      'rejected',
      error: 'membershipChanged',
    );
    await w.press('none');
    expect(w.sharesShips, isTrue);
    expect(w.asked, isTrue);
    expect(w.says('个人机库 · 已保存'), isFalse);
    w.ships.outcome = _accepted;
    await w.press('later');
    await w.wait(const Duration(minutes: 1));
    expect(w.sharesShips, isFalse);
    await w.close();
  });

  testWidgets('N8 ships that cannot be read do not hold up the four items', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester, row: _row(3, joinedAt: _earlier));
    w.ships.readable = false;
    await w.tick('1', true);
    await w.press('confirm');
    expect(w.items, 1);
    expect(w.says('共享范围 · 已保存'), isTrue);
    expect(w.says('个人机库 · 已保存'), isFalse);
    await w.close();
  });

  testWidgets('N9 不共享 is written though who sees has changed meanwhile', (
    tester,
  ) async {
    final w = await JoinWorld.start(
      tester,
      row: _row(3, members: false, administrators: true),
      pending: const PendingJoinChoice(scopeFields: 7),
    );
    await w.openUnsaved();
    w.during(
      JoinMoment.saveItems,
      () => w.elsewhere((row) => row.copyWith(allMembersCanView: true)),
    );
    await w.press('none');
    expect(w.meanwhilePending, isFalse);
    expect(w.items, 0);
    expect(w.row!.allMembersCanView, isTrue, reason: 'chosen elsewhere');
    expect(w.asked, isFalse);
    await w.close();
  });

  testWidgets('N10 leaving meanwhile shares nothing more', (tester) async {
    final w = await JoinWorld.start(tester, row: _row(3, joinedAt: _earlier));
    await w.tick('1', true);
    await w.tick('hangar', true);
    await w.tick('events', true);
    w.during(JoinMoment.saveItems, w.rejoins);
    await w.press('confirm');
    expect(w.meanwhilePending, isFalse);
    expect(w.sharesShips, isFalse);
    expect(w.sharesActivity, isFalse);
    expect(w.seen, isEmpty);
    // What he said about the earlier membership is not said about this one.
    expect(w.row?.joinedAt, isNot(target('B').joinedAt));
    await w.close();
  });
}

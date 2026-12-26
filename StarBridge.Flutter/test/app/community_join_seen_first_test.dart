import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';

import 'community_join_world.dart';

/// Activity and the four items, through the dialog itself: what was changed
/// elsewhere is shown to him first, and only what he confirms after that is
/// shared.
const _changed = '没存上，已显示现在的设置。请重新选择。';
const _failed = CommunityHangarSharingOutcome('unknown');
const _types = {'ship': 4, 'life': 32};

void main() {
  /// Opens the dialog with activity shared as [first], and [reads] or not.
  Future<JoinWorld> open(
    WidgetTester tester, {
    int first = 0,
    bool reads = true,
  }) async {
    final w = await JoinWorld.start(tester);
    if (first != 0) w.activityElsewhere(true, types: first);
    if (!reads) w.activity.eventsFailure = 'events.unavailable';
    // Started again, so the dialog is opened with that.
    await w.restart();
    expect(w.asked, isTrue);
    await w.tick('1', true);
    return w;
  }

  void readable(JoinWorld w, bool on) =>
      w.activity.eventsFailure = on ? null : 'events.unavailable';
  Future<void> tickAll(JoinWorld w) async {
    await w.tick('events', true);
    for (final name in _types.keys) {
      await w.tick('event-$name', true);
    }
  }

  /// He presses with 47 ticked, after it became [now] elsewhere.
  Future<void> shownFirst(JoinWorld w, int now) async {
    expect(w.asked, isTrue);
    expect(w.activityTypes, now);
    expect(w.ticked('event-life'), isTrue);
    final writes = w.activity.writes.length;
    await w.press('confirm');
    expect(w.activityTypes, now, reason: 'he was not shown it');
    expect(w.asked, isTrue);
    expect(w.says(_changed), isTrue);
    expect(w.ticked('events'), now != 0);
    // Being shown it is not agreeing to anything.
    await w.wait(const Duration(minutes: 10));
    expect(w.activityTypes, now);
    expect(w.activity.writes.length, lessThanOrEqualTo(writes + 1));
    // What he ticks after that counts.
    await tickAll(w);
    await w.press('confirm');
    expect(w.activityTypes, now == 0 ? 47 : now | 4 | 32);
    await w.close();
  }

  for (final (first, last) in [(0, 0), (15, 15), (15, 1), (15, 0)]) {
    for (final answered in [true, false]) {
      testWidgets('activity $first, saved as 47 '
          '${answered ? 'and not read back' : 'without an answer'}, then '
          '$last elsewhere', (tester) async {
        final w = await open(tester, first: first);
        await tickAll(w);
        // Ships keep the dialog open.
        w.ships.outcome = _failed;
        await w.tick('hangar', true);
        final after = w.activity.afterSave;
        w.activity.afterSave = () {
          after?.call();
          if (!answered) readable(w, false);
        };
        w.activity.onRequest = (name) {
          if (name == 'eventSharing.read' && w.activityTypes == 47) {
            readable(w, false);
          }
        };
        await w.press('confirm');
        expect(w.activityTypes, 47);
        w.activity
          ..afterSave = after
          ..onRequest = null;
        readable(w, true);
        w.activityElsewhere(last != 0, types: last == 0 ? 47 : last);
        await shownFirst(w, last);
      });
    }
  }

  testWidgets('activity refused, still on, ticked again and then switched off '
      'elsewhere', (tester) async {
    final w = await open(tester, first: 15);
    w.activityFails = true;
    await w.press('none');
    expect(w.activityTypes, 15);
    expect(w.asked, isTrue);
    await w.tick('1', true);
    await tickAll(w);
    readable(w, false);
    await w.press('confirm');
    readable(w, true);
    w
      ..activityFails = false
      ..activityElsewhere(false);
    await shownFirst(w, 0);
  });

  testWidgets('activity not read when the dialog opened, read once, then '
      'switched off elsewhere', (tester) async {
    final w = await open(tester, first: 15, reads: false);
    await tickAll(w);
    var reads = 0;
    w.activity.onRequest = (name) {
      if (name == 'eventSharing.read') readable(w, ++reads == 1);
    };
    await w.press('confirm');
    expect(reads, greaterThan(0));
    w.activity.onRequest = null;
    readable(w, true);
    if (w.activityTypes == 47) fail('it was not read when it was opened');
    w.activityElsewhere(false);
    await tickAll(w);
    await shownFirst(w, 0);
  });

  testWidgets('activity not read when the dialog opened, and switched off '
      'elsewhere before he pressed', (tester) async {
    final w = await open(tester, first: 15, reads: false);
    await tickAll(w);
    w.activityElsewhere(false);
    readable(w, true);
    await shownFirst(w, 0);
  });

  for (final last in [15, 1, 0]) {
    testWidgets('activity not saved, started again, and $last by then', (
      tester,
    ) async {
      final w = await open(tester, first: 15);
      await tickAll(w);
      w.activityFails = true;
      await w.press('confirm');
      expect(w.activityTypes, 15);
      expect(w.written?.events?.effectiveTypes, 47);
      w.activityFails = false;
      if (last != 15) {
        w.activityElsewhere(last != 0, types: last == 0 ? 47 : last);
      }
      await w.restart();
      await w.openUnsaved();
      await shownFirst(w, last);
    });
  }

  testWidgets('activity not read when the dialog opened and not saved, asked '
      'again in the same run, and switched off by then', (tester) async {
    final w = await open(tester, first: 47, reads: false);
    await tickAll(w);
    var reads = 0;
    w.activity.onRequest = (name) {
      if (name == 'eventSharing.read') readable(w, ++reads != 2);
    };
    await w.press('confirm');
    expect(w.asked, isTrue);
    expect(w.written?.events?.effectiveTypes, 47);
    w.activity.onRequest = null;
    readable(w, true);
    await w.press('later');
    expect(w.asked, isFalse);
    w.activityElsewhere(false);
    await w.openUnsaved();
    await shownFirst(w, 0);
  });

  testWidgets('activity not saved, somebody else signs in and he comes back: '
      'nothing is left of it', (tester) async {
    final w = await open(tester, first: 15);
    await tickAll(w);
    w.activityFails = true;
    await w.press('confirm');
    expect(w.written?.events?.effectiveTypes, 47);
    w
      ..activityFails = false
      ..signsOut();
    await w.settle();
    w
      ..signsInAgain()
      ..activityElsewhere(true, types: 1);
    await w.settle();
    expect(w.written, isNull);
    await w.openUnsaved();
    expect(w.asked, isFalse);
    expect(w.activityTypes, 1);
    await w.close();
  });

  for (final (first, between) in [(15, 47), (0, 47), (15, 1), (1, 0)]) {
    testWidgets('activity changed from $first to $between and back elsewhere '
        'before he pressed', (tester) async {
      final w = await open(tester, first: first);
      await tickAll(w);
      w
        ..activityElsewhere(between != 0, types: between == 0 ? 47 : between)
        ..activityElsewhere(first != 0, types: first == 0 ? 47 : first);
      await shownFirst(w, first);
    });
  }

  for (final first in [0, 15]) {
    testWidgets(
      'activity read when the dialog opened as $first is saved by the '
      'first press',
      (tester) async {
        final w = await open(tester, first: first);
        final revision = w.activity.snapshot['revision'];
        await tickAll(w);
        await w.tick('hangar', true);
        final asked = w.activity.requests.length;
        await w.press('confirm');
        expect(w.asked, isFalse);
        expect(w.activityTypes, 47);
        expect(w.sharesShips, isTrue);
        expect(w.items & 1, 1);
        final save = w.activity.writes.single.payload;
        expect(save['basisRevision'], revision);
        expect(save['expectedRevision'], revision);
        // Read for the press, read before it is sent, and sent.
        expect(
          w.activity.requests
              .skip(asked)
              .where((name) => name.startsWith('eventSharing.')),
          [
            'eventSharing.read',
            'eventSharing.read',
            'eventSharing.read',
            'eventSharing.save',
          ],
        );
        await w.close();
      },
    );
  }

  testWidgets('activity is switched off at once though it was not read when '
      'the dialog opened', (tester) async {
    final w = await open(tester, first: 47, reads: false);
    readable(w, true);
    await w.press('none');
    expect(w.activityTypes, 0);
    expect(w.asked, isFalse);
    await w.close();
  });

  /// The four items are saved as 15, and ships keep the dialog open.
  Future<JoinWorld> saved(WidgetTester tester) async {
    final w = await JoinWorld.start(tester);
    await w.openUnsaved();
    for (final item in ['1', '2', '4', '8', 'hangar']) {
      await w.tick(item, true);
    }
    w.ships.outcome = _failed;
    await w.press('confirm');
    expect(w.asked, isTrue);
    expect(w.items, 15);
    return w;
  }

  testWidgets('the four items narrowed elsewhere are shown first, though the '
      'organizations could not be read', (tester) async {
    final w = await saved(tester);
    w.elsewhere((row) => row.copyWith(fields: 3));
    w.port.failTargets = true;
    await w.press('confirm');
    expect(w.items, 3);
    w.port.failTargets = false;
    expect(w.says(_changed), isTrue);
    expect(
      [
        for (final item in ['1', '2', '4', '8']) w.ticked(item),
      ],
      [true, true, false, false],
    );
    // Being shown it is not agreeing to anything.
    final writes = w.port.writes;
    await w.wait(const Duration(minutes: 10));
    expect(w.port.writes, writes);
    expect(w.items, 3);
    await w.press('confirm');
    expect(w.items, 3, reason: 'what he was shown');
    await w.tick('8', true);
    w.ships.outcome = const CommunityHangarSharingOutcome('accepted');
    await w.press('confirm');
    expect(w.items, 11, reason: 'what he ticked after that');
    await w.close();
  });

  testWidgets('the four items he ticked stay ticked where nothing was changed '
      'and the organizations could not be read', (tester) async {
    final w = await saved(tester);
    await w.tick('8', false);
    w.port.failTargets = true;
    await w.press('confirm');
    expect(w.items, 15);
    expect(w.ticked('8'), isFalse);
    expect(w.ticked('4'), isTrue);
    expect(w.says(_changed), isFalse);
    w.port.failTargets = false;
    await w.press('confirm');
    expect(w.items, 7);
    await w.close();
  });

  testWidgets('the four items refused stay refused though the organizations '
      'could not be read', (tester) async {
    final w = await saved(tester);
    w.port.failTargets = true;
    await w.press('none');
    expect(w.items, 15);
    expect(w.ticked('1'), isFalse);
    w.port.failTargets = false;
    await w.wait(const Duration(minutes: 10));
    expect(w.items, 0);
    await w.close();
  });
}

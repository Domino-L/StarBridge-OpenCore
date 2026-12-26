import 'package:flutter_test/flutter_test.dart';

import 'community_join_world.dart';

const _mended = 'saved here, not read back';
const _unknown = 'never known here';

/// One run of each kind the every-order test finds, through the dialog itself.
/// Ships are taken back elsewhere, the dialog does not tell him, and his next
/// press may not share them again. It still does in all kinds but the first.
void main() {
  const off = 'elsewhere off', bad = 'unreadable', good = 'readable';
  for (final (name, first, known, restSaved, presses) in [
    (
      _mended,
      false,
      true,
      false,
      [
        ('confirm', [good, good, bad]),
        ('confirm', [bad, off]),
      ],
    ),
    (
      'saved here without an answer, not read back',
      false,
      true,
      true,
      [
        ('confirm', [good, good, 'no answer', bad]),
        ('confirm', [bad, off]),
      ],
    ),
    (
      'read here, after he had refused it',
      true,
      true,
      true,
      [
        ('none', [bad, good]),
        ('tick', <String>[]),
        ('confirm', [bad, off]),
      ],
    ),
    (
      'read here, though not when the dialog opened',
      true,
      false,
      true,
      [
        ('confirm', [good, bad, bad]),
        ('confirm', [bad, off]),
      ],
    ),
    (
      _unknown,
      true,
      false,
      true,
      [
        ('confirm', [off]),
      ],
    ),
  ]) {
    testWidgets('ships taken back elsewhere: $name', (tester) async {
      final w = await JoinWorld.start(tester);
      w.shipsElsewhere(first);
      w.ships.readable = known;
      // Started again, so the dialog is opened with that.
      await w.restart();
      expect(w.asked, isTrue);
      await w.tick('1', true);
      if (w.ticked('hangar') != true) await w.tick('hangar', true);
      if (!restSaved) {
        w.activityFails = true;
        await w.tick('events', true);
      }
      final steps = <String>[];
      final reached = w.ships.reached;
      w.ships.reached = (moment) {
        reached?.call(moment);
        if (moment != JoinMoment.readShips) return;
        if (steps.firstOrNull == 'no answer') steps.removeAt(0);
        final step = steps.isEmpty ? good : steps.removeAt(0);
        w.ships.readable = step != bad;
        if (step == off) w.shipsElsewhere(false);
      };
      for (final (key, script) in presses) {
        if (key == 'tick') {
          await w.tick('hangar', true);
          continue;
        }
        steps
          ..clear()
          ..addAll(script);
        w.ships.unanswered = script.contains('no answer');
        await w.press(key);
        w.ships.unanswered = false;
        expect(steps, isEmpty, reason: 'after $key');
      }
      steps.clear();
      expect(w.sharesShips, name == _unknown, reason: 'switched off elsewhere');
      if (w.asked && w.ticked('hangar')) {
        w.activityFails = false;
        await w.press('confirm');
      }
      // Known, as in 0.7.5, and to be mended later: only the first kind is.
      expect(w.sharesShips, name != _mended, reason: 'he was never told');
      await w.close();
    });
  }
}

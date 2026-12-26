import 'package:flutter_test/flutter_test.dart';

import 'community_join_orders.dart';

/// He comes back to the dialog with something not saved, in the same run of the
/// program or after it was started again, and it is changed elsewhere once, at
/// any moment, also meanwhile. One read or save goes wrong.
const _one = (changes: 1, failures: 1, lists: false);

/// Known, by how the application knew what was taken back: the four items have
/// no revision that he was shown, and ships are saved over what was read last.
/// No other kind, and not one more or fewer.
const _knownItems = {
  'it was read here': 552,
  'it was saved here without an answer': 44,
  'it was read here, after he had refused it': 16,
};
const _knownShips = {
  'it was read here': 60,
  'it was saved here without an answer': 28,
  'it was read here, after he had refused it': 24,
  'it was never known here': 130,
};

void main() {
  for (final again in [Again.later, Again.restarted]) {
    final when = again == Again.later ? 'in the same run' : 'started again';
    test('activity, asked again $when: nothing taken back unseen is put back, '
        'and nothing refused is lost, in any order', () async {
      final orders = await everyOrder(Lane.events, _one, again);
      // Not fewer than there were, or some are not tried any more.
      expect(orders.runs, greaterThan(32000));
      expect(orders.wrong, isEmpty, reason: '$orders');
    }, timeout: const Timeout(Duration(minutes: 10)));

    for (final (name, lane, runs, known) in [
      ('items', Lane.scope, 22794, _knownItems),
      ('ships', Lane.hangar, 8266, _knownShips),
    ]) {
      test('$name, asked again $when: nothing taken back unseen is put back '
          'but for the known orders, and nothing refused is lost, in any '
          'order', () async {
        final orders = await everyOrder(lane, _one, again);
        expect(orders.runs, runs);
        expect(
          orders.wrong.map((what, found) => MapEntry(what, found.$1)),
          known.map(
            (how, count) => MapEntry(
              'put back, and he was not shown that it was taken back; '
              'before that $how',
              count,
            ),
          ),
          reason: '$orders',
        );
      }, timeout: const Timeout(Duration(minutes: 10)));
    }
  }
}

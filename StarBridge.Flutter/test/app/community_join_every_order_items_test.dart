import 'package:flutter_test/flutter_test.dart';

import 'community_join_orders.dart';

/// Known, and the same in 0.7.5: he was shown that it is off and ticked it;
/// elsewhere it was switched on and off again. What he sees is what is so, and
/// the four items have no revision that he was shown, so nobody notices. No
/// other kind, and not one more or fewer.
const _known = {
  'put back after it was changed there and back, and he was not shown that it '
          'was taken back; before that it was never known here':
      30,
  'put back after it was changed there and back, and he was not shown that it '
          'was taken back; before that it was read here, after he had refused '
          'it':
      60,
};

void main() {
  test('items: nothing taken back unseen is put back, and nothing refused is '
      'lost, in any order', () async {
    final orders = await everyOrder(Lane.scope);
    // Not fewer than there were, or some are not tried any more.
    expect(orders.runs, greaterThan(24000));
    expect(orders.wrong, isEmpty, reason: '$orders');
  }, timeout: const Timeout(Duration(minutes: 10)));
  test('items, the organizations not read: nothing taken back unseen is put back, and nothing refused is '
      'lost, in any order', () async {
    final orders = await everyOrder(Lane.scope, (
      changes: 1,
      failures: 2,
      lists: true,
    ));
    // Not fewer than there were, or some are not tried any more.
    expect(orders.runs, greaterThan(60000));
    expect(orders.wrong, isEmpty, reason: '$orders');
  }, timeout: const Timeout(Duration(minutes: 10)));
  test('items changed twice: nothing taken back unseen is put back but for the '
      'known orders, and nothing refused is lost, in any order', () async {
    final orders = await everyOrder(Lane.scope, (
      changes: 2,
      failures: 1,
      lists: false,
    ));
    expect(orders.runs, 32962);
    expect(
      orders.wrong.map((what, found) => MapEntry(what, found.$1)),
      _known,
      reason: '$orders',
    );
  }, timeout: const Timeout(Duration(minutes: 10)));
}

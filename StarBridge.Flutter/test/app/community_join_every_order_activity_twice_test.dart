import 'package:flutter_test/flutter_test.dart';

import 'community_join_orders.dart';

void main() {
  test('activity changed twice: nothing taken back unseen is put back, and nothing refused is '
      'lost, in any order', () async {
    final orders = await everyOrder(Lane.events, (
      changes: 2,
      failures: 1,
      lists: false,
    ));
    // Not fewer than there were, or some are not tried any more.
    expect(orders.runs, greaterThan(130000));
    expect(orders.wrong, isEmpty, reason: '$orders');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

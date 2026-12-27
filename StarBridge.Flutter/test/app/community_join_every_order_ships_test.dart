import 'package:flutter_test/flutter_test.dart';

import 'community_join_orders.dart';

/// Known, as in 0.7.5, and to be mended later: in these orders, by what was known here before it
/// was taken back elsewhere, the next press puts it back though he was not
/// shown. Exactly these: one more, one fewer or another kind is red. Once they
/// are mended this is empty.
const _known = {
  'it was saved here without an answer': 256,
  'it was read here, after he had refused it': 209,
  'it was read here': 123,
  'it was never known here': 390,
};

void main() {
  test('ships: nothing taken back unseen is put back but for the known orders, '
      'and nothing refused is lost, in any order', () async {
    final orders = await everyOrder(Lane.hangar);
    expect(orders.runs, 15267);
    expect(
      orders.wrong.map((what, found) => MapEntry(what, found.$1)),
      _known.map(
        (known, count) => MapEntry(
          'put back, and he was not shown that it was taken back; '
          'before that $known',
          count,
        ),
      ),
      reason: '$orders',
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/privacy_editor_queue.dart';

void main() {
  test(
    'each gesture writes, including rapid changes to the same field',
    () async {
      final q = PrivacyEditorQueue<int>();
      final gate = Completer<void>();
      var confirmed = 0;
      final sent = <int>[];
      void change(int next) => q.change((_) => next, () async {
        sent.add(next);
        if (sent.length == 1) await gate.future;
        confirmed = next;
        return null;
      });
      change(1);
      change(0);
      change(1);
      expect(q.value(confirmed), 1);
      expect(sent, [1]);
      gate.complete();
      await q.settled;
      expect(sent, [1, 0, 1]);
      expect(confirmed, 1);
      expect(q.busy, isFalse);
      q.dispose();
    },
  );

  test('failed field is absent from the next independent payload', () async {
    final q = PrivacyEditorQueue<int>();
    final gate = Completer<void>();
    var confirmed = 15;
    final sent = <int>[];
    q.change((mask) => mask & ~1, () async {
      sent.add(confirmed & ~1);
      await gate.future;
      return 'fixture.failure';
    });
    q.change((mask) => mask & ~2, () async {
      sent.add(confirmed & ~2);
      confirmed &= ~2;
      return null;
    });
    expect(q.value(confirmed), 12);
    gate.complete();
    await q.settled;
    expect(sent, [14, 13]);
    expect(q.value(confirmed), 13);
    expect(q.errorKey, 'fixture.failure');
    q.dispose();
  });

  test('retirement drops waiting intent and a late receipt notice', () async {
    final q = PrivacyEditorQueue<int>();
    final gate = Completer<String?>();
    var writes = 0;
    q.change((_) => 1, () {
      writes++;
      return gate.future;
    });
    q.change((_) => 2, () async {
      writes++;
      return null;
    });
    q.retire();
    expect(q.value(0), 0);
    gate.complete('old.owner.failure');
    await q.settled;
    expect(writes, 1);
    expect(q.errorKey, isNull);
    q.dispose();
  });

  test('disposal never notifies from a late write completion', () async {
    final q = PrivacyEditorQueue<int>();
    final gate = Completer<String?>();
    q.change((_) => 1, () => gate.future);
    final settled = q.settled;
    q.dispose();
    gate.complete(null);
    await settled;
  });
  test(
    'a later successful gesture on the same field clears that failure quietly',
    () async {
      final q = PrivacyEditorQueue<int>();
      final gate = Completer<String?>();
      q.change((_) => 1, () => gate.future, field: 'room');
      q.change((_) => 0, () async => null, field: 'room');
      gate.complete('fixture.failure');
      await q.settled;
      expect(q.errorKey, isNull);
      expect(q.busy, isFalse);
      q.dispose();
    },
  );
}

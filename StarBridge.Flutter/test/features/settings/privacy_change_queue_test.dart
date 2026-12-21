import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/privacy_change_queue.dart';

void main() {
  test('immediate submit, pending, acknowledgement', () async {
    final q = PrivacyChangeQueue();
    final gate = Completer<bool>();
    var saved = false;
    var calls = 0;
    q.change(
      field: 'ship',
      group: 'matrix',
      value: true,
      confirmed: () => saved,
      submit: (v) async {
        calls++;
        final ok = await gate.future;
        if (ok) saved = v;
        return ok;
      },
      failure: () => 'write_failed',
    );
    expect(calls, 1);
    expect(q.pending('ship'), isTrue);
    expect(q.value('ship', saved), isTrue);
    gate.complete(true);
    await q.settled;
    expect(saved, isTrue);
    expect(q.pending('ship'), isFalse);
    expect(q.errors, isEmpty);
  });

  test(
    'failure rolls back and retains exact group reason after leaving',
    () async {
      final q = PrivacyChangeQueue();
      q.change(
        field: 'ship',
        group: 'matrix',
        value: true,
        confirmed: () => false,
        submit: (_) async => false,
        failure: () => 'privacy.local.conflict',
      );
      await q.settled;
      expect(q.value('ship', false), isFalse);
      expect(q.errors['matrix'], 'privacy.local.conflict');
      expect(q.pending('ship'), isFalse);
    },
  );

  test('rapid repeated edits send only the latest waiting value', () async {
    final q = PrivacyChangeQueue();
    final gate = Completer<void>();
    final sent = <bool>[];
    var saved = false;
    void edit(bool next) => q.change(
      field: 'ship',
      group: 'matrix',
      value: next,
      confirmed: () => saved,
      submit: (value) async {
        sent.add(value);
        if (sent.length == 1) await gate.future;
        saved = value;
        return true;
      },
      failure: () => 'failed',
    );
    edit(true);
    edit(false);
    edit(true);
    edit(false);
    expect(sent, [true]);
    gate.complete();
    await q.settled;
    expect(sent, [true, false]);
    expect(saved, isFalse);
  });

  test('returning to in-flight value does not send a duplicate', () async {
    final q = PrivacyChangeQueue();
    final gate = Completer<bool>();
    final sent = <bool>[];
    void edit(bool next) => q.change(
      field: 'x',
      group: 'g',
      value: next,
      confirmed: () => false,
      submit: (value) {
        sent.add(value);
        return gate.future;
      },
      failure: () => 'failed',
    );
    edit(true);
    edit(false);
    edit(true);
    gate.complete(true);
    await q.settled;
    expect(sent, [true]);
  });

  test('different fields serialize and rebase on confirmed storage', () async {
    final q = PrivacyChangeQueue();
    final gate = Completer<void>();
    final storage = <String, bool>{};
    final snapshots = <Map<String, bool>>[];
    void edit(String field) => q.change(
      field: field,
      group: 'matrix',
      value: true,
      confirmed: () => storage[field] ?? false,
      submit: (value) async {
        if (field == 'ship') await gate.future;
        storage[field] = value;
        snapshots.add(Map.of(storage));
        return true;
      },
      failure: () => 'failed',
    );
    edit('ship');
    edit('location');
    expect(snapshots, isEmpty);
    gate.complete();
    await q.settled;
    expect(snapshots.last, {'ship': true, 'location': true});
  });

  test('account retirement drops queued intent and late failure', () async {
    final q = PrivacyChangeQueue();
    final gate = Completer<bool>();
    var calls = 0;
    void edit(String field) => q.change(
      field: field,
      group: 'matrix',
      value: true,
      confirmed: () => false,
      submit: (_) {
        calls++;
        return gate.future;
      },
      failure: () => 'old_account',
    );
    edit('ship');
    edit('location');
    q.retire();
    gate.complete(false);
    await q.settled;
    expect(calls, 1);
    expect(q.errors, isEmpty);
    expect(q.value('ship', false), isFalse);
  });
}

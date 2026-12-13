import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

class PeriodicPort extends CatchUpPort {
  bool emptyOlder = false;
  @override
  MarketRow page([int? before]) => emptyOlder && before != null
      ? {'rows': <MarketRow>[]}
      : super.page(before);

  List<int?> get cursors => [
    for (final call in calls)
      if (call.$1 == 'history') call.$2['before'] as int?,
  ];
}

void main() {
  Future<void> tick(WidgetTester tester) async {
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
  }

  MarketplaceChatController controller(PeriodicPort p) {
    final c = MarketplaceChatController(p);
    addTearDown(c.dispose);
    addTearDown(p.pushes.close);
    c.setVisible(true);
    return c;
  }

  testWidgets('empty gap page alternates newest and preserved older cursor', (
    tester,
  ) async {
    final p = PeriodicPort()..addThrough(25);
    final c = controller(p);
    await c.open('p1');
    p.addThrough(250);
    await c.catchUp();
    expect(c.gapStartId, 51);
    p.emptyOlder = true;
    await tick(tester);
    expect(p.cursors.last, 51);
    p.addThrough(251);
    final count = p.cursors.length;
    await tick(tester);
    expect(p.cursors.length, count + 1);
    expect(p.cursors.last, isNull);
    expect(c.thread.last['id'], 251);
    expect(c.hasGap, isTrue);
    expect(c.gapStartId, 51);
    await tick(tester);
    expect(p.cursors.last, 51);
    c.setVisible(false);
  });

  testWidgets(
    'paused single interval retries same older cursor every other tick',
    (tester) async {
      final p = PeriodicPort()..addThrough(25);
      final c = controller(p);
      await c.open('p1');
      p.emptyOlder = true;
      await c.loadOlder();
      expect(c.canAutoLoadOlder, isFalse);
      final start = p.cursors.length;
      for (var i = 0; i < 4; i++) {
        await tick(tester);
        expect(c.canAutoLoadOlder, isFalse);
      }
      expect(p.cursors.skip(start), [null, 6, null, 6]);
      expect(c.threadEnd, isFalse);
      c.setVisible(false);
    },
  );

  testWidgets(
    'tick colliding with newest refresh queues no second full batch',
    (tester) async {
      final p = PeriodicPort()..addThrough(25);
      final c = controller(p);
      await c.open('p1');
      await tester.pump(const Duration(seconds: 119));
      p.historyGate = Completer();
      final refresh = c.catchUp();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final gate = p.historyGate!;
      p.historyGate = null;
      gate.complete(p.page());
      await refresh;
      await tester.pump();
      expect(p.count('conversations'), 1);
      expect(p.count('unread'), 1);
      expect(p.cursors, [null, null]);
      c.setVisible(false);
    },
  );

  testWidgets('ticks during older read queue exactly one newest page', (
    tester,
  ) async {
    final p = PeriodicPort()..addThrough(25);
    final c = controller(p);
    await c.open('p1');
    await tester.pump(const Duration(seconds: 119));
    p.historyGate = Completer();
    final older = c.loadOlder();
    await tester.pump(const Duration(seconds: 1));
    final gate = p.historyGate!;
    p.historyGate = null;
    gate.complete(p.page(6));
    await older;
    await tester.pump();
    expect(p.cursors, [null, 6, null]);
    expect(p.count('conversations'), 0);
    expect(p.count('unread'), 0);
    c.setVisible(false);
  });

  for (final close in [false, true]) {
    testWidgets('tick stops after list when ${close ? 'closed' : 'hidden'}', (
      tester,
    ) async {
      final p = PeriodicPort()..addThrough(25);
      final c = controller(p);
      await c.open('p1');
      p.listGate = Completer();
      await tick(tester);
      expect(p.count('conversations'), 1);
      if (close) {
        await c.close();
        c.setVisible(false);
      } else {
        c.setVisible(false);
      }
      p.listGate!.complete({'rows': <MarketRow>[]});
      await tester.pump();
      expect(p.count('unread'), 0);
      expect(p.cursors, [null]);
      if (!close) {
        await tick(tester);
        expect(p.count('conversations'), 1);
        expect(p.count('unread'), 0);
        expect(p.cursors, [null]);
      }
    });
  }

  testWidgets(
    'recovery retains full batch; following hidden tick stops after list',
    (tester) async {
      final p = PeriodicPort()..addThrough(25);
      final c = controller(p);
      await c.open('p1');
      p.historyGate = Completer();
      final first = c.catchUp();
      await tester.pump();
      p.addThrough(250);
      p.pushes.add({'kind': 'resync'});
      final gate = p.historyGate!;
      p.historyGate = null;
      gate.complete(p.page());
      await first;
      await tester.pump();
      expect(p.count('conversations'), 2);
      expect(p.count('unread'), 2);
      expect(p.cursors.length, 12);
      expect(c.hasGap, isTrue);
      p.listGate = Completer();
      await tick(tester);
      c.setVisible(false);
      p.listGate!.complete({'rows': <MarketRow>[]});
      await tester.pump();
      expect(p.count('conversations'), 3);
      expect(p.count('unread'), 2);
      expect(p.cursors.length, 12);
    },
  );
}

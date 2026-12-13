import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_unread.dart';

import 'marketplace_chat_p2fix10_test.dart' show Fix10Fixture, Fix10Window;

void main() {
  for (final pending in [false, true]) {
    test(
      'FIX11B new read consumes settled protection; older pending $pending',
      () {
        final ledger = TradeChatUnreadLedger();
        final first = ledger.captureWrite('a');
        ledger.messageReceived('a', id: 1);
        if (!pending) first(true);
        expect(ledger.displayTotal(0, const []), 1);

        // X predates this real read. No rendered frame is needed to consume
        // settled protection, but another transport still in flight owns X.
        final second = ledger.captureWrite('a');
        second(true);
        ledger.readConfirmed('a', through: 1);
        expect(ledger.displayTotal(0, const []), pending ? 1 : 0);
        expect(ledger.readThrough('a'), pending ? 0 : 1);
        if (pending) {
          first(true);
          expect(ledger.displayTotal(0, const []), 1);
          final third = ledger.captureWrite('a');
          third(true);
          ledger.readConfirmed('a', through: 1);
          expect(ledger.displayTotal(0, const []), 0);
          expect(ledger.readThrough('a'), 1);
        }
        expect(
          ledger.displayRows([
            {'ref': 'a', 'unread': 0},
          ], null).single['unread'],
          0,
        );
      },
    );
  }

  testWidgets(
    'FIX11 later primary confirmation retains earlier relay arrivals',
    (t) async {
      final f = Fix10Fixture();
      final window = Fix10Window(f);
      try {
        f.port.push(notify: false);
        await f.load();
        await f.open();
        await window.open();
        f.chat.activity.captureRender(f.chat.thread)();
        window.chat.activity.captureRender(window.chat.thread)();
        await t.pumpAndSettle();
        final first = Completer<void>(), second = Completer<void>();
        f.port.writes.addAll([first, second]);
        window.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        final x = f.port.push();
        window.message(x);
        await t.pumpAndSettle();
        // The primary still shows the earlier frame, with no X acknowledgement.
        f.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a']);
        second.complete();
        await t.pumpAndSettle();
        expect(first.isCompleted, isFalse);
        expect(f.port.pending['a'], 0);
        expect(f.chat.serverUnread, 0);
        expect(f.rawA, 0);
        expect(f.chat.unreadValue.value, 1);
        first.complete();
        await t.pumpAndSettle();
        expect(f.chat.serverUnread, 0);
        expect(f.chat.unreadValue.value, 1);
        expect(window.chat.unreadValue.value, 1);
        window.chat.activity.captureRender(window.chat.thread)();
        await t.pumpAndSettle();
        final last = Completer<void>();
        f.port.writes.add(last);
        window.chat.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a', 'a', 'a']);
        last.complete();
        await t.pumpAndSettle();
        expect(f.chat.unreadValue.value, 0);
        expect(window.chat.unreadValue.value, 0);
      } finally {
        f.port.release();
        await t.pumpAndSettle();
        window.dispose();
        await f.clean(t);
      }
    },
  );

  for (final visible in [false, true]) {
    testWidgets('FIX11 total retry succeeds with view visible $visible', (
      t,
    ) async {
      final f = Fix10Fixture();
      try {
        f.port.push(notify: false);
        await f.load();
        if (visible) await f.open();
        final confirmed = f.chat.captureRead('a');
        f.port.pending['a'] = 0;
        f.port.totalFailures = 1;
        confirmed(); // Same primary callback used by a successful relay read.
        await t.pump();
        expect(f.chat.serverUnread, 1);
        expect(f.chat.unreadValue.value, 1);
        final totals = f.port.totals;
        await t.pump(const Duration(seconds: 4));
        expect(f.port.totals, totals);
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(f.port.totals, totals + 1);
        expect(f.chat.serverUnread, 0);
        expect(f.chat.unreadValue.value, 0);
        await t.pump(const Duration(seconds: 70));
        expect(f.port.totals, totals + 1);
      } finally {
        await f.clean(t);
      }
    });
  }

  testWidgets('FIX11 total timeout retries without an open view', (t) async {
    final f = Fix10Fixture();
    try {
      f.port.push(notify: false);
      await f.load();
      f.port.pending['a'] = 0;
      final gate = f.port.totalGate = Completer<void>();
      f.chat.captureRead('a')();
      await t.pump();
      final totals = f.port.totals;
      await t.pump(const Duration(seconds: 20));
      expect(f.chat.unreadValue.value, 1);
      f.port.totalGate = null;
      await t.pump(const Duration(seconds: 5));
      await t.pump();
      expect(f.port.totals, totals + 1);
      expect(f.chat.unreadValue.value, 0);
      gate.complete();
      await t.pump();
      expect(f.chat.unreadValue.value, 0);
    } finally {
      await f.clean(t);
    }
  });

  testWidgets('FIX11 an ordinary failed total never starts hidden polling', (
    t,
  ) async {
    final f = Fix10Fixture();
    try {
      f.port.totalFailures = 99;
      await f.chat.loadUnread();
      final totals = f.port.totals;
      await t.pump(const Duration(hours: 1));
      expect(f.port.totals, totals);
    } finally {
      await f.clean(t);
    }
  });

  testWidgets('FIX11 total retry stops after three backoffs', (t) async {
    final f = Fix10Fixture();
    try {
      f.port.push(notify: false);
      await f.load();
      f.port.pending['a'] = 0;
      f.port.totalFailures = 99;
      f.chat.captureRead('a')();
      await t.pump();
      final totals = f.port.totals;
      for (final seconds in [5, 15, 45]) {
        final before = f.port.totals;
        await t.pump(Duration(seconds: seconds - 1));
        expect(f.port.totals, before);
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(f.port.totals, before + 1);
      }
      expect(f.port.totals, totals + 3);
      expect(f.chat.unreadValue.value, 1);
      expect(f.chat.totalConfirmation, (pending: true, timer: false));
      await t.pump(const Duration(hours: 1));
      expect(f.port.totals, totals + 3);
      expect(f.chat.unreadValue.value, 1);
    } finally {
      await f.clean(t);
    }
  });

  for (final cancel in ['hidden', 'dispose', 'account', 'push', 'query']) {
    testWidgets('FIX11 total retry timer stopped by $cancel', (t) async {
      final f = Fix10Fixture();
      var disposed = false;
      try {
        f.port.push(notify: false);
        await f.load();
        f.port.totalFailures = 99;
        f.port.pending['a'] = 0;
        f.chat.captureRead('a')();
        await t.pump();
        expect(f.chat.unreadValue.value, 1);
        switch (cancel) {
          case 'hidden':
            f.chat.setVisible(false);
          case 'dispose':
            f.chat.setVisible(false);
            f.chat.dispose();
            disposed = true;
          case 'account':
            f.chat.reset();
          case 'push':
            f.port.pushes.add({'kind': 'unread', 'count': 0});
          case 'query':
            f.port.totalFailures = 0;
            await f.chat.loadUnread();
        }
        final totals = f.port.totals;
        expect(f.chat.totalConfirmation, (
          pending: cancel == 'hidden',
          timer: false,
        ));
        await t.pump(const Duration(hours: 1));
        expect(f.port.totals, totals);
        if (!disposed) {
          expect(f.chat.unreadValue.value, cancel == 'hidden' ? 1 : 0);
        }
      } finally {
        if (disposed) {
          f.port.release();
          unawaited(f.port.pushes.close());
          await t.pump();
        } else {
          await f.clean(t);
        }
      }
    });
  }

  testWidgets('FIX11 hidden pauses a retry even before failure returns', (
    t,
  ) async {
    final f = Fix10Fixture();
    try {
      f.port.push(notify: false);
      await f.load();
      f.port.totalGate = Completer<void>();
      f.chat.captureRead('a')();
      await t.pump();
      final totals = f.port.totals;
      f.chat.setVisible(false);
      await t.pump(const Duration(seconds: 20)); // Total request times out.
      await t.pump(const Duration(seconds: 70));
      expect(f.port.totals, totals);
      expect(f.chat.unreadValue.value, 1);
      expect(f.chat.totalConfirmation, (pending: true, timer: false));
    } finally {
      await f.clean(t);
    }
  });

  testWidgets('FIX11 old account total and read callbacks remain isolated', (
    t,
  ) async {
    final f = Fix10Fixture();
    try {
      f.port.push(notify: false);
      await f.load();
      await f.open();
      final read = Completer<void>();
      f.port.writes.add(read);
      f.chat.activity.userActivity();
      await t.pump();
      expect(f.port.reads, ['a']);
      final gate = f.port.totalGate = Completer<void>();
      final oldQuery = f.chat.loadUnread();
      await t.pump();
      f.chat.reset();
      f.port.totalGate = null;
      f.port.pending['b'] = 2;
      await f.load();
      final totals = f.port.totals;
      expect(f.chat.unreadValue.value, 3);
      read.complete();
      gate.complete();
      await oldQuery;
      await t.pumpAndSettle();
      expect(f.chat.unreadValue.value, 3);
      expect(f.chat.serverUnread, 3);
      expect(f.port.totals, totals);
      await t.pump(const Duration(seconds: 70));
      expect(f.port.totals, totals);
    } finally {
      await f.clean(t);
    }
  });

  for (final relay in [false, true]) {
    testWidgets(
      'FIX11 read true history releases visible protection relay $relay',
      (t) async {
        final f = Fix10Fixture();
        Fix10Window? window;
        try {
          f.port.push(notify: false);
          await f.load();
          if (relay) {
            window = Fix10Window(f);
            await window.open();
          } else {
            await f.open();
          }
          final actor = window?.chat ?? f.chat;
          final read = Completer<void>();
          f.port.writes.add(read);
          actor.activity.userActivity();
          await t.pumpAndSettle();
          expect(f.port.reads, ['a']);
          if (window != null) await window.viewport('b');
          await actor.open('b');
          final x = f.port.push();
          window?.message(x);
          await t.pumpAndSettle();
          read.complete();
          await t.pumpAndSettle();
          for (var i = 0; i < f.port.messages['a']!.length; i++) {
            f.port.messages['a']![i] = {
              ...f.port.messages['a']![i],
              'read': true,
            };
          }
          await actor.loadConversations();
          await f.chat.loadUnread();
          expect(f.chat.serverUnread, 0);
          expect(f.chat.unreadValue.value, 1);
          if (window != null) await window.viewport('a');
          await actor.open('a');
          expect(
            actor.thread.singleWhere((m) => m['id'] == x['id'])['read'],
            true,
          );
          expect(
            f.chat.unreadValue.value,
            1,
            reason: 'History alone is not a frame',
          );
          actor.activity.captureRender(actor.thread)();
          await t.pumpAndSettle();
          expect(f.chat.unreadValue.value, 0);
          expect(actor.unreadValue.value, 0);
          await f.chat.loadConversations();
          await f.chat.loadUnread();
          expect(f.chat.unreadValue.value, 0);
          expect(f.port.reads, [
            'a',
          ], reason: 'A read:true frame needs no extra write');
        } finally {
          f.port.release();
          await t.pumpAndSettle();
          window?.dispose();
          await f.clean(t);
        }
      },
    );
  }

  test('FIX11 displayed read IDs do not prove count deductions', () {
    final ledger = TradeChatUnreadLedger();
    final finish = ledger.captureWrite('a');
    ledger.messageReceived('a', id: 1);
    expect(ledger.displayTotal(0, const []), 1);
    ledger.rendered('a', 1, {}, seen: {1, 2});
    expect(ledger.displayTotal(0, const []), 0);
    finish(true); // Even an older transport cannot re-protect the shown ID.
    expect(ledger.displayTotal(0, const []), 0);
    expect(
      ledger.displayRows([
        {'ref': 'a', 'unread': 2},
      ], null).single['unread'],
      2,
    );
    expect(
      ledger.displayTotal(2, [
        {'ref': 'a', 'unread': 2},
      ]),
      2,
    );
  });
}

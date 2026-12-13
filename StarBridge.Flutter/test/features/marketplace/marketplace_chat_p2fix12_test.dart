import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_frames.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_total_retry.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_viewport.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'marketplace_chat_p2fix10_test.dart' show Fix10Fixture, Fix10Window;

Future<void> exhaust(WidgetTester t, Fix10Fixture f) async {
  f.port.push(notify: false);
  await f.load();
  f.port.pending['a'] = 0;
  f.port.totalFailures = 99;
  f.chat.captureRead('a')();
  await t.pump();
  final first = f.port.totals;
  for (final seconds in [5, 15, 45]) {
    await t.pump(Duration(seconds: seconds));
    await t.pump();
  }
  expect(f.port.totals, first + 3);
  expect(f.chat.totalConfirmation, (pending: true, timer: false));
  expect(f.chat.unreadValue.value, 1);
  await t.pump(const Duration(hours: 1));
  expect(f.port.totals, first + 3);
}

// Leave A before arrivals so no incidental frame can acknowledge X or Y.
Future<List<MarketRow>> protect(
  WidgetTester t,
  Fix10Fixture f,
  Fix10Window? window, {
  int count = 1,
}) async {
  f.port.push(notify: false);
  await f.load();
  if (window != null) {
    await window.open();
  } else {
    await f.open();
  }
  final actor = window?.chat ?? f.chat;
  final gate = Completer<void>();
  f.port.writes.add(gate);
  actor.activity.userActivity();
  await t.pumpAndSettle();
  expect(f.port.reads, ['a']);
  if (window != null) await window.viewport('b');
  await actor.open('b');
  final rows = <MarketRow>[];
  for (var i = 0; i < count; i++) {
    final row = f.port.push();
    rows.add(row);
    window?.message(row);
  }
  await t.pumpAndSettle();
  gate.complete();
  await t.pumpAndSettle();
  for (var i = 0; i < f.port.messages['a']!.length; i++) {
    f.port.messages['a']![i] = {...f.port.messages['a']![i], 'read': true};
  }
  await actor.loadConversations();
  await f.chat.loadUnread();
  expect(f.chat.serverUnread, 0);
  expect(f.chat.unreadValue.value, count);
  if (window != null) await window.viewport('a');
  await actor.open('a');
  return [
    for (final row in rows)
      actor.thread.singleWhere((m) => m['id'] == row['id']),
  ];
}

void main() {
  for (final relay in [false, true]) {
    for (final leave in ['hide', 'inactive']) {
      for (final fails in [false, true]) {
        testWidgets(
          'FIX12B confirmed read queries once after $leave relay $relay fails $fails',
          (t) async {
            final f = Fix10Fixture();
            final window = relay ? Fix10Window(f) : null;
            try {
              f.port.push(notify: false);
              await f.load();
              if (window != null) {
                await window.open();
              } else {
                await f.open();
              }
              final gate = Completer<void>();
              f.port.writes.add(gate);
              // The relay binding confirms the primary; no child controller
              // confirmation is needed to exercise that callback exactly once.
              final read = window?.port.chat('read', {'ref': 'a'});
              if (window == null) f.chat.activity.userActivity();
              await t.pumpAndSettle();
              expect(f.port.reads, ['a']);
              if (leave == 'hide') {
                f.chat.setVisible(false);
              } else {
                f.chat.didChangeAppLifecycleState(AppLifecycleState.inactive);
              }
              window?.chat.setVisible(false);
              final totals = f.port.totals, lists = f.port.directories;
              f.port.totalFailures = fails ? 99 : 0;
              gate.complete(); // Confirmation arrives after leaving.
              await t.pumpAndSettle();
              if (read != null) expect(await read, {'confirmed': true});
              expect(f.port.totals, totals + 1);
              expect(f.chat.unread, fails ? 1 : 0);
              expect(f.chat.unreadValue.value, fails ? 1 : 0);
              expect(f.chat.totalConfirmation, (pending: fails, timer: false));
              await t.pump(const Duration(hours: 1));
              expect(f.port.totals, totals + 1);
              expect(f.port.directories, lists);
              expect(f.port.reads, ['a']);
              expect(f.chat.totalConfirmation, (pending: fails, timer: false));
            } finally {
              window?.dispose();
              await f.clean(t);
            }
          },
        );
      }
    }
  }

  for (final trigger in [
    'foreground',
    'connection',
    'refresh',
    'catchUp',
    'subscription',
  ]) {
    testWidgets('FIX12 exhausted total recovers once on $trigger', (t) async {
      final f = Fix10Fixture();
      try {
        await exhaust(t, f);
        final before = f.port.totals;
        f.port.totalFailures = 0;
        switch (trigger) {
          case 'foreground':
            f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
            await t.pump(const Duration(minutes: 2));
            expect(f.port.totals, before);
            expect(f.chat.totalConfirmation.timer, isFalse);
            f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
          case 'connection':
            f.port.pushes.add({'kind': 'resync'});
          case 'refresh':
            await f.chat.loadConversations();
          case 'catchUp':
            await f.chat.catchUp();
          case 'subscription':
            await f.open();
        }
        await t.pumpAndSettle();
        expect(f.port.totals, before + 1);
        expect(f.chat.serverUnread, 0);
        expect(f.chat.unreadValue.value, 0);
        expect(f.chat.totalConfirmation, (pending: false, timer: false));
        f.chat.setVisible(false);
        await t.pump(const Duration(minutes: 2));
        expect(f.port.totals, before + 1);
      } finally {
        await f.clean(t);
      }
    });
  }

  for (final trigger in ['foreground', 'visible']) {
    testWidgets(
      'FIX12 leaving immediately retains confirmation until $trigger',
      (t) async {
        final f = Fix10Fixture();
        try {
          f.port.push(notify: false);
          await f.load();
          await f.open();
          f.port.totalFailures = 99;
          f.port.pending['a'] = 0;
          f.chat.captureRead('a')();
          f.chat.setVisible(false); // Before the failed first query settles.
          await t.pump();
          expect(f.chat.totalConfirmation, (pending: true, timer: false));
          final totals = f.port.totals, lists = f.port.directories;
          await t.pump(const Duration(hours: 1));
          expect(f.port.totals, totals);
          expect(f.port.directories, lists);
          expect(f.chat.totalConfirmation.timer, isFalse);
          f.port.totalFailures = 0;
          if (trigger == 'foreground') {
            f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
            f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
          } else {
            f.chat.setVisible(true);
          }
          await t.pumpAndSettle();
          expect(f.port.totals, totals + 1);
          expect(f.chat.unreadValue.value, 0);
          expect(f.chat.totalConfirmation, (pending: false, timer: false));
        } finally {
          await f.clean(t);
        }
      },
    );
  }

  testWidgets('FIX12 background freezes a live retry and wakes once', (
    t,
  ) async {
    final f = Fix10Fixture();
    try {
      f.port.push(notify: false);
      await f.load();
      await f.open();
      f.port.pending['a'] = 0;
      f.port.totalFailures = 99;
      f.chat.captureRead('a')();
      await t.pump();
      expect(f.chat.totalConfirmation.timer, isTrue);
      f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(f.chat.totalConfirmation, (pending: true, timer: false));
      final totals = f.port.totals, lists = f.port.directories;
      await t.pump(const Duration(minutes: 5));
      expect(f.port.totals, totals);
      expect(f.port.directories, lists);
      expect(f.chat.totalConfirmation.timer, isFalse);
      f.port.totalFailures = 0;
      f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(f.port.totals, totals + 1);
      expect(f.chat.unreadValue.value, 0);
    } finally {
      await f.clean(t);
    }
  });

  testWidgets(
    'FIX12 foreground checks pending total before a stalled directory',
    (t) async {
      final f = Fix10Fixture();
      try {
        await exhaust(t, f);
        f.chat.setVisible(true);
        f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
        final gate = f.port.directoryGate = Completer<void>();
        final totals = f.port.totals;
        f.port.totalFailures = 0;
        f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await t.pump();
        expect(gate.isCompleted, isFalse);
        expect(f.port.totals, totals + 1);
        expect(f.chat.unreadValue.value, 0);
        expect(f.chat.totalConfirmation, (pending: false, timer: false));
        gate.complete();
        await t.pumpAndSettle();
        expect(f.port.totals, totals + 1);
      } finally {
        await f.clean(t);
      }
    },
  );

  for (final settle in ['push', 'query', 'account', 'dispose']) {
    testWidgets('FIX12 $settle clears exhausted confirmation', (t) async {
      final f = Fix10Fixture();
      var disposed = false;
      try {
        await exhaust(t, f);
        switch (settle) {
          case 'push':
            f.port.pushes.add({'kind': 'unread', 'count': 0});
          case 'query':
            f.port.totalFailures = 0;
            await f.chat.loadUnread();
          case 'account':
            f.chat.reset();
          case 'dispose':
            f.chat.setVisible(false);
            f.chat.dispose();
            disposed = true;
        }
        expect(f.chat.totalConfirmation, (pending: false, timer: false));
        final totals = f.port.totals;
        if (!disposed) {
          f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
          f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
        }
        await t.pump(const Duration(minutes: 2));
        expect(f.port.totals, totals);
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

  test('FIX12 exhausted state keeps budget after an event fails', () {
    fakeAsync((clock) {
      var calls = 0;
      late final TradeChatTotalRetry retry;
      retry = TradeChatTotalRetry(() async {
        calls++;
        retry.failed(retry.revision);
      }, () => true);
      retry.begin();
      unawaited(retry.retry());
      clock.flushMicrotasks();
      for (final seconds in [5, 15, 45]) {
        clock.elapse(Duration(seconds: seconds));
      }
      expect(calls, 4);
      expect(retry.state, (pending: true, timer: false));
      retry.setActive(false);
      unawaited(retry.retry());
      clock.flushMicrotasks();
      expect(calls, 4);
      unawaited(retry.retry(wake: true));
      clock.flushMicrotasks();
      expect(calls, 5);
      expect(retry.state, (pending: true, timer: false));
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(hours: 1));
      expect(calls, 5);
      retry.cancel();
      expect(clock.pendingTimers, isEmpty);
    });
  });

  for (final relay in [false, true]) {
    for (final order in [false, true]) {
      testWidgets('FIX12 half content required relay $relay order $order', (
        t,
      ) async {
        final f = Fix10Fixture();
        final window = relay ? Fix10Window(f) : null;
        final scroll = ScrollController(initialScrollOffset: 50);
        TradeChatViewport? viewport;
        try {
          final x = (await protect(t, f, window)).single;
          final actor = window?.chat ?? f.chat;
          final message = <String, Object?>{
            ...x,
            'content': List.filled(8, 'fixture content').join('\n'),
            if (order)
              'quote': {
                'type': 'order',
                'orderNo': 'fixture-order',
                'itemName': 'Fixture order',
              },
          };
          viewport = TradeChatViewport(
            activity: () => actor.activity,
            current: () => true,
          );
          await t.pumpWidget(
            scopedApp(
              Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 500,
                    height: 300,
                    child: ListView(
                      controller: scroll,
                      padding: EdgeInsets.zero,
                      children: [
                        const SizedBox(height: 320),
                        TradeChatBubble(message, viewport: viewport),
                        const SizedBox(height: 500),
                      ],
                    ),
                  ),
                ),
              ),
              InteractionSuite.standard,
            ),
          );
          await t.pumpAndSettle();
          expect(f.chat.unreadValue.value, 1);
          final exposure = find.byType(TradeChatMessageExposure);
          // The content starts partly on screen; only geometry is inspected.
          final content = t.getRect(exposure);
          final list = t.getRect(find.byType(ListView));
          final start = content.top - list.top + scroll.offset;
          for (final visible in [-4.0, 0.0, content.height * .49]) {
            scroll.jumpTo(start - list.height + visible);
            viewport.schedule();
            await t.pumpAndSettle();
            expect(actor.unreadValue.value, 1);
            expect(f.chat.unreadValue.value, 1);
          }
          scroll.jumpTo(start - list.height + content.height * .51);
          viewport.schedule();
          await t.pumpAndSettle();
          expect(actor.unreadValue.value, 0);
          expect(f.chat.unreadValue.value, 0);
          expect(f.port.reads, ['a']);
        } finally {
          viewport?.dispose();
          await t.pumpWidget(const SizedBox());
          scroll.dispose();
          window?.dispose();
          await f.clean(t);
        }
      });
    }
  }

  test('FIX12 content threshold includes exact half and both dimensions', () {
    const content = Rect.fromLTWH(0, 0, 100, 80);
    expect(
      TradeChatViewport.contentVisible(
        content,
        const Rect.fromLTWH(0, 0, 100, 39),
      ),
      isFalse,
    );
    expect(
      TradeChatViewport.contentVisible(
        content,
        const Rect.fromLTWH(0, 0, 100, 40),
      ),
      isTrue,
    );
    expect(
      TradeChatViewport.contentVisible(
        content,
        const Rect.fromLTWH(0, 0, 49, 80),
      ),
      isFalse,
    );
    expect(
      TradeChatViewport.contentVisible(
        content,
        const Rect.fromLTWH(0, 0, 50, 80),
      ),
      isTrue,
    );
    expect(TradeChatViewport.contentVisible(Rect.zero, content), isFalse);
  });

  testWidgets('FIX12 relay Y then X accepts new sequence and refuses stale X', (
    t,
  ) async {
    final f = Fix10Fixture();
    final window = Fix10Window(f);
    try {
      final rows = await protect(t, f, window, count: 2);
      final x = rows.first, y = rows.last;
      window.chat.activity.captureRender([y])();
      await t.pumpAndSettle();
      expect(f.chat.unreadValue.value, 1);
      expect(window.chat.unreadValue.value, 1);
      // Same sender/opening, but older/equal and missing frame sequences cannot
      // release X even though it is a valid message in this active viewport.
      for (final sequence in [0, 1, null]) {
        await window.port.displayed({
          'ref': 'a',
          'count': 0,
          'ids': <int>[],
          'seenIds': [x['id']],
          'frameSequence': ?sequence,
        });
        expect(f.chat.unreadValue.value, 1);
      }
      window.chat.activity.captureRender([x])();
      await t.pumpAndSettle();
      expect(f.chat.unreadValue.value, 0);
      expect(window.chat.unreadValue.value, 0);
      await f.chat.loadUnread();
      expect(f.chat.serverUnread, 0);
      expect(f.chat.unreadValue.value, 0);
      expect(f.port.reads, ['a']);
    } finally {
      window.dispose();
      await f.clean(t);
    }
  });

  test(
    'FIX12 frame ordering is isolated by sender account and conversation',
    () {
      final frames = TradeChatFrames();
      expect(frames.next(0, 'a'), 1);
      expect(frames.next(0, 'a'), 2);
      expect(frames.next(0, 'b'), 1);
      expect(frames.accept(0, 'first', 'a', 2), isTrue);
      expect(frames.accept(0, 'first', 'a', 1), isFalse);
      expect(frames.accept(0, 'first', 'a', 2), isFalse);
      expect(frames.accept(0, 'second', 'a', 1), isTrue);
      expect(frames.accept(0, 'first', 'b', 1), isTrue);
      expect(frames.next(1, 'a'), 1);
      expect(frames.accept(1, 'first', 'a', 1), isTrue);
    },
  );
}

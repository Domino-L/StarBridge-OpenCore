import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_exposure.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_viewport.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'marketplace_chat_p2fix10_test.dart'
    show Fix10Fixture, Fix10Port, Fix10Window;
import 'marketplace_chat_p2fix12_test.dart' show exhaust, protect;

class _Port extends Fix10Port {
  int histories = 0;
  Completer<void>? historyGate;
  final calls = <String>[];

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    calls.add(op);
    if (op == 'history') {
      histories++;
      if (historyGate case final gate?) await gate.future;
    }
    return super.chat(op, input);
  }
}

class _Fixture extends Fix10Fixture {
  final _port = _Port();
  @override
  _Port get port => _port;
}

void main() {
  for (final trigger in ['foreground', 'connection', 'catchUp']) {
    for (final late in [false, true]) {
      testWidgets('FIX13 $trigger stalled total independent late $late', (
        t,
      ) async {
        final f = _Fixture();
        try {
          await exhaust(t, f);
          await f.open();
          await t.pumpAndSettle();
          f.port.totalFailures = 0;
          final total = f.port.totalGate = Completer<void>();
          f.port.messages['c'] = [];
          f.port.pending['c'] = 0;
          final offline = f.port.push(notify: false);
          final totals = f.port.totals, lists = f.port.directories;
          final histories = f.port.histories;
          f.port.calls.clear();
          var done = trigger != 'catchUp';
          switch (trigger) {
            case 'foreground':
              f.chat.didChangeAppLifecycleState(AppLifecycleState.paused);
              f.chat.didChangeAppLifecycleState(AppLifecycleState.resumed);
            case 'connection':
              f.port.pushes.add({'kind': 'resync'});
            case 'catchUp':
              unawaited(f.chat.catchUp().then((_) => done = true));
          }
          await t.pumpAndSettle();
          expect(total.isCompleted, isFalse);
          expect(f.port.totals, totals + 1);
          expect(f.port.directories, lists + 1);
          expect(f.port.histories, greaterThan(histories));
          expect(f.port.calls.take(3), ['unread', 'conversations', 'history']);
          expect(f.chat.conversations.any((r) => r['ref'] == 'c'), isTrue);
          expect(f.chat.thread.any((r) => r['id'] == offline['id']), isTrue);
          expect(f.chat.threadLoading, isFalse);
          expect(f.chat.totalConfirmation.pending, isTrue);
          expect(done, isTrue);
          if (late) {
            await t.pump(const Duration(seconds: 20));
            await t.pump();
            expect(f.chat.totalConfirmation, (pending: true, timer: false));
            expect(f.port.totals, totals + 1);
            expect(f.port.directories, lists + 1);
            expect(f.chat.threadFailed, isFalse);
          }
          total.complete();
          await t.pumpAndSettle();
          expect(f.chat.serverUnread, 1);
          expect(f.chat.totalConfirmation, (pending: false, timer: false));
          expect(f.port.totals, totals + 1);
        } finally {
          await f.clean(t);
        }
      });
    }
  }

  for (final newer in ['account', 'push', 'query']) {
    testWidgets('FIX13 late total cannot replace newer $newer', (t) async {
      final f = _Fixture();
      try {
        await exhaust(t, f);
        await f.open();
        await t.pumpAndSettle();
        f.port.totalFailures = 0;
        final total = f.port.totalGate = Completer<void>();
        unawaited(f.chat.catchUp());
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 20));
        await t.pump();
        expect(f.chat.totalConfirmation.pending, isTrue);
        switch (newer) {
          case 'account':
            f.chat.reset();
            f.port.totalGate = null;
            f.port.pending['b'] = 2;
            await f.load();
          case 'push':
            f.port.pushes.add({'kind': 'unread', 'count': 2});
          case 'query':
            f.port.totalGate = null;
            f.port.pending['b'] = 2;
            await f.chat.loadUnread();
        }
        expect(f.chat.serverUnread, 2);
        total.complete();
        await t.pumpAndSettle();
        expect(f.chat.serverUnread, 2);
        expect(f.chat.totalConfirmation, (pending: false, timer: false));
      } finally {
        await f.clean(t);
      }
    });
  }

  for (final pending in [false, true]) {
    testWidgets('FIX13B directory expiry stops batch pending $pending', (
      t,
    ) async {
      final f = _Fixture();
      try {
        if (pending) {
          await exhaust(t, f);
        } else {
          await f.load();
        }
        await f.open();
        await t.pumpAndSettle();
        f.port.totalFailures = 0;
        if (pending) f.port.totalGate = Completer<void>();
        final directory = f.port.directoryGate = Completer<void>();
        final histories = f.port.histories, totals = f.port.totals;
        var done = false;
        unawaited(f.chat.catchUp().then((_) => done = true));
        await t.pump();
        await t.pump(const Duration(seconds: 20));
        await t.pump();
        expect(f.port.histories, histories);
        expect(f.port.totals, totals + (pending ? 1 : 0));
        expect(f.chat.threadLoading, isFalse);
        expect(f.chat.error, 'marketplace.read_timeout');
        expect(done, isTrue);
        if (pending) {
          expect(f.chat.totalConfirmation, (pending: true, timer: false));
          f.port.totalGate!.complete();
        }
        directory.complete();
        await t.pumpAndSettle();
        expect(f.port.histories, histories);
        expect(f.chat.threadFailed, isFalse);
      } finally {
        await f.clean(t);
      }
    });
  }

  testWidgets(
    'FIX13B pending total preserves directory/history shared deadline',
    (t) async {
      final f = _Fixture();
      try {
        await exhaust(t, f);
        await f.open();
        await t.pumpAndSettle();
        f.port.totalFailures = 0;
        final total = f.port.totalGate = Completer<void>();
        final directory = f.port.directoryGate = Completer<void>();
        final history = f.port.historyGate = Completer<void>();
        final histories = f.port.histories, totals = f.port.totals;
        var done = false;
        unawaited(f.chat.catchUp().then((_) => done = true));
        await t.pump();
        await t.pump(const Duration(seconds: 8));
        directory.complete();
        await t.pumpAndSettle();
        expect(f.port.histories, histories + 1);
        expect(f.port.totals, totals + 1);
        expect(total.isCompleted, isFalse);
        expect(f.chat.threadLoading, isTrue);
        await t.pump(const Duration(seconds: 11));
        expect(done, isFalse);
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(done, isTrue);
        expect(f.chat.threadError, 'marketplace.read_timeout');
        expect(f.chat.threadLoading, isFalse);
        expect(f.chat.totalConfirmation, (pending: true, timer: false));
        expect(f.port.totals, totals + 1);
        total.complete();
        history.complete();
        await t.pumpAndSettle();
        expect(f.chat.totalConfirmation, (pending: false, timer: false));
        expect(f.chat.threadError, 'marketplace.read_timeout');
      } finally {
        if (f.port.historyGate case final gate? when !gate.isCompleted) {
          gate.complete();
        }
        await f.clean(t);
      }
    },
  );

  for (final relay in [false, true]) {
    testWidgets('FIX13 tall protected message accumulates relay $relay', (
      t,
    ) async {
      final f = Fix10Fixture();
      final window = relay ? Fix10Window(f) : null;
      final scroll = ScrollController(initialScrollOffset: 350);
      TradeChatViewport? viewport;
      try {
        final x = (await protect(t, f, window)).single;
        final actor = window?.chat ?? f.chat;
        // 40 lines, 79 characters: within the 150-character composer limit.
        final message = {...x, 'content': List.filled(40, 'x').join('\n')};
        viewport = TradeChatViewport(
          activity: () => actor.activity,
          current: () => true,
        );
        var height = 300.0;
        late StateSetter resize;
        await t.pumpWidget(
          scopedApp(
            Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  resize = setState;
                  return Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 500,
                      height: height,
                      child: ListView(
                        controller: scroll,
                        padding: EdgeInsets.zero,
                        children: [
                          const SizedBox(height: 500),
                          TradeChatBubble(message, viewport: viewport),
                          const SizedBox(height: 500),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        await t.pumpAndSettle();
        // Inspect geometry only while the content is partly on screen.
        final content = t.getRect(find.byType(TradeChatMessageExposure));
        final list = t.getRect(find.byType(ListView));
        expect(content.height, greaterThan(list.height * 2));
        expect('${message['content']}'.length, lessThanOrEqualTo(150));
        final start = content.top - list.top + scroll.offset;
        Future<void> show(double top, double amount) async {
          scroll.jumpTo(start + top);
          viewport!.schedule();
          await t.pumpAndSettle();
          // Every single frame is below the ordinary half-area threshold.
          expect(amount / content.height, lessThan(.5));
        }

        // Repeated/overlapping exposures must not add the same pixels twice.
        await show(0, list.height);
        await show(0, list.height);
        await show(content.height * .49 - list.height, list.height);
        expect(actor.unreadValue.value, 1);
        expect(f.chat.unreadValue.value, 1);

        // Resize resets coverage. Only a small overlapping band is added now.
        resize(() => height = 280);
        await t.pumpAndSettle();
        await show(content.height * .49 - 280, 280);
        await show(content.height * .60 - 280, 280);
        expect(actor.unreadValue.value, 1);
        expect(f.chat.unreadValue.value, 1);

        // Read the remaining content in overlapping slices at fixed size.
        for (
          double top = content.height * .60 - 280;
          top < content.height;
          top += 100
        ) {
          await show(top, 280);
        }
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

  test(
    'FIX13 coverage unions pixels and resets for content and viewport size',
    () {
      final coverage = TradeChatExposureCoverage();
      const content = Rect.fromLTWH(0, 0, 100, 1000);
      const clip = Rect.fromLTWH(0, 0, 100, 200);
      expect(coverage.visible(content, clip), isFalse);
      expect(coverage.visible(content, clip), isFalse);
      expect(coverage.visible(content.translate(0, -200), clip), isFalse);
      expect(coverage.visible(content.translate(0, -299), clip), isFalse);
      expect(coverage.visible(content.translate(0, -300), clip), isTrue);
      const resized = Rect.fromLTWH(0, 0, 100, 190);
      expect(coverage.visible(content.translate(0, -300), resized), isFalse);
      expect(coverage.visible(content, resized), isFalse);
      const taller = Rect.fromLTWH(0, 0, 100, 1200);
      expect(coverage.visible(taller.translate(0, -190), resized), isFalse);
      expect(coverage.visible(taller.translate(0, -380), resized), isFalse);
    },
  );

  test('FIX13 normal content still requires half in one frame', () {
    final coverage = TradeChatExposureCoverage();
    const content = Rect.fromLTWH(0, 0, 100, 300);
    const clip = Rect.fromLTWH(0, 0, 100, 200);
    expect(coverage.visible(content.translate(0, 100), clip), isFalse);
    expect(coverage.visible(content.translate(0, -200), clip), isFalse);
    expect(coverage.visible(content.translate(0, 50), clip), isTrue);
  });

  test('FIX13 horizontal clipping uses actual area union', () {
    final coverage = TradeChatExposureCoverage();
    const content = Rect.fromLTWH(0, 0, 100, 1000);
    const clip = Rect.fromLTWH(0, 0, 50, 200);
    for (var top = 0; top < 800; top += 200) {
      expect(
        coverage.visible(content.translate(0, -top.toDouble()), clip),
        isFalse,
      );
    }
    expect(coverage.visible(content.translate(0, -800), clip), isTrue);
  });
}

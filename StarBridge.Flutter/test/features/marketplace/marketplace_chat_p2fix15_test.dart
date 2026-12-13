import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

const _refused = MarketplaceTradeError('marketplace.authorization_refused');

class _Port implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final calls = <String>[];
  Completer<MarketRow>? nextUnread;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) async {
    calls.add(operation);
    switch (operation) {
      case 'unread':
        final gate = nextUnread;
        nextUnread = null;
        return gate == null ? {'count': 3} : gate.future;
      case 'conversations':
        return {
          'rows': [
            {'ref': 'fixture', 'unread': 0},
          ],
        };
      case 'history':
        return {
          'rows': [
            {'id': 1, 'mine': true, 'read': true, 'content': 'fixture'},
          ],
        };
      default:
        return {};
    }
  }

  int count(String operation) => calls.where((op) => op == operation).length;
}

class _Fixture {
  final port = _Port();
  late final chat = MarketplaceChatController(port);
  bool disposed = false;

  Future<void> open() async {
    chat.setVisible(true);
    await chat.open('fixture');
  }

  Future<void> expectSync(WidgetTester tester) async {
    final reconnect = port.calls.length;
    port.pushes.add({'kind': 'resync'});
    await tester.pump();
    expect(
      port.calls.skip(reconnect),
      containsAllInOrder(['conversations', 'unread', 'history']),
    );
    final tick = port.calls.length;
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
    expect(
      port.calls.skip(tick),
      containsAllInOrder(['conversations', 'unread', 'history']),
    );
  }

  Future<void> expectBlocked(WidgetTester tester) async {
    final calls = List<String>.of(port.calls);
    port.pushes.add({'kind': 'resync'});
    await tester.pump();
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
    await chat.loadConversations(automatic: true);
    expect(port.calls, calls);
  }

  void dispose() {
    if (disposed) return;
    chat.setVisible(false);
    chat.dispose();
    disposed = true;
  }

  void clean() {
    if (!disposed) dispose();
    // testWidgets runs in FakeAsync; never await a stream close here.
    unawaited(port.pushes.close());
  }
}

void main() {
  for (final (recovered, refused) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    testWidgets('FIX15 newer total recovery=$recovered refusal=$refused', (
      tester,
    ) async {
      final f = _Fixture();
      addTearDown(f.clean);
      await f.open();
      final oldTotal = f.port.nextUnread = Completer<MarketRow>();
      final refresh = f.chat.catchUp();
      await tester.pump();
      expect(f.port.count('unread'), 1);
      if (recovered) {
        f.chat.updateAccountPhase(TradeChatAccountPhase.recovering);
        f.chat.updateAccountPhase(TradeChatAccountPhase.ready);
        await tester.pump();
        expect(f.port.count('unread'), 1);
      }
      final newerTotal = f.port.nextUnread = Completer<MarketRow>();
      final newer = f.chat.loadUnread();
      expect(f.port.count('unread'), 2);

      oldTotal.completeError(_refused);
      await refresh;
      await tester.pump();
      expect(newerTotal.isCompleted, isFalse);
      expect(f.port.count('unread'), 2);
      expect(f.port.count('history'), 2);
      expect(f.chat.serverUnread, isNull);
      expect(f.chat.totalConfirmation, (pending: false, timer: false));

      if (refused) {
        newerTotal.completeError(_refused);
      } else {
        newerTotal.complete({'count': 7});
      }
      await newer;
      if (refused) {
        await f.expectBlocked(tester);
      } else {
        expect(f.chat.serverUnread, 7);
        await f.expectSync(tester);
      }
      f.dispose();
    });
  }

  for (final phase in [
    TradeChatAccountPhase.recovering,
    TradeChatAccountPhase.confirming,
  ]) {
    for (final refused in [false, true]) {
      testWidgets('FIX15 $phase late refusal confirms once refusal=$refused', (
        tester,
      ) async {
        final f = _Fixture();
        addTearDown(f.clean);
        await f.open();
        final oldTotal = f.port.nextUnread = Completer<MarketRow>();
        final refresh = f.chat.catchUp();
        await tester.pump();
        expect(f.port.count('unread'), 1);
        f.chat.updateAccountPhase(phase);
        f.chat.updateAccountPhase(TradeChatAccountPhase.ready);
        await tester.pump();
        // Recovery inside this refresh has not issued another total yet.
        expect(f.port.count('unread'), 1);
        final confirmation = f.port.nextUnread = Completer<MarketRow>();
        oldTotal.completeError(_refused);
        await refresh;
        await tester.pump();
        expect(f.port.count('unread'), 2);
        expect(f.port.count('history'), 2);
        expect(f.chat.serverUnread, isNull);
        expect(confirmation.isCompleted, isFalse);
        expect(f.chat.totalConfirmation, (pending: false, timer: false));

        if (refused) {
          confirmation.completeError(_refused);
        } else {
          confirmation.complete({'count': 7});
        }
        await tester.pump();
        expect(f.port.count('unread'), 2);
        if (refused) {
          expect(f.chat.serverUnread, isNull);
          await f.expectBlocked(tester);
        } else {
          expect(f.chat.serverUnread, 7);
          await f.expectSync(tester);
        }
        f.dispose();
      });
    }
  }
}

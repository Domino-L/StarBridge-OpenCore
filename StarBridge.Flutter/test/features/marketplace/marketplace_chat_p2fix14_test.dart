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
  int total = 3;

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
        return gate == null ? {'count': total} : gate.future;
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
  for (final replacement in ['query', 'push', 'read', 'recovery']) {
    testWidgets('FIX14 stale refusal after $replacement keeps automatic sync', (
      tester,
    ) async {
      final f = _Fixture();
      addTearDown(f.clean);
      await f.open();
      final oldTotal = f.port.nextUnread = Completer<MarketRow>();
      final histories = f.port.count('history');
      final refresh = f.chat.catchUp();
      await tester.pump();
      expect(f.port.count('unread'), 1);
      expect(oldTotal.isCompleted, isFalse);

      switch (replacement) {
        case 'query':
          await f.chat.loadUnread();
        case 'push':
          f.port.pushes.add({'kind': 'unread', 'count': f.port.total});
        case 'read':
          f.chat.captureRead('fixture')();
          await tester.pump();
        case 'recovery':
          f.chat.updateAccountPhase(TradeChatAccountPhase.recovering);
          f.chat.updateAccountPhase(TradeChatAccountPhase.ready);
          await f.chat.loadUnread();
      }
      expect(f.chat.serverUnread, 3);
      expect(f.chat.totalConfirmation, (pending: false, timer: false));
      oldTotal.completeError(_refused);
      await refresh;
      await tester.pump();
      // No explicit open/manual list reload: those would clear _autoBlocked.
      expect(f.port.count('history'), greaterThan(histories));
      expect(f.chat.serverUnread, 3);
      expect(f.chat.totalConfirmation, (pending: false, timer: false));

      final beforeReconnect = List<String>.of(f.port.calls);
      f.port.pushes.add({'kind': 'resync'});
      await tester.pump();
      expect(
        f.port.calls.skip(beforeReconnect.length),
        containsAllInOrder(['conversations', 'unread', 'history']),
      );
      final beforeTick = f.port.calls.length;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pump();
      expect(
        f.port.calls.skip(beforeTick),
        containsAllInOrder(['conversations', 'unread', 'history']),
      );
      f.dispose();
    });
  }

  testWidgets('FIX14 current refusal still blocks automatic sync', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.clean);
    await f.open();
    final total = f.port.nextUnread = Completer<MarketRow>();
    final histories = f.port.count('history');
    final refresh = f.chat.catchUp();
    await tester.pump();
    total.completeError(_refused);
    await refresh;
    expect(f.port.count('history'), histories);
    expect(f.chat.serverUnread, isNull);
    final calls = List<String>.of(f.port.calls);
    f.port.pushes.add({'kind': 'resync'});
    await tester.pump();
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    await tester.pump();
    expect(f.port.calls, calls);
    await f.chat.loadConversations(automatic: true);
    expect(f.port.calls, calls);
    f.dispose();
  });

  testWidgets('FIX14 stale refusal preserves a newer pending confirmation', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.clean);
    await f.open();
    final oldTotal = f.port.nextUnread = Completer<MarketRow>();
    final old = f.chat.loadUnread();
    final newerTotal = f.port.nextUnread = Completer<MarketRow>();
    f.chat.captureRead('fixture')();
    await tester.pump();
    expect(f.port.count('unread'), 2);
    expect(f.chat.totalConfirmation, (pending: true, timer: false));
    oldTotal.completeError(_refused);
    await old;
    expect(f.chat.totalConfirmation, (pending: true, timer: false));
    newerTotal.complete({'count': 0});
    await tester.pump();
    expect(f.chat.serverUnread, 0);
    expect(f.chat.totalConfirmation, (pending: false, timer: false));
    final histories = f.port.count('history');
    await f.chat.catchUp();
    expect(f.port.count('history'), histories + 1);
    f.dispose();
  });

  for (final ending in ['reset', 'dispose']) {
    testWidgets('FIX14 refusal after $ending does not change state or throw', (
      tester,
    ) async {
      final f = _Fixture();
      addTearDown(f.clean);
      await f.open();
      await f.chat.loadUnread();
      var notifications = 0;
      f.chat.addListener(() => notifications++);
      final total = f.port.nextUnread = Completer<MarketRow>();
      final pending = f.chat.loadUnread();
      if (ending == 'dispose') {
        f.dispose();
      } else {
        f.chat.reset();
        f.port.total = 7;
        await f.chat.loadUnread();
      }
      final unread = f.chat.serverUnread;
      final confirmation = f.chat.totalConfirmation;
      final calls = List<String>.of(f.port.calls);
      final notified = notifications;
      total.completeError(_refused);
      await pending;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(f.chat.serverUnread, unread);
      expect(f.chat.totalConfirmation, confirmation);
      expect(f.port.calls, calls);
      expect(notifications, notified);
      if (ending == 'reset') {
        await f.chat.loadConversations(automatic: true);
        expect(f.port.count('conversations'), 1);
      }
      f.dispose();
    });
  }
}

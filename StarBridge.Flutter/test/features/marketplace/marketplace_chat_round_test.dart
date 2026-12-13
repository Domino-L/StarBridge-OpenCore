import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_trades_round_test.dart' show settle;

class _Port implements MarketplaceChatPort {
  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => const Stream.empty();
  int newest = 25;
  bool blocked = false;
  bool blockNewest = false;
  String? failure;
  final gate = Completer<MarketRow>();
  final cursors = <int?>[];
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op != 'history') return {'rows': [], 'total': 0};
    if (failure != null) throw MarketplaceTradeError(failure!);
    final before = input['before'] as int?;
    cursors.add(before);
    if (blockNewest || blocked && before != null) return gate.future;
    final end = before == null ? newest : before - 1;
    return {
      'rows': [
        for (var id = end; id > 0 && id > end - 20; id--)
          {'id': id, 'content': 'm$id'},
      ],
    };
  }
}

void main() {
  testWidgets(
    'first catch-up page timeout records gap and retries newest history',
    (tester) async {
      final p = _Port();
      final c = MarketplaceChatController(p);
      addTearDown(c.dispose);
      await c.open('p1');
      p.newest = 45;
      p.blockNewest = true;
      unawaited(c.catchUp());
      await settle(tester);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(c.threadLoading, isFalse);
      expect(c.hasGap, isFalse);
      expect(c.gapStartId, isNull);
      expect(c.threadFailed, isTrue);
      expect(c.thread, hasLength(20));
      p.blockNewest = false;
      await c.retryHistory();
      expect(c.hasGap, isFalse);
      expect(c.thread.last['id'], 45);
      p.gate.complete({
        'rows': [
          {'id': 999},
        ],
      });
      await settle(tester);
      expect(c.thread.last['id'], 45);
    },
  );

  test(
    'explicit history retry permits recovery after authorization refusal',
    () async {
      final p = _Port();
      final c = MarketplaceChatController(p);
      addTearDown(c.dispose);
      await c.open('p1');
      p.failure = 'marketplace.forbidden';
      await c.retryHistory();
      expect(c.threadFailed, isTrue);
      p.failure = null;
      await c.retryHistory();
      expect(c.threadFailed, isFalse);
      expect(c.thread, hasLength(20));
    },
  );

  testWidgets(
    'chat catch-up stops at 20s, retains gap and continues without resetting messages',
    (tester) async {
      final p = _Port();
      final c = MarketplaceChatController(p);
      addTearDown(c.dispose);
      await c.open('p1');
      p.newest = 85;
      p.blocked = true;
      unawaited(c.catchUp());
      await settle(tester);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(c.threadLoading, isFalse);
      expect(c.threadFailed, isTrue);
      expect(c.hasGap, isTrue);
      expect(c.gapStartId, 66);
      expect(c.thread.first['id'], 6);
      expect(c.thread.last['id'], 85);
      p.blocked = false;
      await c.loadOlder();
      expect(p.cursors.last, 66);
      expect(c.gapStartId, 46);
      p.gate.complete({
        'rows': [
          {'id': 999},
        ],
      });
      await settle(tester);
      expect(c.thread.any((m) => m['id'] == 999), isFalse);
      await c.loadOlder();
      await c.loadOlder();
      expect(c.hasGap, isFalse);
      await c.loadOlder();
      expect(
        c.thread.map((m) => m['id']).toSet(),
        containsAll(List.generate(85, (i) => i + 1)),
      );
    },
  );
}

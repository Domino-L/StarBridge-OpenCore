import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

List<MarketRow> page(int lo, int hi) => [
  for (var id = lo; id <= hi; id++) {'id': id},
];

void main() {
  test('only adjacent or overlapping history proofs join', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.stale = true;
    log.merge({'id': 71});
    log.apply(page(51, 70));
    expect(log.covered, [(lo: 6, hi: 25), (lo: 51, hi: 70)]);
    expect(log.gapStartId, 51);
    log.apply(page(31, 50), before: log.before);
    expect(log.gapStartId, 31);
    log.apply(page(11, 30), before: log.before);
    expect(log.hasGap, isFalse);
    expect(log.covered, [(lo: 6, hi: 70)]);
    expect(log.messages.map((m) => m['id']), [
      for (var id = 6; id <= 71; id++) id,
    ]);
  });

  test('an empty first page proves nothing before 25 messages arrive', () {
    final log = TradeChatThreadLog()..apply([]);
    expect(log.covered, isEmpty);
    expect(log.end, isFalse);
    log.stale = true;
    log.apply(page(6, 25));
    expect(log.hasGap, isFalse);
    expect(log.end, isFalse);
    expect(log.before, 6);
    log.apply(page(1, 5), before: 6);
    expect(log.covered, [(lo: 0, hi: 25)]);
    expect(log.messages, hasLength(25));
  });

  test('cached messages never extend history proof, even when non-stale', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.merge({'id': 26});
    expect(log.covered.last.hi, 25);
    log.merge({'id': 27});
    expect(log.covered.last.hi, 25);
    log.stale = true;
    log.merge({'id': 80});
    expect(log.covered.last.hi, 25);
    expect(log.messages, hasLength(23));
  });

  test('invalid pages mutate neither messages nor coverage nor stale', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.stale = true;
    for (final rows in [
      page(1, 6),
      List<MarketRow>.filled(20, {'id': 0}),
      <MarketRow>[
        {'id': 0},
      ],
      <MarketRow>[{}],
    ]) {
      expect(() => log.apply(rows, before: 6), throwsFormatException);
      expect(log.covered, [(lo: 6, hi: 25)]);
      expect(log.messages, hasLength(20));
      expect(log.stale, isTrue);
      if (rows.every((row) => TradeChatThreadLog.id(row) <= 0)) {
        expect(() => log.apply(rows), throwsFormatException);
        expect(log.covered, [(lo: 6, hi: 25)]);
        expect(log.stale, isTrue);
      }
    }
  });

  test(
    'sparse before page proves through cursor minus one and short reaches zero',
    () {
      final log = TradeChatThreadLog()..apply(page(101, 120));
      log.apply([
        for (var id = 1; id <= 20; id++) {'id': id * 3},
      ], before: 101);
      expect(log.covered, [(lo: 3, hi: 120)]);
      log.apply(page(1, 2), before: 3);
      expect(log.end, isTrue);
    },
  );

  test('empty older gap page preserves coverage and permits later repair', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.stale = true;
    log.apply(page(51, 70));
    final covered = log.covered;
    log.apply([], before: 51);
    expect(log.covered, covered);
    expect(log.gapStartId, 51);
    expect(log.end, isFalse);
    expect(log.uiEnd, isFalse);
    expect(log.autoLoadPaused, isTrue);
    log.apply(page(31, 50), before: 51);
    log.apply(page(11, 30), before: 31);
    expect(log.hasGap, isFalse);
    expect(log.autoLoadPaused, isFalse);
    expect(log.covered, [(lo: 6, hi: 70)]);
  });

  test('empty latest preserves existing proof, messages and stale', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.stale = true;
    log.apply(page(51, 70));
    log.stale = true;
    final covered = log.covered;
    expect(() => log.apply([]), throwsFormatException);
    expect(log.covered, covered);
    expect(log.messages, hasLength(40));
    expect(log.stale, isTrue);
    expect(log.hasGap, isTrue);
    log.apply(page(51, 70));
    expect(log.stale, isFalse);
  });

  test('empty older single interval only pauses automatic loading', () {
    final log = TradeChatThreadLog()..apply(page(6, 25));
    log.apply([], before: 6);
    expect(log.covered, [(lo: 6, hi: 25)]);
    expect(log.end, isFalse);
    expect(log.uiEnd, isFalse);
    expect(log.autoLoadPaused, isTrue);
    log.stale = true;
    expect(log.uiEnd, isFalse);
    expect(log.autoLoadPaused, isFalse);
    log.apply(page(6, 25));
    log.apply(page(1, 5), before: 6);
    expect(log.end, isTrue);
  });

  test(
    'empty latest with only pushed messages cannot prove an empty thread',
    () {
      final log = TradeChatThreadLog()..merge({'id': 25});
      expect(() => log.apply([]), throwsFormatException);
      expect(log.covered, isEmpty);
      expect(log.messages.single['id'], 25);
      expect(log.stale, isTrue);
    },
  );

  test('LRU retains at most 20 complete logs and reset discards all', () {
    final logs = TradeChatThreadLogs();
    for (var i = 0; i < 20; i++) {
      logs.obtain('$i').apply(page(1, 2));
    }
    final first = logs.obtain('0');
    logs.markStale();
    expect(first.stale, isTrue);
    logs.obtain('20');
    expect(logs['1'], isNull);
    expect(identical(logs['0'], first), isTrue);
    expect(logs.obtain('1').covered, isEmpty);
    expect(logs['2'], isNull);
    logs.clear();
    expect(logs['0'], isNull);
  });
}

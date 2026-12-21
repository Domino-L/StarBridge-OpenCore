import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_controller.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_models.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_port.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';

import 'journal_fixtures.dart';

void main() {
  late _Port port;
  late DateTime now;
  late JournalController controller;

  setUp(() {
    port = _Port();
    now = DateTime(2028, 1, 31);
    controller = JournalController(port, now: () => now);
    addTearDown(() async {
      controller.dispose();
      await port.changes.close();
    });
  });

  test('crosses years and follows the current month on resume', () async {
    await controller.setVisible(true);
    expect(controller.selectedMonth, DateTime(2028, 1));
    await controller.previousMonth();
    expect(controller.month!.data!.month, DateTime(2027, 12));
    await controller.nextMonth();
    await controller.selectMonth(DateTime(2027, 10, 31));
    expect(controller.selectedMonth, DateTime(2027, 10));
    await controller.currentMonth();
    await controller.setVisible(false);
    now = DateTime(2028, 2, 1);
    await controller.setVisible(true);
    expect(port.months, [
      '2028-01',
      '2027-12',
      '2028-01',
      '2027-10',
      '2028-01',
      '2028-02',
    ]);
    expect(port.histories, 0);
  });

  test('late success and failure cannot replace a newer month', () async {
    await controller.setVisible(true);
    final older = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final first = controller.previousMonth();
    final oldRead = port.reads.last;
    expect(controller.loadingMonth, isTrue);
    expect(controller.month, isNull);
    final newer = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final second = controller.nextMonth();
    expect(oldRead.cancelled, isTrue);
    older.complete(JournalMonth.parse(monthWire(month: '2027-12')));
    await first;
    expect(controller.loadingMonth, isTrue);
    expect(controller.month, isNull);
    await controller.previousMonth();
    newer.completeError(StateError('late'));
    await second;
    expect(controller.month!.data!.month, DateTime(2027, 12));
    expect(controller.loadingMonth, isFalse);
  });

  test('history survives month changes and ignores older replies', () async {
    await controller.setVisible(true);
    final slow = port.nextHistory = Completer<JournalResult<JournalHistory>>();
    final pending = controller.loadHistory();
    await controller.previousMonth();
    expect(controller.loadingHistory, isTrue);
    await controller.loadHistory();
    slow.complete(JournalHistory.parse(historyWire(empty: true)));
    await pending;
    expect(controller.history!.state, LocalRecordsState.ok);
    expect(controller.month!.data!.month, DateTime(2027, 12));
    expect(controller.loadingHistory, isFalse);
  });

  test('owner change clears both results before reloading', () async {
    await controller.setVisible(true);
    await controller.previousMonth();
    await controller.loadHistory();
    final month = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final history = port.nextHistory =
        Completer<JournalResult<JournalHistory>>();
    port.generation++;
    port.changes.add(null);
    expect(controller.selectedMonth, DateTime(2028, 1));
    expect(controller.month, isNull);
    expect(controller.history, isNull);
    expect(controller.loadingMonth, isTrue);
    expect(controller.loadingHistory, isTrue);
    final empty = monthWire(month: '2028-01', empty: true);
    month.complete(JournalMonth.parse(empty));
    history.complete(JournalHistory.parse(historyWire(empty: true)));
    await pumpEventQueue();
    expect(controller.month!.state, LocalRecordsState.empty);
    expect(controller.history!.state, LocalRecordsState.empty);
  });

  test('generation drift drops pending data before the owner event', () async {
    final slow = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final pending = controller.setVisible(true);
    port.generation++;
    final fresh = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    slow.complete(JournalMonth.parse(monthWire(month: '2028-01')));
    await pending;
    expect(controller.month, isNull);
    expect(controller.loadingMonth, isTrue);
    final empty = monthWire(month: '2028-01', empty: true);
    fresh.complete(JournalMonth.parse(empty));
    await pumpEventQueue();
    expect(controller.month!.state, LocalRecordsState.empty);
  });

  test('the same account announcing itself re-reads in place', () async {
    await controller.setVisible(true);
    await controller.previousMonth();
    final shown = controller.month;
    final slow = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    port.changes.add(null);
    expect(controller.month, same(shown));
    expect(controller.selectedMonth, DateTime(2027, 12));
    slow.complete(JournalMonth.parse(monthWire(month: '2027-12')));
    await pumpEventQueue();
    expect(controller.month!.data!.month, DateTime(2027, 12));
    expect(controller.loadingMonth, isFalse);
  });

  test('coming back keeps the month on screen while it re-reads', () async {
    await controller.setVisible(true);
    await controller.loadHistory();
    final shown = controller.month;
    await controller.setVisible(false);
    expect(controller.month, same(shown));
    final slow = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final pending = controller.setVisible(true);
    expect(controller.month, same(shown));
    expect(controller.history, isNotNull);
    slow.complete(const JournalResult.unavailable());
    await pending;
    expect(controller.month, same(shown));
  });

  testWidgets('hiding cancels both reads until resume', (tester) async {
    await controller.load();
    await controller.loadHistory();
    await controller.previousMonth();
    expect(port.reads, isEmpty);
    await controller.setVisible(true);
    final month = port.nextMonth = Completer<JournalResult<JournalMonth>>();
    final history = port.nextHistory =
        Completer<JournalResult<JournalHistory>>();
    final pending = [controller.previousMonth(), controller.loadHistory()];
    await controller.setVisible(false);
    expect(port.reads.last.cancelled, isTrue);
    expect(port.reads[1].cancelled, isTrue);
    month.complete(JournalMonth.parse(monthWire(month: '2027-12')));
    history.complete(JournalHistory.parse(historyWire()));
    await Future.wait(pending);
    await controller.load();
    await controller.loadHistory();
    await controller.nextMonth();
    await tester.pump(const Duration(hours: 1));
    // 2027-12 was still loading and history had already answered once.
    expect(controller.month, isNull);
    expect(controller.loadingMonth, isFalse);
    expect(controller.loadingHistory, isFalse);
    expect(port.reads, hasLength(3));
    await controller.setVisible(true);
    await controller.setVisible(true);
    expect(port.months, ['2028-01', '2027-12', '2027-12']);
    expect(port.histories, 2);
    expect(controller.history!.state, LocalRecordsState.ok);
    await controller.setVisible(false);
    port.generation++;
    port.changes.add(null);
    expect(port.reads, hasLength(5));
    expect(controller.selectedMonth, DateTime(2028, 1));
  });

  test('opt-out on either request removes data from both views', () async {
    await controller.setVisible(true);
    final history = port.nextHistory =
        Completer<JournalResult<JournalHistory>>();
    final pending = controller.loadHistory();
    history.complete(JournalHistory.parse({'state': 'off'}));
    await pending;
    expect(controller.history!.state, LocalRecordsState.off);
    expect(controller.month!.state, LocalRecordsState.off);
    expect(controller.month!.data, isNull);
  });
}

final class _Port implements JournalPort {
  final changes = StreamController<void>.broadcast(sync: true);
  final months = <String>[];
  final reads = <JournalRead>[];
  int histories = 0;
  Completer<JournalResult<JournalMonth>>? nextMonth;
  Completer<JournalResult<JournalHistory>>? nextHistory;

  @override
  int generation = 1;

  @override
  Stream<void> get ownerChanges => changes.stream;

  @override
  bool get supported => true;

  @override
  Future<JournalResult<JournalMonth>> month({
    DateTime? month,
    JournalRead? read,
  }) {
    reads.add(read!);
    final key = journalMonthKey(month!);
    months.add(key);
    final pending = nextMonth;
    nextMonth = null;
    return pending?.future ??
        Future.value(JournalMonth.parse(monthWire(month: key)));
  }

  @override
  Future<JournalResult<JournalHistory>> history({JournalRead? read}) {
    reads.add(read!);
    histories++;
    final pending = nextHistory;
    nextHistory = null;
    return pending?.future ?? Future.value(JournalHistory.parse(historyWire()));
  }
}

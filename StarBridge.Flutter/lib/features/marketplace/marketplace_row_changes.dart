import 'dart:async';

import 'marketplace_port.dart';

/// Merge by the identity of the SCM entity, preserving the loaded order.
List<MarketRow> marketMergeRow(
  List<MarketRow> rows, String key, Object id, MarketRow? patch, {
  bool insert = false,
}) {
  final found = rows.any((row) => row[key]?.toString() == id.toString());
  if (!found && (!insert || patch == null)) return rows;
  return [
    if (!found && patch != null) patch,
    for (final row in rows)
      if (row[key]?.toString() != id.toString()) row
      else if (patch != null) {...row, ...patch},
  ];
}

enum MarketWriteCheck { confirmed, rejected, unknown }

/// Compare only when the read supplies every field needed to establish the result.
MarketWriteCheck marketCheckFields(MarketRow read, MarketRow expected, MarketRow? before) {
  if (expected.isEmpty || expected.keys.any((key) => read[key] == null)) {
    return MarketWriteCheck.unknown;
  }
  bool equal(Object? a, Object? b) => a == b ||
      marketNumber(a) != null && marketNumber(a) == marketNumber(b);
  if (expected.entries.every((field) => equal(read[field.key], field.value))) {
    return MarketWriteCheck.confirmed;
  }
  if (before != null && expected.keys.every((key) =>
      before[key] != null && equal(read[key], before[key]))) {
    return MarketWriteCheck.rejected;
  }
  return MarketWriteCheck.unknown;
}

MarketRow marketListingEditFields(String operation, MarketRow input) => {
  if (operation == 'visibility' || operation == 'update') 'visible': ?input['visible'],
  if (operation == 'update') ...{'price': ?input['price'], 'quantity': ?input['quantity']},
};

MarketWriteCheck marketCheckListingWrite(
    String operation, MarketRow input, MarketRow? before, MarketRow? read,
    {required bool absent}) {
  if (absent) {
    return operation == 'delete' ? MarketWriteCheck.confirmed : MarketWriteCheck.rejected;
  }
  if (read == null) return MarketWriteCheck.unknown;
  if (operation == 'delete') return MarketWriteCheck.rejected;
  if (operation == 'quantityAdd') {
    final current = marketNumber(read['quantity']);
    final previous = marketNumber(before?['quantity']);
    if (current == null || previous == null || current < previous) return MarketWriteCheck.unknown;
    return current > previous ? MarketWriteCheck.confirmed : MarketWriteCheck.rejected;
  }
  final expected = marketListingEditFields(operation, input);
  // An expiry- or quality-only edit has no observable delta in these fields.
  if (operation == 'update' &&
      marketCheckFields(before ?? const {}, expected, null) == MarketWriteCheck.confirmed) {
    return MarketWriteCheck.unknown;
  }
  return marketCheckFields(read, expected, before);
}

MarketRow marketPresentFields(MarketRow row) => {
  for (final field in row.entries)
    if (field.value != null) field.key: field.value,
};

/// Only fields whose change follows from the confirmed operation.
MarketRow marketConfirmedTrade(String operation, MarketRow before, MarketRow input) {
  return {
    if (operation == 'create') ...before,
    if (operation == 'create') ...{
      'orderNumber': input['orderNumber'],
      'number': input['number'],
      'transactionStatus': 1,
      'deliveryStatus': before['creatorType'] == 0 ? 0 : 1,
    },
    if (operation == 'approve') 'deliveryStatus': 1,
    if (operation == 'ship') 'deliveryStatus': 2,
    if (operation == 'receive') ...{'deliveryStatus': 3, 'transactionStatus': 2},
    if (operation == 'cancel') ...{'deliveryStatus': 4, 'transactionStatus': 3},
    if (operation == 'review') 'reviewedLocally': true,
    if (operation == 'report') ...{'hasReported': true, 'reportHandleStatus': 0},
    if (operation == 'block') 'blockedByMe': true,
  };
}

/// Replace first-page membership while keeping the rows loaded from later pages.
List<MarketRow> marketReplaceFirstPage(
    List<MarketRow> previous, List<MarketRow> first, Set<Object?> previousFirstIds, int? total, int firstCount) {
  final seen = <Object?>{};
  return [
    for (final row in first)
      if (seen.add(row['id'])) row,
    if (total == null || firstCount < total)
      for (final row in previous)
        if ((!previousFirstIds.contains(row['id']) || row['pending'] == true) &&
            seen.add(row['id'])) row,
  ];
}

List<MarketRow> marketUniqueRows(Iterable<MarketRow> rows, String key) => {
  for (final row in rows) row[key] ?? Object(): row,
}.values.toList();

// Refresh the pages already loaded, stopping if the server has fewer pages now.
Future<MarketRead> marketReadLoadedPages(
    int count, String key, Future<MarketRead> Function(int) read) async {
  final first = await read(1);
  final rows = [...first.rows];
  var end = first.rows.isEmpty;
  var lastPage = 1;
  for (var page = 2; page <= count && !end; page++) {
    if (first.total case final total? when rows.length >= total) break;
    final next = await read(page);
    end = next.rows.isEmpty;
    if (!end) lastPage = page;
    rows.addAll(next.rows);
  }
  return MarketRead({
    ...first.data,
    'loadedPage': lastPage,
    if (end) 'pageEnd': true,
    'rows': marketUniqueRows(rows, key),
  }, first.readAt);
}

/// One follow-up signal can wait for an in-flight read of the same area.
class MarketAreaReads {
  final _active = <String, Completer<void>>{};
  final _waiting = <String, Object>{};

  bool busy(String key) => _active.containsKey(key);

  Completer<void> begin(String key) => _active[key] = Completer<void>();

  void end(String key, Completer<void> read) {
    if (identical(_active[key], read)) _active.remove(key);
    read.complete();
  }

  Future<bool> wait(String key, bool Function() current) async {
    if (_waiting.containsKey(key)) return false;
    final ticket = _waiting[key] = Object();
    try {
      await _active[key]?.future;
      return current();
    } finally {
      if (identical(_waiting[key], ticket)) _waiting.remove(key);
    }
  }

  void clear() {
    _active.clear();
    _waiting.clear();
  }
}

class MarketReadRetired implements Exception {
  const MarketReadRetired();
}

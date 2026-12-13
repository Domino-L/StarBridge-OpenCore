import 'package:flutter/foundation.dart';

import 'marketplace_port.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_time.dart';

const marketPreviousWritePending = '上一次的结果还在确认中';
const marketAbandonedWriteWarning = '可能已经提交，请先到列表核对';

bool _sameInput(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _sameInput(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        Iterable<int>.generate(a.length).every((i) => _sameInput(a[i], b[i]));
  }
  return a == b ||
      (a is num || b is num) &&
          marketNumber(a) != null &&
          marketNumber(a) == marketNumber(b);
}

class MarketPendingWrite {
  MarketPendingWrite(
    this.operation,
    MarketRow input,
    this.before, {
    this.target,
    Set<String> knownIds = const {},
    this.completeBaseline = false,
    this.quotePrice,
    this.expectedCreate = const {},
  }) : input = Map.of(input),
       knownIds = Set.of(knownIds),
       started = DateTime.now();

  final String operation;
  final MarketRow input;
  final MarketRow? before;
  final String? target;
  final Set<String> knownIds;
  final bool completeBaseline;
  final Object? quotePrice;
  final MarketRow expectedCreate;
  final DateTime started;

  bool matches(String op, MarketRow args, {Object? price}) =>
      operation == op &&
      _sameInput(input, args) &&
      _sameInput(quotePrice, price);

  bool matchesCreatedContract(MarketRow row) =>
      marketMatchesRead(row, {...expectedCreate}..remove('expireTime')) &&
      (expectedCreate['expireTime'] == null ||
          scmInstant(row['expireTime']) ==
              scmInstant(expectedCreate['expireTime']));

  MarketRow? uniqueCreated(
    Iterable<MarketRow> rows,
    String key,
    bool Function(MarketRow) matches,
  ) {
    final candidates = <String, MarketRow>{};
    for (final row in rows) {
      final id = marketEntityId(row[key]);
      if (id == null || knownIds.contains(id) || !matches(row)) continue;
      // Only a creation time after this submit proves the row is ours (R3).
      final created = scmInstant(row['createTime']);
      if (created == null || !created.isAfter(started)) continue;
      candidates[id] = row;
    }
    return candidates.length == 1 ? candidates.values.single : null;
  }
}

// Old projections may omit updateTime. In that case keep an unchanged read pending.
MarketWriteCheck marketRequireFreshRejection(
  MarketWriteCheck result,
  MarketRow read,
  MarketPendingWrite write,
) {
  if (result != MarketWriteCheck.rejected) return result;
  final observed = scmInstant(read['updateTime']);
  final previous = scmInstant(write.before?['updateTime']);
  return observed != null &&
          observed.isAfter(write.started) &&
          (previous == null || observed.isAfter(previous))
      ? result
      : MarketWriteCheck.unknown;
}

String? marketEntityId(Object? value) {
  final id = value?.toString();
  return id == null || id.isEmpty || id.startsWith('pending-') ? null : id;
}

bool marketMatchesRead(MarketRow row, MarketRow expected) =>
    marketCheckFields(row, expected, null) == MarketWriteCheck.confirmed;

bool marketMatchesPublishedListing(MarketRow row, MarketRow input) {
  final expected = {
    'side': input['side'],
    'quantity': input['quantity'],
    'visible': ?input['visible'],
    'location': ?input['location'],
    'qualityData': ?input['quality'],
    if (input['manifestId'] != null)
      'manifestId': input['manifestId']
    else
      'itemId': input['itemId'],
    'price': ?input['price'],
    'offeredQuantity': ?input['offeredQuantity'],
  };
  // A sparse projection cannot distinguish otherwise identical barter requests.
  return marketMatchesRead(row, expected) &&
      (input['wanted'] == null || _sameInput(row['wanted'], input['wanted']));
}

bool marketMatchesCreatedTrade(MarketRow row, MarketPendingWrite write) {
  final input = write.input;
  if (input['orderNumber'] == null || row['orderNumber'] != input['orderNumber']) return false;
  final locationId = input['locationId'];
  final expected = {
    'number': input['number'],
    'amount': ?write.quotePrice,
    'actorRole': ?write.before?['actorRole'],
    'deliveryMethod': ?input['deliveryMethod'],
    'shippingFee': ?input['shippingFee'],
    if (locationId != null)
      if (row['locationId'] != null)
        'locationId': locationId
      else
        'transactionLocationName': write.before?['requestedLocationName'],
  };
  // Location is required when the write supplied it. SCM can project it by name.
  return marketMatchesRead(row, expected);
}

class MarketContractPendingWrites extends ChangeNotifier {
  bool active = true;
  final writes = <MarketPendingWrite>[];
  final inFlight = <MarketPendingWrite>[];

  void record(MarketPendingWrite write) {
    writes.add(write);
    notifyListeners();
  }

  bool forget(MarketPendingWrite write) {
    if (!writes.remove(write)) return false;
    notifyListeners();
    return true;
  }

  void detach() {
    active = false;
    clear(notify: false);
  }

  void clear({bool notify = true}) {
    writes.clear();
    inFlight.clear();
    if (notify) notifyListeners();
  }
}

MarketPendingWrite marketStartTradeWrite(String op, MarketRow input, MarketRow before,
    String? target, Object? price, Iterable<MarketRow> known, {required bool complete}) =>
    MarketPendingWrite(op, input, before, target: target, quotePrice: price,
        knownIds: known.map((row) => marketEntityId(row['transactionNumber'])).nonNulls.toSet(),
        completeBaseline: complete);

/// Only rows received in the current REST read can corroborate the submit.
MarketRow? marketFindCreatedTrade(List<MarketRow> read, MarketPendingWrite write,
    Iterable<MarketPendingWrite> pending) =>
    write.uniqueCreated(read, 'transactionNumber',
        (row) => row['transactionNumber'] is String && marketMatchesCreatedTrade(row, write) &&
            !pending.any((other) => other != write && marketMatchesCreatedTrade(row, other)));

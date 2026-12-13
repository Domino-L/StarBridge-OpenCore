import 'package:flutter/widgets.dart';

import 'marketplace_port.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_trade_write_policy.dart';

mixin MarketplaceTradeSnapshots {
  bool listFailed = false, listLoaded = false, ended = false;
  int? total;
  List<MarketRow> rows = [];
  Set<Object?>? verifiedTradeNumbers;
  List<MarketRow> get currentRows => verifiedTradeNumbers == null ? rows :
      rows.where((row) => verifiedTradeNumbers!.contains(row['transactionNumber'])).toList();
  MarketRow? detail;
  List<MarketRow> ongoing = [];
  int? ongoingTotal;
  bool ongoingComplete = false, ongoingLoaded = false, ongoingFailed = false;
  int get activeCount => ongoingTotal ??
      (ongoingLoaded ? ongoing.length : currentRows.where((r) => r['transactionStatus'] == 1).length);
  // Nothing read yet (or the list read failed): '—', never "0+" (B1 review P2).
  bool get _listUnknown => !listLoaded || listFailed;
  String get activeCountLabel => !ongoingLoaded && _listUnknown
      ? '—' : '$activeCount${ongoingComplete ? '' : '+'}';
  List<MarketRow> get reviewsTodo =>
      currentRows.where((r) => tradeAction(r) == 'review').toList();
  String get reviewCountLabel => _listUnknown ? '—' : '${reviewsTodo.length}+';
  String get todoCountLabel => _listUnknown
      ? '—'
      : '${todo.length}${ongoingComplete && ended && reviewsTodo.isEmpty ? '' : '+'}';
  List<MarketRow> get todo => [
    ...(ongoingLoaded ? ongoing : currentRows.where((r) => r['transactionStatus'] == 1))
        .where((r) => ['approve', 'ship', 'receive'].contains(tradeAction(r))),
    ...reviewsTodo,
  ];
  void applyTradeSnapshot(String number, MarketRow patch, {bool insert = false}) {
    const field = 'transactionNumber';
    final wasActive = ongoing.any((row) => row[field] == number) ||
        rows.any((row) => row[field] == number && row['transactionStatus'] == 1);
    rows = marketMergeRow(rows, field, number, patch, insert: insert);
    final isActive = patch['transactionStatus'] == 1;
    if (patch['transactionStatus'] != null) {
      ongoing = marketMergeRow(ongoing, field, number, isActive ? patch : null,
          insert: isActive && (insert || !wasActive));
      if (ongoingTotal != null && wasActive != isActive) {
        ongoingTotal = (ongoingTotal! + (isActive ? 1 : -1)).clamp(0, 1 << 31);
      }
    } else {
      ongoing = marketMergeRow(ongoing, field, number, patch);
    }
    if (detail?[field] == number) {
      detail = {...detail!, ...patch};
    }
  }
  MarketRow? tradeSnapshot(String number) =>
      (detail?['transactionNumber'] == number ? detail : null) ??
      rows.where((row) => row['transactionNumber'] == number).firstOrNull ??
      ongoing.where((row) => row['transactionNumber'] == number).firstOrNull;

}

/// The running app's binding; null in pure unit tests that never start one.
WidgetsBinding? marketplaceAppBinding() {
  try {
    return WidgetsBinding.instance;
  } on FlutterError {
    return null;
  }
}

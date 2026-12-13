import 'dart:convert';

import 'marketplace_port.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_trade_details.dart';

(String, MarketRow)? marketLiveTradePatch(MarketRow push) {
  final raw = push['row'];
  if (raw is! Map) return null;
  final row = marketPresentFields(raw.cast<String, Object?>());
  final number = row['transactionNumber'];
  return number is String ? (number, row) : null;
}

bool marketTradeWouldRegress(MarketRow row, MarketRow? before) {
  final oldStatus = marketNumber(before?['transactionStatus']);
  final oldDelivery = marketNumber(before?['deliveryStatus']);
  final nextDelivery = marketNumber(row['deliveryStatus']);
  return oldStatus != null && oldStatus != 1 && row['transactionStatus'] == 1 ||
      oldStatus == row['transactionStatus'] &&
          oldDelivery != null && nextDelivery != null && oldDelivery > nextDelivery;
}

bool marketTradePageChanged(
  MarketRow? before,
  MarketRow first,
  Map<String, MarketRow> ownCreates,
) {
  if (before == null) return true;
  final beforeTotal = marketNumber(before['total']);
  final nextTotal = marketNumber(first['total']);
  final old = marketRows(before['rows']);
  final next = <MarketRow>[];
  var seenCreates = 0;
  for (final row in marketRows(first['rows'])) {
    final own = ownCreates[row['transactionNumber']];
    if (own == null) {
      next.add(row);
    } else {
      final expected = {
        for (final key in const [
          'transactionStatus',
          'deliveryStatus',
          'orderNumber',
          'number',
        ])
          if (row[key] != null && own[key] != null) key: own[key],
      };
      if (row['deliveryStatus'] == null ||
          marketCheckFields(row, expected, null) !=
              MarketWriteCheck.confirmed) {
        return true;
      }
      seenCreates++;
    }
  }
  if (beforeTotal != null &&
      nextTotal != null &&
      nextTotal != beforeTotal + ownCreates.length) {
    return true;
  }
  // A confirmed create at the head can shift the tail out of the first page.
  if (next.length > old.length || old.length - next.length > seenCreates) {
    return true;
  }
  return jsonEncode(old.take(next.length).toList()) != jsonEncode(next);
}

MarketRow? marketPatchTradePage(
  MarketRow? first,
  String number,
  MarketRow patch,
) => first == null
    ? null
    : {
        ...first,
        'rows': [
          for (final row in marketRows(first['rows']))
            if (row['transactionNumber'] == number)
              {
                ...row,
                for (final field in patch.entries)
                  if (row.containsKey(field.key) && field.value != null)
                    field.key: field.value,
              }
            else
              row,
        ],
      };

MarketRow marketTradeDetailWithLatestState(MarketRow detail, MarketRow? list) {
  final loaded = marketNumber(list?['deliveryStatus']);
  final received = marketNumber(detail['deliveryStatus']);
  if (loaded == null || received == null || loaded <= received || received >= 3) {
    return detail;
  }
  return {
    ...detail,
    'deliveryStatus': loaded,
    'transactionStatus': ?list?['transactionStatus'],
  };
}

MarketWriteCheck marketCheckTradeWrite(
  String op,
  MarketRow args,
  MarketRow? before,
  MarketRow row,
) {
  final expected = marketConfirmedTrade(op, before ?? const {}, args)
    ..remove('reviewedLocally')
    ..remove('reportHandleStatus');
  final role = before?['actorRole'];
  final reviewed =
      (role == 'buyer' || role == 'seller') && row['${role}CommentId'] != null;
  final advanced =
      (op == 'ship' || op == 'approve') &&
          row['deliveryStatus'] == 3 &&
          row['transactionStatus'] == 2 ||
      op == 'approve' && row['deliveryStatus'] == 2;
  if (advanced || op == 'review' && reviewed) return MarketWriteCheck.confirmed;
  if (marketCheckFields(before ?? const {}, expected, null) == MarketWriteCheck.confirmed) {
    return MarketWriteCheck.unknown;
  }
  return marketCheckFields(row, expected, before);
}

List<MarketRow> marketMergeTradeRead(Map<String, int> edits, Map<String, MarketRow> patches, List<MarketRow> result, int serial, {bool activeOnly = false}) {
  for (final entry in edits.entries) {
    if (entry.value <= serial) continue;
    final patch = patches[entry.key];
    if (patch == null) continue;
    final active = patch['transactionStatus'];
    result = marketMergeRow(result, 'transactionNumber', entry.key,
        activeOnly && active != null && active != 1 ? null : patch,
        insert: patch['orderNumber'] != null && (!activeOnly || active == 1));
  }
  return result;
}

// SCM stores unit price in amount; its web timeline shows amount * number.
// Preserve missing values. Barter has no monetary total.
num? tradeItemsTotal(MarketRow row) {
  if (row['displayType'] == 3 || row['orderType'] == 2) return null;
  final unit = marketNumber(row['amount']),
      quantity = marketNumber(row['number']);
  if (unit == null || quantity == null || quantity <= 0) return null;
  final total = unit * quantity;
  return total.isFinite ? total : null;
}

Future<(List<MarketRow>, int?, bool, bool)?> marketReadOngoing(
  Future<MarketRow> Function(String, MarketRow) request,
  bool Function() current,
  bool Function(Object) authorizationFailure, {
  int pageLimit = 10,
  void Function(Object)? onFailure,
}) async {
  final found = <Object?, MarketRow>{};
  int? count;
  var complete = false, failed = false;
  try {
    for (var page = 1; page <= pageLimit; page++) {
      final data = await request('list', {'page': page, 'status': 1});
      if (!current()) return null;
      count = marketNumber(data['total'])?.toInt();
      final batch = marketRows(data['rows']);
      for (final row in batch) {
        if (row['transactionStatus'] == 1) found[row['transactionNumber']] = row;
      }
      complete = count != null && found.length >= count;
      if (complete || batch.isEmpty) break;
    }
  } on Object catch (e) {
    if (!current()) return null;
    if (authorizationFailure(e)) rethrow;
    // A failed later page keeps an explicitly partial snapshot, never a precise count.
    failed = true;
    onFailure?.call(e);
  }
  return (found.values.toList(), count, complete, failed);
}

Iterable<String> marketActiveTradeIds(Iterable<MarketRow> rows) sync* {
  for (final row in rows) {
    final id = row['transactionNumber'];
    if (row['transactionStatus'] == 1 && id is String) yield id;
  }
}

MarketRow marketCompleteTradeRead(MarketRow next, MarketRow? local) => {
  ...marketPresentFields(mergeTradeDetail(next, local)),
  if (local?['blockedByMe'] == true) 'blockedByMe': true,
  if (local?['reviewedLocally'] == true) 'reviewedLocally': true,
};

MarketRow marketTradeDetailSnapshot(MarketRow next, MarketRow? list, MarketRow? opened, MarketRow? local) => {
  ...mergeTradeDetail(marketTradeDetailWithLatestState(next, list),
      list ?? (opened?['transactionNumber'] == next['transactionNumber']
          ? {'transactionNumber': next['transactionNumber'], 'amount': opened?['amount']} : null)),
  if (local?['blockedByMe'] == true) 'blockedByMe': true,
  if (local?['reviewedLocally'] == true) 'reviewedLocally': true,
};

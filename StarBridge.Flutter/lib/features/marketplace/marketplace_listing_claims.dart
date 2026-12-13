import 'dart:async';

import 'marketplace_port.dart';

String? marketScmListingId(Object? value) {
  final text = switch (value) {
    String text => text,
    int number => number.toString(),
    _ => '',
  };
  if (text.isEmpty || text.codeUnits.any((code) => code < 48 || code > 57)) {
    return null;
  }
  final id = BigInt.parse(text);
  return id > BigInt.zero && id.bitLength <= 63 ? id.toString() : null;
}

/// Acknowledged creates awaiting the exact SCM row and its order number.
class MarketplaceListingClaims {
  final _claims = <String, ({String? temporaryId, List<Timer> timers})>{};

  bool get pending => _claims.isNotEmpty;

  bool add(String id, String? temporaryId, Future<void> Function() reread) {
    if (_claims.containsKey(id)) return false;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    _claims[id] = (
      temporaryId: temporaryId,
      timers: [
        for (final seconds in [10, 20])
          Timer(Duration(seconds: seconds), () {
            if (DateTime.now().isBefore(deadline)) unawaited(reread());
          }),
      ],
    );
    return true;
  }

  Iterable<(String, String?)> takeMatches(
    List<MarketRow> rows,
    bool Function(String orderNumber, String listingId) eligible,
  ) sync* {
    final numbers = <String, Set<Object?>>{};
    final ids = <Object?, Set<String?>>{};
    for (final row in rows) {
      final id = marketScmListingId(row['scmListingId']);
      final number = row['id'];
      ids.putIfAbsent(number, () => {}).add(id);
      if (_claims.containsKey(id)) {
        numbers.putIfAbsent(id!, () => {}).add(number);
      }
    }
    for (final entry in numbers.entries) {
      if (entry.value.length != 1) continue;
      final number = entry.value.single;
      if (number is! String ||
          number.isEmpty ||
          ids[number]!.length != 1 ||
          !eligible(number, entry.key)) {
        continue;
      }
      final claim = _claims.remove(entry.key);
      if (claim == null) continue;
      for (final timer in claim.timers) {
        timer.cancel();
      }
      yield (number, claim.temporaryId);
    }
  }

  void dispose() {
    for (final claim in _claims.values) {
      for (final timer in claim.timers) {
        timer.cancel();
      }
    }
    _claims.clear();
  }
}

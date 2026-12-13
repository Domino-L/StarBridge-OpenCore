/// Calendar dates and model labels from the local Host inventory projection.
typedef LocalHangarUpgrade = ({
  String fromTitle,
  String? fromCn,
  String? fromTw,
  String toTitle,
  String? toCn,
  String? toTw,
  DateTime on,
});
typedef LocalHangarRemoval = ({
  String? reason,
  String source,
  DateTime on,
  String? upgradedTo,
  String? upgradedToCn,
  String? upgradedToTw,
});

class LocalHangarLogFacts {
  const LocalHangarLogFacts({
    this.currentSince,
    this.earliestPurchase,
    this.origin,
    this.upgradeChain = const [],
    this.removal,
  });

  final DateTime? currentSince, earliestPurchase;
  final String? origin;
  final List<LocalHangarUpgrade> upgradeChain;
  final LocalHangarRemoval? removal;

  static LocalHangarLogFacts? parse(Object? value) {
    if (value is! Map) return null;
    final upgrades = <LocalHangarUpgrade>[];
    if (value['upgradeChain'] case final List steps) {
      // Host provides chronological order, including order within one day.
      for (final step in steps) {
        if (step is! Map) continue;
        final from = step['fromTitle'], to = step['toTitle'];
        final on = parseAcquiredOn(step['on']);
        if (from is String && from.isNotEmpty &&
            to is String && to.isNotEmpty && on != null) {
          upgrades.add((
            fromTitle: from,
            fromCn: _text(step['fromCn']),
            fromTw: _text(step['fromTw']),
            toTitle: to,
            toCn: _text(step['toCn']),
            toTw: _text(step['toTw']),
            on: on,
          ));
        }
      }
    }
    return LocalHangarLogFacts(
      currentSince: parseAcquiredOn(value['currentSince']),
      earliestPurchase: parseAcquiredOn(value['earliestPurchase']),
      origin: _text(value['origin']),
      upgradeChain: List.unmodifiable(upgrades),
      removal: _parseRemoval(value['removal']),
    );
  }

  static LocalHangarRemoval? _parseRemoval(Object? value) {
    if (value is! Map) return null;
    final source = value['source'];
    final on = parseAcquiredOn(value['on']);
    if (on == null || (source != 'log' && source != 'estimate')) return null;
    return (
      reason: _text(value['reason']),
      source: source as String,
      on: on,
      upgradedTo: _text(value['upgradedTo']),
      upgradedToCn: _text(value['upgradedToCn']),
      upgradedToTw: _text(value['upgradedToTw']),
    );
  }

  static String? _text(Object? value) => value is String ? value : null;
}

/// Reads the Host's date or timestamp prefix as a local calendar date.
DateTime? parseAcquiredOn(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!), month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  if (year <= 1 || month < 1 || month > 12 || day < 1) return null;
  final date = DateTime(year, month, day);
  return date.month == month && date.day == day ? date : null;
}

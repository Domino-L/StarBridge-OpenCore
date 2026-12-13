import 'marketplace_port.dart';
import 'marketplace_time.dart';

int? marketServerVersion(Object? raw) {
  final numeric = raw is num ? raw : raw is String ? int.tryParse(raw) : null;
  if (numeric != null && numeric.isFinite && numeric > 0) return numeric.toInt();
  return scmInstant(raw)?.millisecondsSinceEpoch;
}

int? marketRowVersion(MarketRow? row) =>
    marketServerVersion(row?['updateTime']) ?? marketServerVersion(row?['timestamp']);

enum MarketPushOrder { apply, ignore, read }

/// Server versions are independent of the local sequence used for concurrent reads.
class MarketServerVersions {
  final _versions = <String, (int?, bool)>{};

  MarketPushOrder classify(String id, int? version, {required bool known}) {
    final last = _versions[id]?.$1;
    if (version != null && last != null && version <= last) {
      return MarketPushOrder.ignore;
    }
    return version == null || (_versions[id]?.$2 != true && (known || _versions.containsKey(id)))
        ? MarketPushOrder.read
        : MarketPushOrder.apply;
  }

  void pushed(String id, int version) => _versions[id] = (version, true);

  bool acceptsRead(String id, MarketRow row) {
    final before = _versions[id]?.$1, next = marketRowVersion(row);
    return next == null || before == null || next >= before;
  }

  bool read(String id, MarketRow row) {
    final before = _versions[id]?.$1;
    final next = marketRowVersion(row);
    if (next != null && before != null && next < before) return false;
    _versions[id] = (next ?? before, next != null);
    return true;
  }

  void clear() => _versions.clear();
}

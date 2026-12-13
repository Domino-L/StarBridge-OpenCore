import 'marketplace_port.dart';

/// A quote's absolute SCM quantity is ordered by request start across surfaces.
class MarketQuoteQuantities {
  final _quotes = <String, (int, num)>{};
  int _sequence = 0;

  int beginRead() => ++_sequence;

  void clear() => _quotes.clear();

  num? quantity(Object? id) => _quotes[id]?.$2;

  MarketRow accept(MarketRow row, int started) {
    final id = row['orderNumber'];
    if (id is! String) return row;
    final available = marketNumber(row['availableQuantity']);
    if (available != null &&
        available.isFinite &&
        started > (_quotes[id]?.$1 ?? 0)) {
      final quantity = available.clamp(0, double.infinity);
      _quotes[id] = (started, quantity);
    }
    return available == null ? row : _current(row);
  }

  MarketRow _current(MarketRow row) {
    final available = quantity(row['orderNumber']);
    return available == null || row['availableQuantity'] == available
        ? row
        : {...row, 'availableQuantity': available};
  }

  MarketRead acceptPage(MarketRead read, int started) => MarketRead({
    ...read.data,
    'rows': [for (final row in read.rows) accept(row, started)],
  }, read.readAt);
}

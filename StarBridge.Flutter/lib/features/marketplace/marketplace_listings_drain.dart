import 'marketplace_port.dart';
import 'marketplace_numbers.dart';

/// Stop when a page fails to advance. The caller supplies the same deadline
/// used for the first page and support sections.
Future<void> marketDrainListingPages(
  bool Function() canRead,
  int Function() page,
  Future<void> Function() read,
) async {
  while (canRead()) {
    final before = page();
    await read();
    if (page() == before) break;
  }
}
Future<void> marketReadListingPrices(List<MarketRow> listings,
    Future<void> Function(Iterable<(int, int)>) read, bool Function() disposed) async {
  final wanted = [for (final row in listings)
    if (marketSingleListing(row) && marketNumber(row['itemId']) != null)
      (marketNumber(row['itemId'])!.toInt(), row['side'] == 'buy' ? 0 : 1)];
  for (var i = 0; i < wanted.length; i += 10) {
    await read(wanted.skip(i).take(10));
    if (disposed()) return;
  }
}


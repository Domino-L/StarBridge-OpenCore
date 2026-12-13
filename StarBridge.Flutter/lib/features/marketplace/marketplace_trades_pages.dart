import 'marketplace_port.dart';

List<MarketRow> marketTradePageRows(List<MarketRow> cached,
    List<MarketRow> next, bool more, bool complete) => {for (final row in [
  if (more) ...cached,
  ...next,
  if (!more && !complete)
    ...cached.where((r) => !next.any((n) => n['transactionNumber'] == r['transactionNumber'])),
]) row['transactionNumber']: row}.values.toList();

/// Publish completed pages before starting the next read. Partial rounds retain
/// cached rows; only a successful requested range replaces that cache.
Future<void> marketReadTradePages(
  Future<MarketRow> Function(int) read,
  bool Function() current,
  void Function(List<MarketRow>, int?, int, bool, bool) apply, {
  required int first,
  required int last,
  required int retained,
}) async {
  final rows = <MarketRow>[];
  for (var page = first; page <= last; page++) {
    if (!current()) return;
    final data = await read(page);
    if (!current()) return;
    final batch = marketRows(data['rows']);
    rows.addAll(batch);
    final total = data['total'] as int?;
    final ended = batch.isEmpty || total != null && retained + rows.length >= total;
    apply(rows, total, page, ended, ended || page == last);
    if (ended) break;
  }
}

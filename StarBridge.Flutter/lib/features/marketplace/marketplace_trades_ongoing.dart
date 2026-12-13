import 'marketplace_port.dart';
import 'marketplace_trade_reconciliation.dart';
import 'marketplace_trade_snapshots.dart';

bool marketTradeAuthorizationFailure(Object error) =>
    error is MarketplaceTradeError &&
    const {
      'marketplace.forbidden',
      'marketplace.sign_in_required',
    }.contains(error.code);

extension MarketplaceOngoingTradeReads on MarketplaceTradeSnapshots {
  Future<void> readOngoingTradeSnapshot(
    Future<MarketRow> Function(String, MarketRow) request,
    bool Function() current,
    MarketRow Function(MarketRow) versionedRead, {
    required bool probe,
    void Function(Object)? onFailure,
  }) async {
    final snapshot = await marketReadOngoing(request, current,
        marketTradeAuthorizationFailure, pageLimit: probe ? 1 : 10, onFailure: onFailure);
    if (snapshot == null || !current()) return;
    final (rows, total, complete, failed) = snapshot;
    // A round that read nothing keeps the cache; a partial one stays partial.
    ongoing = (failed && rows.isEmpty ? ongoing : rows.map(versionedRead))
        .where((row) => row['transactionStatus'] == 1).toList();
    ongoingTotal = total ?? ongoingTotal;
    ongoingComplete = complete;
    ongoingFailed = failed;
    ongoingLoaded = ongoingTotal != null;
  }
}

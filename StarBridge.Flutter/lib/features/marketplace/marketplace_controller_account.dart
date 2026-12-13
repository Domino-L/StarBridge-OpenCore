import 'package:flutter/foundation.dart';

import 'marketplace_details.dart' show marketMyOrders;
import 'marketplace_port.dart';
import 'marketplace_numbers.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_refresh.dart' show MarketRefreshTarget;
import 'marketplace_trades_controller.dart';

/// The signed-in trader's own side of the hall: 我的挂单 and the SCM profile.
mixin MarketplaceAccount on ChangeNotifier {
  MarketplacePort get port;
  MarketplaceTradesController get trades;
  int get contextRevision;
  @protected
  bool get isDisposed;
  void tab(int value);
  void claimOwnListings(List<MarketRow> read, List<MarketRow> merged);
  final _ownListingChanges = <String, (int, MarketRow?)>{};
  int _ownListingRevision = 0, _ownListingRequest = 0;
  Set<Object?> _firstListingIds = {};
  final _ownListingReads = MarketAreaReads();

  void rememberOwnListing(String id, MarketRow? row) {
    _ownListingChanges[id] = (++_ownListingRevision, row);
  }

  void clearOwnListingChanges() {
    _ownListingChanges.clear();
    _firstListingIds.clear();
    _ownListingReads.clear();
    _ownListingRequest++;
  }

  /// Reads every page of 我的挂单 so own listings are marked everywhere and
  /// cannot be traded with. Push refreshes only page one. Failures keep the
  /// last known set (SCM still rejects a self-trade with a clear message).
  Future<void> refreshMyOrders({bool firstPageOnly = false, void Function(MarketRow)? onFirstPage}) async {
    const area = 'own listings';
    final context = contextRevision, generation = port.generation;
    if (firstPageOnly && _ownListingReads.busy(area) && !await _ownListingReads.wait(area, () =>
        !isDisposed && context == contextRevision && generation == port.generation &&
        !_ownListingReads.busy(area))) {
      return;
    }
    final done = _ownListingReads.begin(area);
    try {
      await _readMyOrders(firstPageOnly, onFirstPage);
    } finally {
      _ownListingReads.end(area, done);
    }
  }

  Future<void> _readMyOrders(bool firstPageOnly, void Function(MarketRow)? onFirstPage) async {
    final source = port;
    if (source is! BridgeMarketplacePort ||
        !source.session.hostCapabilities.contains('marketplace.listings')) {
      return;
    }
    final context = contextRevision, revision = _ownListingRevision, request = ++_ownListingRequest;
    final generation = port.generation;
    bool current() => !isDisposed && context == contextRevision &&
        request == _ownListingRequest && generation == port.generation;
    final found = <String>{};
    var listings = <MarketRow>[];
    int? listingTotal;
    MarketRow firstPage = const {};
    try {
      for (var page = 1; page <= (firstPageOnly ? 1 : 10); page++) {
        final data = await source.listings('read', {'page': page});
        if (!current()) return;
        if (page == 1) firstPage = data;
        final rows = marketRows(data['rows']);
        // Pages can shift while read; an order seen twice counts once.
        listings.addAll(rows.where((r) => found.add('${r['id']}')));
        final total = marketNumber(data['total']);
        listingTotal = total?.toInt();
        if (rows.isEmpty || total == null || found.length >= total) break;
      }
    } on Object catch (e) {
      if (!current()) return;
      if (firstPageOnly) return;
      myListingsError = e is MarketplaceTradeError ? e.code : 'marketplace.read_failed';
      notifyListeners();
      return;
    }
    final read = listings;
    final firstIds = marketRows(firstPage['rows']).map((row) => row['id']).toSet();
    if (firstPageOnly) {
      listings = marketReplaceFirstPage(myListings, listings, _firstListingIds, listingTotal, firstIds.length);
    }
    _firstListingIds = firstIds;
    for (final entry in _ownListingChanges.entries) {
      final (change, row) = entry.value;
      if (change > revision || row?['pending'] == true) {
        final old = listings.length;
        listings = marketMergeRow(listings, 'id', entry.key, row, insert: true);
        if (listingTotal != null && row?['pending'] != true) {
          listingTotal = (listingTotal + listings.length - old).clamp(0, 1 << 31);
        }
      }
    }
    // A partial reread cannot tell whether an absent order moved to a later page.
    if (!firstPageOnly || listingTotal != null && firstIds.length >= listingTotal) {
      marketMyOrders.clear();
    }
    marketMyOrders.addAll(listings.where((row) => row['pending'] != true).map((row) => '${row['id']}'));
    myListings = listings;
    myListingsTotal = listingTotal;
    myListingsError = null;
    myListingsLoaded = true;
    if (!firstPageOnly) claimOwnListings(read, listings);
    onFirstPage?.call(firstPage);
    notifyListeners();
  }

  /// Own listings as last read from 我的挂单 (every page).
  List<MarketRow> myListings = const [];
  int? myListingsTotal;
  int? get activeSingleListingCount => !myListingsLoaded || myListingsError != null
      ? null : marketListingCount(myListings, myListingsTotal);

  /// The signed-in trader's SCM profile (reputation, completed deals, trade
  /// window, listing limit) for the hall banner. Null when unavailable.
  MarketRow? tradeProfile;
  Future<void> loadTradeProfile() async {
    final source = port;
    if (source is! MarketplaceTradeProfilePort ||
        source is BridgeMarketplacePort &&
            !source.session.hostCapabilities.contains('tradeProfile.read')) {
      return;
    }
    final context = contextRevision;
    try {
      final profile = await (source as MarketplaceTradeProfilePort)
          .tradeProfile();
      if (isDisposed || context != contextRevision) return;
      tradeProfile = profile;
      notifyListeners();
    } on Object {
      // The banner shows its neutral state; trading itself is unaffected.
    }
  }

  /// Trades still in progress (same rule as 我的交易「进行中」).
  int get activeTradeCount => trades.activeCount;

  /// Whether this client can read 我的挂单 (Host advertises listings).
  bool get myListingsSupported {
    final source = port;
    return source is BridgeMarketplacePort &&
        source.session.hostCapabilities.contains('marketplace.listings');
  }

  /// True once 我的挂单 has been read at least once for this account.
  bool myListingsLoaded = false;
  String? myListingsError;

  final pageRefresh = MarketRefreshTarget();

  /// Explicit navigation requests also reach an already mounted activity page.
  int activityTab = 0;
  int activityRequest = 0;
  void openMyTrades() {
    activityTab = 0;
    activityRequest++;
    tab(3);
  }

  void applyTradeProfile(MarketRow profile) {
    if (isDisposed) return;
    tradeProfile = profile;
    notifyListeners();
  }
  void openMyListings() {
    activityTab = 1;
    activityRequest++;
    tab(3);
  }
}

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'bridge_marketplace_listings_port.dart';
import 'marketplace_browser.dart';
import 'marketplace_category_roots.dart';
import 'marketplace_widgets.dart' show marketItemId;
import 'marketplace_controller_account.dart';
import 'marketplace_controller_offers.dart';
import 'marketplace_details.dart';
import 'marketplace_display_rules.dart' show marketReadFilters;
import 'marketplace_hall_fallback.dart';
import 'marketplace_listings_controller.dart';
import 'marketplace_order_full.dart';
import 'marketplace_port.dart';
import 'marketplace_quality.dart';
import 'marketplace_quote_quantities.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_realtime_batch.dart';

/// Applies confirmed hall mutations to the snapshots the user already has open.
mixin MarketplaceLocalWrites on ChangeNotifier, MarketplaceAccount, MarketplaceOffers {
  MarketplaceBrowser get browser;
  MarketOrderFull get fullOrders;
  MarketQuoteQuantities get quoteQuantities;
  MarketQualityTiersStore get qualityTiers;
  Future<void> Function(BuildContext)? get login;
  num? bestPrice(int id, int side);
  Future<void> ensureBestPrices(Iterable<(int, int)> wanted);
  int get side;
  String get locale;
  Set<String> get loading;

  int get mainTab;
  int get itemTab;
  String get itemTabKey;
  bool get hasCatalog;

  /// The hall page is on screen in this window (set by the page).
  bool get hallVisible => _hallVisible;
  set hallVisible(bool value) {
    _hallVisible = value;
    _hallFallback.setVisible(value);
  }
  bool _hallVisible = false;

  late final _listingPushes = MarketplaceRealtimeBatch(
    port,
    _refreshListingAreas,
    window: const Duration(seconds: 1),
    prepare: (row) => switch (row['kind']) {
      'market' => const {'kind': 'market'},
      'self' => const {'kind': 'self'},
      _ => null,
    },
  );
  // Without a confirmed market subscription the open area is reread on a slow
  // pace instead (user feedback 11-23: new listings needed a manual refresh).
  late final _hallFallback = MarketHallFallback(
    refresh: () => _refreshListingAreas(const [{'kind': 'market'}]),
    probe: () async => marketNumber((await trades.request('revision'))['marketConnection'])?.toInt(),
  );
  late final _healthPushes = MarketplaceRealtimeBatch(port,
      (rows) => _hallFallback.connection(marketNumber(rows.last['marketConnection'])?.toInt() ?? 0),
      prepare: (row) => row['kind'] == 'orderHealth' ? row : null);
  late final _profilePushes = MarketplaceRealtimeBatch(port, (_) {
    if (tradeProfile != null) unawaited(loadTradeProfile());
  }, prepare: (row) => row['kind'] == 'trade' &&
      (row['change'] == 'received' || row['change'] == 'commented') ? row : null);

  void startListingPushes() {
    _listingPushes.start();
    _profilePushes.start();
    _healthPushes.start();
  }

  void _refreshListingAreas(List<MarketRow> signals) {
    if (isDisposed) return;
    if (signals.any((row) => row['kind'] == 'self')) {
      unawaited(refreshMyOrders(firstPageOnly: true, onFirstPage: _listings?.listingSignalReceiver()));
    }
    if (!hallVisible || !signals.any((row) => row['kind'] == 'market')) return;
    final item = itemId;
    if (item != null) {
      if (itemTab < 2 && (blocks.containsKey(itemTabKey) || loading.contains(itemTabKey))) {
        final buy = itemTab == 1;
        unawaited(load(itemTabKey, 'offers', id: item, side: buy ? 0 : 1,
            options: marketReadFilters(offerFilters, buy: buy), quiet: true));
      }
    } else if (mainTab == 1 && browser.kind == 'orders') {
      unawaited(browser.reload(quiet: true,
          visible: () => hallVisible && mainTab == 1 && itemId == null));
    } else if (mainTab == 0 && !hasCatalog) {
      if (blocks.containsKey('latest') || loading.contains('latest')) {
        unawaited(load('latest', 'latest', side: side, quiet: true));
      }
      if (blocks.containsKey('trending') || loading.contains('trending')) {
        unawaited(load('trending', 'trending', quiet: true));
      }
    }
  }

  MarketplaceListingsController? _listings;
  @override
  void claimOwnListings(List<MarketRow> read, List<MarketRow> merged) =>
      _listings?.claimOwnListingRead(read, merged);

  bool get listingBatchQuiet => _listings?.quietBatch == true;
  MarketplaceListingsController? get listings {
    final source = port;
    if (source is! BridgeMarketplacePort || !myListingsSupported) return null;
    final controller = _listings ??= MarketplaceListingsController(BridgeMarketplaceListingsPort(source))
      ..fullOrders = fullOrders
      ..bestPrice = bestPrice
      ..ensureBestPrices = ensureBestPrices
      ..qualityTiers = qualityTiers
      ..onReceipt = trades.acknowledgeWrite
      ..findRow = ((id) => myListings.where((row) => row['id'] == id).firstOrNull)
      ..onRow = _listingChanged
      ..onListingsRead = _mergeOwnListingPage;
    return controller..login = login;
  }

  void resetLocalWrites() {
    _listingPushes.stop();
    _profilePushes.stop();
    _healthPushes.stop();
    if (isDisposed) {
      _hallFallback.dispose();
    } else {
      _hallFallback.reset();
      startListingPushes();
    }
    _listings?.dispose();
    _listings = null;
    _quoteEdits.clear();
    _reservedByItem.clear();
    _settledVisibility.clear();
    _blockEdits.clear();
    clearOwnListingChanges();
  }

  void _mergeOwnListingPage(List<MarketRow> page, int? total) {
    for (final row in page.reversed) {
      if (row['id'] case final String id) {
        myListings = marketMergeRow(myListings, 'id', id, marketPresentFields(row), insert: true);
      }
    }
    myListingsLoaded = true;
    myListingsTotal = total;
    if (!isDisposed) notifyListeners();
  }

  void _listingChanged(String id, MarketRow? row,
      {required bool add, required bool settled, required MarketRow changes}) {
    final before = myListings.where((r) => r['id'] == id).firstOrNull;
    rememberOwnListing(id, row);
    if (row?['pending'] == true && before != null) {
      _settledVisibility.putIfAbsent(id, () => before['visible'] == true);
    } else if (!settled && row?['pending'] != true) {
      _settledVisibility.remove(id);
    }
    if (before != null || add || settled) {
      myListings = marketMergeRow(myListings, 'id', id, row, insert: row != null);
    }
    if (settled || row?['syncing'] == true) {
      myListingsLoaded = true;
      if (myListingsTotal != null && (before == null) != (row == null)) {
        myListingsTotal = (myListingsTotal! + (row == null ? -1 : 1)).clamp(0, 1 << 31);
      }
    }
    if (settled) {
      final listing = row ?? before;
      final listingSide = listing?['side'] == 'buy' ? 0 : listing?['side'] == 'barter' ? 2 : 1;
      final item = marketNumber(listing?['itemId'])?.toInt();
      final wasVisible = _settledVisibility.remove(id) ??
          (before?['visible'] == true && before?['syncing'] != true);
      final remove = row == null || changes['visible'] == false;
      final nowVisible = !remove && (changes['visible'] == true || add && row['visible'] == true);
      if ((remove || nowVisible) && wasVisible != nowVisible && (before != null || add)) {
        final delta = nowVisible ? 1 : -1;
        _adjustCategoryCount(listing?['categoryId'], delta);
        browser.adjustOrderCount(listingSide, delta);
      }
      final insert = nowVisible && (add || before != null && !wasVisible);
      final MarketRow? card;
      if (remove) {
        card = null;
      } else if (insert) {
        card = marketOwnListingCard(row);
      } else {
        card = marketOwnListingCard({'id': id, ...changes})..remove('seller');
        // An own-listing preview contains only the first item.
        card.remove('items');
      }
      _patchQuotes(id, card, insertMarket: insert, addTo: (key) => insert && (
        key == 'latest' && (side == 3 || listingSide == side) ||
        item != null && itemId == item && offerFilters.isEmpty && listingSide != 2 &&
            key == '${listingSide == 0 ? 'buy' : 'sell'}${row['checklist'] == true ? '-checklist' : ''}' ||
        item != null && row['checklist'] != true && listingSide != 2 &&
            key == (listingSide == 0 ? 'watch-buy:$item' : 'watch-price:$item')
      ));
    }
    if (!isDisposed) notifyListeners();
  }

  final _quoteEdits = <String, int>{};
  final _reservedByItem = <int, Map<String, num>>{};
  final _blockEdits = <String, Map<String, (int, MarketRow?, bool, bool)>>{};
  int marketWriteRevision = 0;
  final _settledVisibility = <String, bool>{};

  Map<String, num> reservedListings(int? item) => _reservedByItem[item] ?? const {};

  Map<String, (DateTime, num)> quoteReservationSnapshot(MarketRow order) {
    final id = order['orderNumber'];
    final snapshots = <String, (DateTime, num)>{};
    for (final entry in blocks.entries) {
      final available = _quoteAvailable(entry.value, id);
      if (available != null) snapshots[entry.key] = (entry.value.readAt, available);
    }
    final market = browser.result;
    final available = _quoteAvailable(market, id);
    if (browser.kind == 'orders' && market != null && available != null) {
      snapshots['marketOrders'] = (market.readAt, available);
    }
    return snapshots;
  }

  num? _quoteAvailable(MarketRead? read, Object? id) {
    final row = read?.rows.where((row) => row['orderNumber'] == id).firstOrNull;
    return marketNumber(row?['availableQuantity']);
  }

  void tradeReserved(MarketRow order, int quantity,
      {required Map<String, (DateTime, num)> snapshots}) {
    final id = order['orderNumber'];
    if (id is! String || quantity <= 0 || isDisposed) return;
    final item = marketItemId(order);
    final revision = ++marketWriteRevision;
    num? latest;
    for (final entry in blocks.entries.toList()) {
      final available = _quoteAvailable(entry.value, id);
      final before = snapshots[entry.key];
      if (available == null) continue;
      latest ??= available;
      if (before == null || before != (entry.value.readAt, available)) continue;
      final reduced = (available - quantity).clamp(0, double.infinity);
      final patch = <String, Object?>{'availableQuantity': reduced};
      _blockEdits.putIfAbsent(entry.key, () => {})[id] = (revision, patch, false, true);
      blocks[entry.key] = _mergeQuote(entry.key, entry.value, id, patch, false);
      latest = reduced;
    }
    final market = browser.result;
    final available = _quoteAvailable(market, id);
    if (browser.kind == 'orders' && market != null && available != null) {
      latest ??= available;
      if (snapshots['marketOrders'] == (market.readAt, available)) {
        latest = (available - quantity).clamp(0, double.infinity);
        browser.patchOrder(id, {'availableQuantity': latest}, preferReadQuantity: true);
      }
    }
    // The confirmation drawer can be opened without any list snapshot.
    latest ??= marketNumber(order['availableQuantity']);
    if (item != null && latest != null) {
      _reservedByItem.putIfAbsent(item, () => {})[id] = latest;
    }
    notifyListeners();
    final edit = _quoteEdits[id] = (_quoteEdits[id] ?? 0) + 1;
    final context = contextRevision;
    fullOrders.invalidate(id);
    unawaited(_reconcileQuote(id, edit, context));
  }

  Future<void> _reconcileQuote(String id, int edit, int context) async {
    final started = quoteQuantities.beginRead();
    try {
      final next = await port.read('order', keyword: id, language: locale == 'en' ? 'EN' : 'CN');
      if (isDisposed || contextRevision != context || _quoteEdits[id] != edit ||
          next.data['orderNumber'] != id) {
        return;
      }
      // This read participates in sequencing without patching visible quotes.
      quoteQuantities.accept(next.data, started);
    } on Object {
      // The confirmed reservation remains visible until the next market read.
    }
  }

  void _adjustCategoryCount(Object? category, int delta) {
    final id = marketNumber(category)?.toInt();
    final counts = blocks['categoryListings'];
    if (id == null || counts == null) return;
    final root = marketRootCategory(id);
    final row = counts.rows.where((entry) => entry['id'] == root).firstOrNull;
    final count = marketNumber(row?['count']);
    if (count == null) return;
    blocks['categoryListings'] = MarketRead({
      ...counts.data,
      'rows': marketMergeRow(counts.rows, 'id', root, {'count': (count + delta).clamp(0, 1 << 31)}),
    }, counts.readAt);
  }

  MarketRead mergeMarketWriteRead(String key, MarketRead read, int after) {
    var result = read;
    for (final entry in _blockEdits[key]?.entries ??
        const <MapEntry<String, (int, MarketRow?, bool, bool)>>[]) {
      final (revision, patch, insert, preferReadQuantity) = entry.value;
      if (revision > after &&
          (!preferReadQuantity || _quoteAvailable(read, entry.key) == null)) {
        result = _mergeQuote(key, result, entry.key, patch, insert);
      }
    }
    return result;
  }

  MarketRead _mergeQuote(String key, MarketRead read, String id, MarketRow? patch, bool insert) {
    final previous = read.rows;
    final next = marketMergeRow(previous, 'orderNumber', id, patch, insert: insert);
    if (identical(next, previous)) return read;
    if (insert && (key.startsWith('watch-price:') || key.startsWith('watch-buy:') ||
        key.startsWith('sell') || key.startsWith('buy'))) {
      final buy = key.startsWith('watch-buy:') || key.startsWith('buy');
      final descending = key.startsWith('watch-') ? buy : offerSortOrder(buy) == 'desc';
      next.sort((a, b) {
        final first = marketNumber(a['unitPrice']), second = marketNumber(b['unitPrice']);
        if (first == null) return second == null ? 0 : 1;
        if (second == null) return -1;
        return descending ? second.compareTo(first) : first.compareTo(second);
      });
    }
    return MarketRead({
      ...read.data,
      'rows': next,
      if (read.total != null)
        'total': (read.total! + next.length - previous.length).clamp(0, 1 << 31),
    }, read.readAt);
  }

  void _patchQuotes(String id, MarketRow? patch,
      {bool insertMarket = false, bool Function(String key)? addTo}) {
    final revision = ++marketWriteRevision;
    if (patch == null) {
      for (final quotes in _reservedByItem.values) {
        quotes.remove(id);
      }
    }
    for (final entry in blocks.entries.toList()) {
      final insert = addTo?.call(entry.key) == true;
      final updated = _mergeQuote(entry.key, entry.value, id, patch, insert);
      if (!identical(updated, entry.value)) {
        final edits = _blockEdits.putIfAbsent(entry.key, () => {});
        edits[id] = (revision, patch, insert || edits[id]?.$3 == true, false);
        blocks[entry.key] = updated;
      }
    }
    browser.patchOrder(id, patch, insert: insertMarket);
  }
}

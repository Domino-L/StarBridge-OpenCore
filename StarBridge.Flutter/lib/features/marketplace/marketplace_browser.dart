import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'marketplace_category_roots.dart';
import 'marketplace_port.dart';
import 'marketplace_prefetch.dart';
import 'marketplace_display_rules.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_quote_quantities.dart';

/// Market-only state. Item navigation does not own or reset this query.
class MarketplaceBrowser extends ChangeNotifier {
  MarketplaceBrowser(this.port, {MarketQuoteQuantities? quantities})
      : _quantities = quantities ?? MarketQuoteQuantities();
  final MarketQuoteQuantities _quantities;
  final MarketplacePort port;
  String kind = 'items',
      itemLayout = 'cards',
      orderLayout = 'cards',
      keyword = '';
  String language = 'CN';
  MarketRow? location;
  int category = 0;
  bool listed = true, loading = false, failed = false;
  final options = <String, String>{};
  List<MarketRow> _categories = [];
  List<MarketRow> get categories => _categories;
  set categories(List<MarketRow> rows) {
    _categories = rows;
    marketRememberCategories(rows);
  }

  MarketRead? result;
  bool get localQualityFilter => kind == 'orders' &&
      options['creatorType'] == '0' && options['minQuality'] != null;
  List<MarketRow> get visibleRows => kind == 'orders' && options['creatorType'] == '0'
      ? marketBuyQualityRows(result?.rows ?? [], options) : result?.rows ?? [];
  final overview = <String, int>{};
  bool overviewFailed = false, _overviewLoaded = false;
  int _overviewEpoch = 0;
  double offset = 0;
  int _epoch = 0, _page = 1;
  bool _disposed = false;
  int _orderRevision = 0;
  bool _quietReading = false;
  final _reads = MarketAreaReads();
  final _inFlightOrderWrites = <(int, String, MarketRow?, bool, bool)>[];
  String get layout => kind == 'items' ? itemLayout : orderLayout;
  List<MarketRow> get path {
    final rows = <MarketRow>[];
    var id = category;
    final seen = <int>{};
    while (id > 0 && seen.add(id)) {
      final row = categories.where((r) => r['id'] == id).firstOrNull;
      if (row == null) break;
      rows.insert(0, row);
      id = marketNumber(row['parentId'])?.toInt() ?? 0;
    }
    return rows;
  }

  MarketRow get config {
    for (final row in path.reversed) {
      try {
        final raw = row['filterConfig'];
        final parsed = raw is String ? jsonDecode(raw) : raw;
        if (parsed is Map) return Map<String, Object?>.from(parsed);
      } on FormatException {
        /* Invalid child config inherits its parent. */
      }
    }
    return const {};
  }

  Future<void> initialize(List<MarketRow> rows) async {
    categories = rows;
    if (result == null && !loading) await reload();
  }

  /// [narrow]: the orders tab's own category tree narrows the current order
  /// filters (side, type, price…) instead of replacing them; only the items
  /// tab has category-specific filters to reset (G3, user 2026-11-14).
  Future<void> choose({
    int? category,
    String? keyword,
    String? kind,
    bool narrow = false,
  }) async {
    final narrowOrders = narrow && category != null && this.kind == 'orders';
    if (category != null) {
      this.category = category;
      listed = true;
      this.keyword = '';
    }
    if (keyword != null) {
      this.keyword = keyword;
      listed = false;
    }
    if (kind != null) {
      this.kind = kind;
      if (kind == 'orders') this.category = 0;
    }
    if (!narrowOrders) {
      options.clear();
      location = null;
    }
    await reload(reset: true);
  }

  Future<void> filter(String key, String? value) async {
    if (key == 'displayType' && (value == '2' || value == '3')) {
      options.remove('minPrice');
      options.remove('maxPrice');
      if (options['sortType'] == 'price') {
        options['sortType'] = 'time';
        options['sortOrder'] = 'desc';
      }
    }
    if (key == 'locationId' && (value == null || value.isEmpty)) {
      location = null;
    }
    if (value == null || value.isEmpty) {
      options.remove(key);
    } else {
      options[key] = value;
    }
    await reload(reset: true);
  }

  Future<void> toggleListed(bool value) async {
    listed = value;
    await reload(reset: true);
  }

  void setLayout(String value) {
    if (kind == 'items') {
      itemLayout = value;
    } else {
      orderLayout = value;
    }
    notifyListeners();
  }

  Future<void> clear() async {
    options.clear();
    location = null;
    listed = false;
    keyword = '';
    await reload(reset: true);
  }

  /// Aggregate totals come from SCM page totals, never from a partial loaded page.
  Future<void> refreshOverview() async {
    final version = ++_overviewEpoch;
    var failure = false;
    await Future.wait([
      for (final entry in [('all', -1), ('sell', 1), ('buy', 0), ('barter', 2)])
        () async {
          try {
            final read = await port.read(
              entry.$2 < 0 ? 'marketOrders' : 'latest',
              side: entry.$2 < 0 ? 1 : entry.$2,
              language: language,
            );
            if (!_disposed && version == _overviewEpoch && read.total != null) {
              overview[entry.$1] = read.total!;
            }
            if (read.total == null) failure = true;
          } on Object {
            failure = true;
          }
        }(),
    ]);
    if (!_disposed && version == _overviewEpoch) {
      _overviewLoaded = true;
      overviewFailed = failure;
      notifyListeners();
    }
  }

  Future<void> reload({bool reset = false, bool more = false, bool quiet = false, bool Function()? visible}) async {
    if (_disposed || more && (loading || !marketHasMore(result))) return;
    final lastEpoch = _epoch, generation = port.generation;
    if (quiet) {
      if (kind != 'orders') return;
      if (_reads.busy('orders') && !await _reads.wait('orders', () =>
          !_disposed && lastEpoch == _epoch && generation == port.generation && visible?.call() != false)) {
        return;
      }
      if (result == null) return;
    }
    final done = _reads.begin('orders');
    final overviewWork = !quiet && !more && (!_overviewLoaded || !reset)
        ? refreshOverview()
        : Future<void>.value();
    final epoch = ++_epoch;
    final page = quiet ? _page : more ? _page + 1 : 1;
    final readingOrders = kind == 'orders';
    final base = result;
    final before = _orderRevision;
    _inFlightOrderWrites.clear();
    if (reset) {
      offset = 0;
      result = null;
    }
    _quietReading = quiet;
    if (!quiet) {
      loading = true;
      failed = false;
      notifyListeners();
    }
    try {
      Future<MarketRead> read(int page) async {
        final started = _quantities.beginRead();
        final read = await port.read(
          kind == 'items' ? 'marketItems' : 'marketOrders',
          keyword: keyword,
          category: category,
          page: page,
          language: language,
          options: {
            if (kind == 'items') 'sortKey': 'totalOrderCount',
            if (kind == 'orders') 'sortType': 'time',
            'sortOrder': 'desc',
            ...marketReadFilters(options,
                buy: kind == 'orders' && options['creatorType'] == '0'),
            if (kind == 'items' && listed) 'minOrderCount': '1',
          },
        );
        if (_disposed || epoch != _epoch || generation != port.generation) {
          throw const MarketReadRetired();
        }
        return readingOrders ? _quantities.acceptPage(read, started) : read;
      }
      final next = quiet ? await marketReadLoadedPages(page, 'orderNumber', read) : await read(page);
      if (_disposed || epoch != _epoch) return;
      if (quiet) failed = false;
      final previous = readingOrders ? base : result;
      result = more && previous != null
          ? MarketRead({
              ...next.data,
              if (next.rows.isEmpty) ...previous.data,
              if (next.rows.isEmpty) 'pageEnd': true,
              'rows': [...previous.rows, ...next.rows],
            }, next.readAt)
          : next;
      if (readingOrders) {
        var merged = result!;
        final indexed = <Object, MarketRow>{};
        for (final row in merged.rows) {
          final key = row['orderNumber'] ?? Object();
          indexed[key] = {...?indexed[key], ...marketPresentFields(row)};
        }
        final freshQuantities = {
          for (final row in next.rows)
            if (row['availableQuantity'] != null) row['orderNumber'],
        };
        merged = MarketRead({
          ...merged.data,
          'rows': indexed.values.toList(),
        }, merged.readAt);
        for (final (revision, id, patch, insert, preferReadQuantity) in _inFlightOrderWrites) {
          if (revision > before &&
              (!preferReadQuantity || !freshQuantities.contains(id))) {
            merged = _patchOrderRead(merged, id, patch, insert);
          }
        }
        result = merged;
      }
      _page = quiet ? (next.data['loadedPage'] as int? ?? page) : page;
    } on Object {
      if (!quiet && !_disposed && epoch == _epoch) failed = true;
    } finally {
      await overviewWork;
      _reads.end('orders', done);
      if (!_disposed && epoch == _epoch) {
        _inFlightOrderWrites.clear();
        _quietReading = false;
        loading = false;
        notifyListeners();
      }
    }
  }

  void adjustOrderCount(int side, int delta) {
    final key = const {0: 'buy', 1: 'sell', 2: 'barter'}[side];
    for (final count in ['all', ?key]) {
      if (overview[count] case final previous?) {
        overview[count] = (previous + delta).clamp(0, 1 << 31);
      }
    }
    notifyListeners();
  }

  void patchOrder(String id, MarketRow? patch,
      {bool insert = false, bool preferReadQuantity = false}) {
    if (kind != 'orders' || _disposed) return;
    final add = insert && _plainMarket(patch);
    final revision = ++_orderRevision;
    if (loading || _quietReading) _inFlightOrderWrites.add((revision, id, patch, add, preferReadQuantity));
    final snapshot = result;
    if (snapshot == null) return;
    final updated = _patchOrderRead(snapshot, id, patch, add);
    if (identical(updated, snapshot)) return;
    result = updated;
    notifyListeners();
  }

  bool _plainMarket(MarketRow? patch) => category == 0 && keyword.isEmpty &&
        options.keys.every((key) => key == 'creatorType' || key == 'displayType') &&
        (options['creatorType'] == null || options['creatorType'] == '${patch?['creatorType']}') &&
        (options['displayType'] == null || options['displayType'] == '${patch?['displayType']}');

  MarketRead _patchOrderRead(MarketRead snapshot, String id, MarketRow? patch, bool insert) {
    final rows = snapshot.rows;
    final next = marketMergeRow(rows, 'orderNumber', id, patch, insert: insert);
    if (identical(next, rows)) return snapshot;
    return MarketRead({
      ...snapshot.data,
      'rows': next,
      if (snapshot.total != null) 'total': snapshot.total! + next.length - rows.length,
    }, snapshot.readAt);
  }

  void reset() {
    _overviewEpoch++;
    _overviewLoaded = false;
    overviewFailed = false;
    overview.clear();
    _epoch++;
    _reads.clear();
    _inFlightOrderWrites.clear();
    result = null;
    options.clear();
    category = 0;
    kind = 'items';
    listed = true;
    location = null;
    keyword = '';
    offset = 0;
    loading = false;
    _quietReading = false;
    failed = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}

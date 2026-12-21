import 'dart:async';
import 'automatic_update_marketplace_trades.dart';

import 'package:flutter/widgets.dart';

import 'marketplace_category_recheck.dart';
import 'marketplace_best_prices.dart';
import 'marketplace_order_full.dart';
import 'marketplace_trade_locations.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_local_writes.dart';
import 'marketplace_navigation_history.dart';
export 'marketplace_navigation_history.dart' show MarketPlace;
import 'marketplace_controller_catalog.dart';
export 'marketplace_controller_catalog.dart';
import 'marketplace_chat_controller.dart';
import 'marketplace_port.dart';
import 'marketplace_browser.dart';
import 'marketplace_pending_write.dart';
import 'marketplace_quote_quantities.dart';
import 'marketplace_quality.dart';
import 'marketplace_controller_account.dart';
import 'marketplace_controller_offers.dart';
import 'marketplace_controller_preferences.dart';
import 'marketplace_controller_watch.dart';
export 'marketplace_controller_watch.dart' show MarketWatchEntry;
import 'marketplace_details.dart' show marketRememberZones, marketMyOrders;

/// Page state and bounded snapshots only. SCM remains the authority for all market facts.
final class MarketplaceController extends ChangeNotifier
    with
        MarketplacePreferences,
        MarketplaceOffers,
        MarketplaceAccount,
        MarketplaceWatch,
        MarketplaceLocalWrites {
  MarketplaceController(this.port) {
    trades.addListener(notifyListeners);
    startListingPushes();
  }
  @override
  final MarketplacePort port;
  @override
  Future<void> Function(BuildContext)? login;
  Future<void> Function(BuildContext)? openScm;

  /// The app-wide SCM trade chat (0.7.2 G9), for 私信对方 / 联系卖家.
  MarketplaceChatController? tradeChat;

  /// Opens another destination (e.g. /communities); set by the hall page, whose
  /// context reaches the shell's navigation actions.
  void Function(String route)? openDestination;

  /// Over the game (the menu overlay) the trade profile is not edited, because
  /// the form shows the contact number. The summary points to the client.
  bool profileEditedInClient = false;
  @override
  late final fullOrders = MarketOrderFull(
    port, language: () => locale == 'en' ? 'EN' : 'CN', quantities: quoteQuantities,
  );
  late final tradeLocations = MarketTradeLocations(port);
  @override
  late final browser = MarketplaceBrowser(port, quantities: quoteQuantities);
  @override
  late final trades = AutomaticUpdateMarketplaceTrades(port, language: () => locale == 'en' ? 'EN' : 'CN');
  int _itemOrigin = 0;

  /// Where 返回 goes (user 10-29: "返回永远是返回上一页"). Each in-hall step —
  /// opening an item, a related catalog or a search — remembers the page it
  /// left; switching the top tabs starts over. Scroll positions come back from
  /// the pages' PageStorageKeys; item tabs and catalog filters from here.
  final _history = MarketNavigationHistory();
  MarketPlace get _here => (
    mainTab: mainTab,
    itemId: itemId,
    itemTab: itemTab,
    categoryId: categoryId,
    keyword: keyword,
    relation: relation,
    relatedId: relatedId,
  );
  MarketPlace? get backTarget => _history.target;

  /// The tab an item page returns to when it has no history (opened from a tab).
  int get itemOrigin => _itemOrigin;

  void _remember() => _history.remember(_here);

  @override
  final blocks = <String, MarketRead>{};
  @override
  final failures = <String>{};
  @override
  final loading = <String>{};
  final focusRequests = ValueNotifier(0);
  final _versions = <String, int>{};
  bool _disposed = false, _initialized = false;
  final _blockReads = MarketAreaReads();
  int _context = 0;
  @override int mainTab = 0, itemTab = 0;
  @override
  int side = 1;

  /// The open item tab's block: offers (single or checklist), trend, sources.
  @override
  String get itemTabKey => itemTab < 2
      ? offerKey(itemTab == 1)
      : const ['trend', 'acquisition'][itemTab - 2];
  @override
  int? itemId;
  int? categoryId;
  String keyword = '';
  @override
  String locale = 'cn';
  double hallOffset = 0;
  String relation = '', layout = 'cards';
  int relatedId = 0;
  @override
  bool get hasCatalog =>
      relation.isNotEmpty || categoryId != null || keyword.isNotEmpty;
  Future<void> saveView() {
    final view = <String, Object?>{
      'keyword': keyword,
      'category': categoryId,
      'relation': relation,
      'relatedId': relatedId,
      'layout': layout,
      // "All types" is not written: a build that only knows sides 0-2 fails on
      // it when reading this file back. After a restart the default side shows.
      'side': side == allSides ? 1 : side,
      'itemLayout': browser.itemLayout,
      'orderLayout': browser.orderLayout,
    };
    return savePreference('view', view);
  }

  @override
  @protected
  void restoreView(Map<Object?, Object?> raw) {
    keyword = raw['keyword'] as String? ?? '';
    categoryId = marketNumber(raw['category'])?.toInt();
    relation = raw['relation'] as String? ?? '';
    relatedId = marketNumber(raw['relatedId'])?.toInt() ?? 0;
    layout = raw['layout'] == 'rows' ? 'rows' : 'cards';
    final restoredSide = marketNumber(raw['side'])?.toInt() ?? 1;
    browser.itemLayout = raw['itemLayout'] == 'rows' ? 'rows' : 'cards';
    browser.orderLayout = raw['orderLayout'] == 'rows' ? 'rows' : 'cards';
    // The first screen already asked for the default side; only a
    // different remembered side needs its own read.
    if (restoredSide != side) {
      side = restoredSide;
      blocks.remove('latest');
      unawaited(loadLatest());
    }
    if (hasCatalog) unawaited(refreshCatalog());
  }

  Future<void> setLayout(String value) async {
    if (value != 'cards' && value != 'rows') return;
    layout = value;
    notifyListeners();
    await saveView();
  }

  Future<void> related(String kind, int id) async {
    _remember();
    // The chip names this item ("兼容：<name>"), so keep its row at hand.
    if (itemId == id && blocks['item'] != null) {
      blocks['recent:$id'] ??= blocks['item']!;
    }
    relation = kind;
    relatedId = id;
    keyword = '';
    categoryId = null;
    itemId = null;
    mainTab = 0;
    blocks.remove('catalog');
    notifyListeners();
    await Future.wait([refreshCatalog(), saveView()]);
  }

  Future<void> refreshHall() {
    fullOrders.clear();
    return Future.wait([
      load('categories', 'categories'),
      load('trending', 'trending'),
      loadLatest(),
      loadFavorites(),
      load('reputation', 'reputation'),
      load('categoryListings', 'categoryListings'),
      refreshMyOrders(),
      loadTradeProfile(),
      trades.refresh(),
      load('timezones', 'timezones'),
    ]);
  }
  Future<void> refreshItem() async {
    final id = itemId;
    if (id == null) return;
    await Future.wait([
      load('item', 'item', id: id),
      loadOffers(id),
      load('trend', 'trend', id: id),
      load('acquisition', 'acquisition', id: id),
    ]);
  }

  int? get activeCategory => categoryId;
  bool get hasItem => itemId != null;
  bool get itemLoading => loading.contains('item');
  @override
  int get contextRevision => _context;
  @override
  @protected
  bool get isDisposed => _disposed;
  Future<void> changeLocale(String value) async {
    if (locale == value) return;
    locale = value;
    browser.language = value == 'en' ? 'EN' : 'CN';
    if (!_initialized) return;
    await Future.wait([
      loadLatest(),
      if (browser.result != null) browser.reload(),
      if (trades.listLoaded) trades.refresh(),
      load('trending', 'trending'),
      // Both sides again in the current mode (single or checklist) and filters.
      if (itemId != null) loadOffers(itemId!),
    ]);
  }

  Future<void> focusSearch() async {
    _focusPending = true;
    focusRequests.value++;
  }

  /// A search-focus request is used once: a page built later (an ordinary
  /// visit) must not re-open the search for an old shortcut press.
  bool _focusPending = false;
  bool takeFocusRequest() {
    final pending = _focusPending;
    _focusPending = false;
    return pending;
  }

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    unawaited(trades.start());
    unawaited(refreshMyOrders());
    unawaited(loadTradeProfile());
    // The Host admits four public reads at a time, so what the first screen
    // shows goes first. The per-category counts fan out into ten reads and
    // only decorate the tiles; favourites (three reads each) sit below the
    // fold; recent items only feed the search panel. Each waits its turn.
    final firstScreen = [
      load('categories', 'categories'),
      loadLatest(),
      load('trending', 'trending'),
      readPreferences(),
    ];
    await Future.wait([
      ...firstScreen,
      Future.wait(firstScreen)
          .then((_) {
            if (!_firstScreenDone.isCompleted) _firstScreenDone.complete();
            return Future.wait([
              load('categoryListings', 'categoryListings'),
              load('locations', 'locations'),
              load('reputation', 'reputation'),
              load('timezones', 'timezones'),
              loadFavorites(),
            ]);
          })
          .then((_) => loadRecentItems()),
    ]);
  }

  /// Completes once the hall's first-screen reads have answered.
  final _firstScreenDone = Completer<void>();

  /// Details for the search panel's 最近浏览 (at most eight items).
  Future<void> loadRecentItems() => Future.wait(
    recentItems.take(8).map((id) => load('recent:$id', 'item', id: id)),
  );

  /// Best live prices for the cards on screen (see MarketBestPrices).
  late final _bestPrices = MarketBestPrices(
    read: (keyword) => port.read('bestPrices', keyword: keyword),
    isCurrent: (revision) => !_disposed && revision == _context,
    changed: notifyListeners,
  );
  @override
  num? bestPrice(int itemId, int side) => _bestPrices.price(itemId, side);

  /// Live tier pricing per item (hover box, item page, publish), on demand.
  @override
  late final qualityTiers = MarketQualityTiersStore(
    read: (itemId) => port.read('qualityTiers', keyword: '$itemId'),
    changed: () {
      if (!_disposed) notifyListeners();
    },
  );
  bool hasBestPrice(int itemId, int side) => _bestPrices.has(itemId, side);
  bool bestPriceNone(int itemId, int side) => _bestPrices.none(itemId, side);
  /// The price tags only decorate cards: they wait for the first screen so
  /// they never take a read slot from categories, latest or trending.
  @override Future<void> ensureBestPrices(Iterable<(int, int)> wanted, {bool urgent = false}) async {
    if (!urgent && _initialized && !_firstScreenDone.isCompleted) {
      await _firstScreenDone.future;
    }
    if (_disposed) return;
    return _bestPrices.ensure(wanted, _context);
  }

  @override
  Future<void> load(
    String key,
    String operation, {
    int id = 0,
    String query = '',
    int category = 0,
    int side = 1,
    int page = 1,
    bool append = false,
    bool quiet = false,
    Map<String, String> options = const {},
  }) async {
    if (_disposed || append && loading.contains(key)) return;
    final context = _context, lastVersion = _versions[key], generation = port.generation;
    final area = (mainTab, itemId, itemTab, hasCatalog);
    if (quiet && _blockReads.busy(key) && !await _blockReads.wait(key, () =>
        !_disposed && context == _context && lastVersion == _versions[key] &&
        generation == port.generation && hallVisible && area == (mainTab, itemId, itemTab, hasCatalog))) {
      return;
    }
    final done = _blockReads.begin(key);
    final previous = blocks[key];
    if (quiet) page = marketNumber(previous?.data['loadedPage'])?.toInt() ?? 1;

    if (!append && !quiet) {
      _rereads[key] = () => load(key, operation, id: id, query: query,
          category: category, side: side, page: page, options: options);
    }
    final version = (_versions[key] ?? 0) + 1;
    final writeRevision = marketWriteRevision;
    _versions[key] = version;
    if (!quiet) {
      loading.add(key);
      failures.remove(key);
      notifyListeners();
    }
    try {
      bool current() => !_disposed && context == _context && _versions[key] == version && generation == port.generation;
      Future<MarketRead> read(int page) async {
        final started = quoteQuantities.beginRead();
        final read = await port.read(operation, language: locale == 'en' ? 'EN' : 'CN',
            id: id, keyword: query, category: category, side: side, page: page, options: options);
        if (!current()) throw const MarketReadRetired();
        return operation == 'offers' || operation == 'latest' ? quoteQuantities.acceptPage(read, started) : read;
      }
      var result = quiet ? await marketReadLoadedPages(page, operation == 'trending' ? 'id' : 'orderNumber', read) : await read(page);
      if (!current()) return;
      if (!quiet) result = MarketRead({...result.data, 'loadedPage': page}, result.readAt);
      if (append && previous != null) {
        result = MarketRead({
          ...result.data,
          if (result.rows.isEmpty) 'pageEnd': true,
          'rows': [...previous.rows, ...result.rows],
        }, result.readAt);
      }
      result = mergeMarketWriteRead(key, result, writeRevision);
      if (quiet) failures.remove(key);
      blocks[key] = result;
      if (!append && !quiet && (key == 'trending' || key == 'latest')) {
        _categoryRecheck.track(
          key,
          result,
          () => port.read(
            operation,
            language: locale == 'en' ? 'EN' : 'CN',
            side: side,
            page: page,
          ),
        );
      }
      _rereads.remove(key);
      if (failures.isEmpty) _rereadRound = 0;
      refiltering.remove(key);
      _refilterUndo.remove(key);
      if (key == 'categories') browser.categories = result.rows;
      if (key == 'timezones') marketRememberZones(result.rows);
    } on Object {
      if (!quiet && !_disposed && context == _context && _versions[key] == version) {
        failures.add(key);
        // The previous filter's rows must not pass for the new filter's. Its
        // undo is gone too, so a reread could bring back a cancelled filter.
        if (refiltering.remove(key)) {
          blocks.remove(key);
          _rereads.remove(key);
        }
        // A failed next page keeps its rows; rereading page one would drop them.
        if (append) _rereads.remove(key);
        _scheduleReread();
        _refilterUndo.remove(key);
      }
    } finally {
      _blockReads.end(key, done);
      if (!_disposed && context == _context && _versions[key] == version) {
        loading.remove(key);
        notifyListeners();
      }
    }
  }

  // After a Host restart the first burst can time out at the back of the
  // queue, and nothing else asks again while the page stays open.
  static const _rereadDelays = [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];
  final _rereads = <String, Future<void> Function()>{};
  Timer? _rereadTimer;
  int _rereadRound = 0;
  bool _rereading = false;
  void _scheduleReread() {
    if (_rereading || _rereadTimer != null) return;
    if (_rereadRound >= _rereadDelays.length) return;
    _rereadTimer = Timer(_rereadDelays[_rereadRound++], () {
      _rereadTimer = null;
      unawaited(_rereadFailed());
    });
  }

  Future<void> _rereadFailed() async {
    final context = _context;
    _rereading = true;
    final due = failures.where(_rereads.containsKey).toList();
    // Four at a time, what the Host admits, so this does not repeat the burst.
    for (var i = 0; i < due.length; i += 4) {
      if (_disposed || context != _context) return;
      await Future.wait([
        for (final key in due.skip(i).take(4))
          // A key can leave while the batch before it runs.
          if (failures.contains(key) && _rereads.containsKey(key))
            _rereads[key]!(),
      ]);
    }
    if (_disposed || context != _context) return;
    _rereading = false;
    if (failures.any(_rereads.containsKey)) _scheduleReread();
  }

  late final _categoryRecheck = MarketCategoryRecheck(
    current: (key) => blocks[key],
    store: (key, read) {
      blocks[key] = read;
      notifyListeners();
    },
  );

  Future<void> loadLatest() => load('latest', 'latest', side: side);

  /// Keys whose rows still belong to the previous filter while the new
  /// filter's rows load; the page dims them instead of blanking.
  @override
  final refiltering = <String>{};
  final _refilterUndo = <String, VoidCallback>{};

  /// The rows each refiltered key showed before the change, with that change's
  /// undo. Cancelling puts back every key of the change, including a side
  /// whose new rows already arrived (CX-HALL-CHECKLIST-A2-REVIEW P2).
  final _refilterBefore = <String, (VoidCallback, MarketRead)>{};

  /// Keeps [keys]' current rows on screen until the new filter's rows arrive;
  /// [undo] puts the previous filter back if the wait is cancelled.
  @override
  void refilter(Iterable<String> keys, VoidCallback undo) {
    // Changes that can no longer be cancelled keep nothing.
    _refilterBefore.removeWhere(
      (_, entry) => !_refilterUndo.values.any((u) => identical(u, entry.$1)),
    );
    // A key still waiting on an earlier change merges the two: cancelling
    // undoes both, newest first, with the rows from before the earlier one
    // (CX-HALL-CHECKLIST-A2-REVIEW-R2 P2).
    final earlier = [for (final key in keys) ?_refilterUndo[key]];
    var change = undo;
    if (earlier.isNotEmpty) {
      bool merged(VoidCallback u) => earlier.any((e) => identical(e, u));
      change = () {
        undo();
        earlier.reversed.toSet().forEach((u) => u());
      };
      _refilterUndo.updateAll((_, u) => merged(u) ? change : u);
      _refilterBefore.updateAll(
        (_, entry) => merged(entry.$1) ? (change, entry.$2) : entry,
      );
    }
    for (final key in keys) {
      failures.remove(key);
      final read = blocks[key];
      if (read == null) continue;
      refiltering.add(key);
      _refilterUndo[key] = change;
      if (!identical(_refilterBefore[key]?.$1, change)) {
        _refilterBefore[key] = (change, read);
      }
    }
  }

  /// Stops waiting: the previous filter and its rows come back as they were.
  void cancelRefilter(String key) {
    final undo = _refilterUndo[key];
    if (undo == null) return;
    final keys = {
      for (final entry in _refilterUndo.entries)
        if (identical(entry.value, undo)) entry.key,
      for (final entry in _refilterBefore.entries)
        if (identical(entry.value.$1, undo)) entry.key,
    };
    for (final k in keys) {
      _refilterUndo.remove(k);
      refiltering.remove(k);
      _rereads.remove(k);
      loading.remove(k);
      _versions[k] = (_versions[k] ?? 0) + 1;
      // A side that already showed the new filter's rows goes back too.
      final before = _refilterBefore.remove(k);
      if (before != null) {
        blocks[k] = before.$2;
        failures.remove(k);
      }
    }
    undo();
    notifyListeners();
    unawaited(saveView());
  }

  /// No type filter on the hall's latest listings (sell, buy and barter together).
  static const allSides = 3;

  /// User 10-29: activating the selected filter again clears it back to all
  /// types; none highlighted means all.
  Future<void> toggleSide(int value) =>
      setSide(side == value ? allSides : value);

  Future<void> setSide(int value) async {
    final before = side;
    if (side != value) refilter(const ['latest'], () => side = before);
    side = value;
    await Future.wait([loadLatest(), saveView()]);
  }

  Future<List<MarketRow>> search(String query) async {
    if (query.trim().isEmpty) return const [];
    final generation = port.generation, context = _context;
    final result = await port.read('search', keyword: query.trim());
    if (_disposed || generation != port.generation || context != _context) {
      return const [];
    }
    return result.rows;
  }

  Future<void> browse({String query = '', int? category}) async {
    // Refining filters inside the catalog replaces the step instead of piling up history.
    final inCatalog =
        itemId == null &&
        mainTab == 0 &&
        (relation.isNotEmpty || keyword.isNotEmpty || categoryId != null);
    if (!inCatalog) _remember();
    final (beforeRelation, beforeId, beforeKeyword, beforeCategory) = (
      relation,
      relatedId,
      keyword,
      categoryId,
    );
    if (inCatalog) {
      refilter(const ['catalog'], () {
        relation = beforeRelation;
        relatedId = beforeId;
        keyword = beforeKeyword;
        categoryId = beforeCategory;
      });
    } else {
      blocks.remove('catalog');
    }
    relation = '';
    relatedId = 0;
    keyword = query;
    categoryId = category;
    itemId = null;
    mainTab = 0;
    notifyListeners();
    await Future.wait([refreshCatalog(), saveView()]);
  }

  Future<void> marketCategory(int id) async {
    browser.categories = blocks['categories']?.rows ?? [];
    mainTab = 1;
    itemId = null;
    notifyListeners();
    await browser.choose(category: id, kind: 'items');
  }

  Future<void> moreCatalog() {
    final count = blocks['catalog']?.rows.length ?? 0;
    return load(
      'catalog',
      relation.isEmpty ? 'search' : relation,
      id: relatedId,
      query: keyword,
      category: categoryId ?? 0,
      page:
          (marketNumber(blocks['catalog']?.data['loadedPage'])?.toInt() ??
              count ~/ 20) +
          1,
      append: true,
    );
  }

  Future<void> openItem(
    int id, {
    String? search,
    int tab = 0,
    bool record = true,
  }) async {
    if (_disposed || id <= 0) return;
    if (itemId == id) return refreshItem();
    if (record) _remember();
    for (final key in [
      'item',
      'sell',
      'buy',
      'sell-checklist',
      'buy-checklist',
      'trend',
      'acquisition',
      'blueprints',
    ]) {
      _versions[key] = (_versions[key] ?? 0) + 1;
      blocks.remove(key);
      failures.remove(key);
      loading.remove(key);
      refiltering.remove(key);
      _refilterUndo.remove(key);
      _refilterBefore.remove(key);
    }
    if (itemId == null) _itemOrigin = mainTab;
    itemId = id;
    itemTab = tab;
    mainTab = 0;
    offerFilters.clear();
    offerSortField = 'price';
    offerSortDesc = true;
    offerLocation = null;
    notifyListeners();
    unawaited(remember(id, search));
    await Future.wait([
      load('item', 'item', id: id),
      loadOffers(id),
      load('trend', 'trend', id: id),
      load('acquisition', 'acquisition', id: id),
    ]);
    if (itemId == id && blocks['item'] != null) {
      blocks['recent:$id'] = blocks['item']!;
    }
  }

  void back() {
    if (_history.back() case final place?) return _restore(place);
    if (itemId == null) return hall();
    itemId = null;
    mainTab = _itemOrigin;
    notifyListeners();
  }

  void _restore(MarketPlace place) {
    mainTab = place.mainTab;
    categoryId = place.categoryId;
    keyword = place.keyword;
    relation = place.relation;
    relatedId = place.relatedId;
    if (place.itemId case final int id) {
      if (itemId == id) {
        itemTab = place.itemTab;
        notifyListeners();
      } else {
        unawaited(openItem(id, tab: place.itemTab, record: false));
      }
    } else {
      itemId = null;
      notifyListeners();
      final catalog =
          relation.isNotEmpty || keyword.isNotEmpty || categoryId != null;
      if (mainTab == 0 && catalog && blocks['catalog'] == null) {
        unawaited(refreshCatalog());
      }
    }
    unawaited(saveView());
  }

  void hall() {
    _history.clear();
    itemId = null;
    categoryId = null;
    keyword = '';
    relation = '';
    relatedId = 0;
    mainTab = 0;
    unawaited(saveView());
    notifyListeners();
  }

  @override
  void tab(int value) {
    if (value == 0) return hall();
    _history.clear();
    itemId = null;
    mainTab = value;
    if (value == 1) {
      unawaited(browser.initialize(blocks['categories']?.rows ?? []));
    }
    notifyListeners();
  }
  void selectItemTab(int value) {
    itemTab = value;
    notifyListeners();
  }
  @override
  final quoteQuantities = MarketQuoteQuantities();
  var contractPendingWrites = MarketContractPendingWrites();

  void contextChanged() {
    contractPendingWrites.detach();
    contractPendingWrites = MarketContractPendingWrites();
    quoteQuantities.clear();
    resetLocalWrites();
    fullOrders.clear(forgetRecent: true);
    tradeLocations.clear();
    _history.clear();
    marketMyOrders.clear();
    tradeProfile = null;
    _bestPrices.clear();
    qualityTiers.clear();
    myListings = const [];
    myListingsLoaded = false;
    myListingsError = null;
    trades.reset();
    browser.reset();
    final active = _initialized;
    _context++;
    _initialized = false;
    _rereadTimer?.cancel();
    _rereadTimer = null;
    _rereadRound = 0;
    _rereading = false;
    _rereads.clear();
    _categoryRecheck.cancel();
    resetPreferences();
    relation = '';
    relatedId = 0;
    layout = 'cards';
    side = 1;
    _blockReads.clear();
    _versions.clear();
    blocks.clear();
    failures.clear();
    loading.clear();
    refiltering.clear();
    _refilterUndo.clear();
    _refilterBefore.clear();
    itemId = null;
    categoryId = null;
    keyword = '';
    mainTab = 0;
    hallOffset = 0;
    notifyListeners();
    if (active) unawaited(initialize());
  }
  @override
  void dispose() {
    _disposed = true;
    contractPendingWrites.detach();
    resetLocalWrites();
    fullOrders.dispose();
    tradeLocations.clear();
    _context++;
    _rereadTimer?.cancel();
    _rereadTimer = null;
    _categoryRecheck.cancel();
    focusRequests.dispose();
    pageRefresh.dispose();
    browser.dispose();
    trades.dispose();
    port.dispose();
    super.dispose();
  }
}

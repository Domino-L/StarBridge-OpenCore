import 'dart:async';
import '../../app/runtime/automatic_update_guard.dart';
import 'package:flutter/widgets.dart';
import 'marketplace_category_roots.dart';
import 'marketplace_listing_claims.dart';
import 'marketplace_listing_reads.dart';
import 'marketplace_listings_section_reads.dart';
import 'marketplace_read_round.dart';
import 'marketplace_listings_drain.dart';
import 'marketplace_pending_write.dart';
import 'marketplace_details.dart' show marketMyOrders;
import 'marketplace_port.dart';
import 'marketplace_numbers.dart';
import 'marketplace_recovery.dart';
import 'marketplace_quality.dart';
import 'marketplace_order_full.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_trades_controller.dart' show marketplaceAppBinding, marketQualityRejections;
export 'marketplace_listing_draft.dart';
export 'marketplace_listing_reads.dart' show MarketplaceListingsPort,
    MarketplaceListingLookup, MarketplaceListingResults, ListingReadSection;
class MarketplaceListingsController extends ChangeNotifier
    with MarketplaceListingSectionReads {
  MarketplaceListingsController(this.port) {
    _releaseUpdateGuard = AutomaticUpdateGuard.instance.register(
      () => pending || writeUncertain || inspectingWrite, changes: this);
  }
  late final void Function() _releaseUpdateGuard;
  final MarketplaceListingsPort port;
  MarketOrderFull? fullOrders;
  Future<void> Function(BuildContext, MarketRow)? openOrder;
  Future<void> Function(BuildContext)? login;
  void Function(String id, MarketRow? row,
      {required bool add, required bool settled, required MarketRow changes})? onRow;
  void Function(MarketRow)? onReceipt;
  void Function(List<MarketRow>, int?)? onListingsRead;
  Set<Object?> _firstListingIds = {};
  MarketRow? Function(String id)? findRow;
  final _mutations = <String, int>{};
  final _rowChanges = <String, MarketRow?>{};
  int _mutation = 0;
  final _uncertainWrites = <MarketPendingWrite>[];
  Iterable<MarketPendingWrite> get uncertainWrites => _uncertainWrites;
  bool get writeUncertain => _uncertainWrites.isNotEmpty;
  MarketPendingWrite? pendingWrite(String operation, MarketRow input) =>
      _uncertainWrites.where((write) => write.matches(operation, input)).firstOrNull;
  void abandonUncertainWrite(MarketPendingWrite write) {
    if (_disposed || !_uncertainWrites.remove(write)) return;
    error = marketAbandonedWriteWarning;
    errorCode = null;
    notifyListeners();
  }
  bool inspectingWrite = false;
  final _claims = MarketplaceListingClaims();
  bool _unnumberedPublish = false;
  bool get publishSyncNotice => _unnumberedPublish || _claims.pending;
  int _createSequence = 0;
  Future<void>? _claimPage;
  bool get hasSyncingListing => rows.any((row) => row['syncing'] == true);
  bool _prepared = false;
  bool get prepared => _prepared;
  Future<void> prepare() async {
    if (!_prepared) await refresh(drain: false);
  }
  num? Function(int, int)? bestPrice;
  Future<void> Function(Iterable<(int, int)>)? ensureBestPrices;
  int? get activeSingleListingCount => marketListingCount(rows, total);
  bool get capacityFull => marketListingFull(rows, total, limit);
  num? listingBestPrice(MarketRow row) {
    if (!marketSingleListing(row)) return null;
    // The hall's live best price; a row that carries its own `best` (the
    // Host does not send one today) is used only when the hall is absent.
    final read = bestPrice;
    if (read == null) return marketNumber(row['best']);
    final id = marketNumber(row['itemId'])?.toInt();
    return id == null ? null : read(id, row['side'] == 'buy' ? 0 : 1);
  }
  Future<void> ensureListingPrices(List<MarketRow> listings) async {
    final read = ensureBestPrices;
    if (read == null) return;
    await marketReadListingPrices(listings, read, () => _disposed);
    if (!_disposed) notifyListeners();
  }
  /// The hall's live tier reads, so a quality listing is priced against its
  /// own tier (set by the publish entry; absent elsewhere).
  MarketQualityTiersStore? qualityTiers;
  void ensureTiers(int itemId) {
    final store = qualityTiers;
    if (store == null || !store.stale(itemId)) {
      return;
    }
    unawaited(
      store.ensure(itemId).whenComplete(() {
        if (!_disposed) notifyListeners();
      }),
    );
  }
  List<MarketRow> rows = [], manifests = [];
  /// SCM item categories for browsing in the publish wizard; [itemCategory] 0 means all.
  List<MarketRow> categories = [];
  int itemCategory = 0;
  bool itemsLoading = false;
  String _itemQuery = '';
  int _itemPage = 1;
  int? total;
  int _page = 1, _searchVersion = 0;
  bool loadingMore = false, _draining = false;
  int _readRevision = 0, _firstPageRead = 0, _firstPageCheck = 0;
  (int, Set<Object?>) _mergedFirstPage = (0, const <Object?>{});
  Iterable<MarketRow> get _loadedListingRows =>
      rows.where((row) => row['pendingCreate'] != true);
  bool get allListingsLoaded => total != null && _loadedListingRows.length >= total!;
  void applyTradeProfile(MarketRow profile, String window) {
    tradeProfile = profile;
    limit = marketNumber(profile['orderLimit'])?.toInt();
    tradeWindow = window;
    notifyListeners();
  }
  bool loading = false, pending = false;
  bool quietBatch = false, batchProcessing = false;
  bool _disposed = false;

  Future<MarketWriteCheck> inspectUncertainWrite([MarketPendingWrite? selected]) async {
    final operation = selected ?? _uncertainWrites.firstOrNull;
    if (operation == null || !_uncertainWrites.contains(operation) ||
        loading || pending || inspectingWrite || _disposed) {
      return MarketWriteCheck.unknown;
    }
    inspectingWrite = true;
    notifyListeners();
    try {
      final op = operation.operation, input = operation.input, before = operation.before;
      final id = operation.target;
      final revision = _mutation, request = ++_firstPageCheck;
      final first = await marketReadFirstListingPage(port);
      if (_disposed || request != _firstPageCheck || !_uncertainWrites.contains(operation)) {
        return MarketWriteCheck.unknown;
      }
      _mergeFirstPage(first, revision, request);
      if (op == 'create') {
        final match = operation.uniqueCreated(
          marketRows(first['rows']), 'id',
          (row) => marketMatchesPublishedListing(row, input) &&
              !_uncertainWrites.any((other) => other != operation &&
                  other.operation == 'create' && marketMatchesPublishedListing(row, other.input)),
        );
        if (match == null) return MarketWriteCheck.unknown;
        _uncertainWrites.remove(operation);
        _excludeConfirmedCreate(match['id']);
        error = errorCode = null;
        return MarketWriteCheck.confirmed;
      }
      if (id == null || op.startsWith('list')) return MarketWriteCheck.unknown;
      final (read, absent) = await marketReadKnownListing(port, id, disposed: () => _disposed, first: first, ownVisibility: true);
      if (_disposed || request != _firstPageCheck || !_uncertainWrites.contains(operation) ||
          (_mutations[id] ?? 0) > revision) {
        return MarketWriteCheck.unknown;
      }
      var result = marketCheckListingWrite(op, input, before, read, absent: absent);
      if (read != null) {
        if (op == 'visibility' && marketMatchesRead(before ?? const {}, marketListingEditFields(op, input))) {
          result = MarketWriteCheck.unknown;
        } else {
          result = marketRequireFreshRejection(result, read, operation);
        }
      }
      if (read != null) {
        final changes = marketPresentFields(read);
        _setRow(id, {...?before, ...?_lookupRow(id), ...changes}, changes: changes);
      }
      if (result == MarketWriteCheck.unknown) return result;
      if (absent) {
        _setRow(id, null);
        onListingsRead?.call(const [], total);
      }
      _uncertainWrites.remove(operation);
      error = result == MarketWriteCheck.rejected ? '操作未生效' : null;
      errorCode = null;
      return result;
    } on Object {
      return MarketWriteCheck.unknown;
    } finally {
      if (!_disposed) {
        inspectingWrite = false;
        notifyListeners();
      }
    }
  }

  void _excludeConfirmedCreate(Object? id) {
    if (marketEntityId(id) case final number?) {
      for (final operation in _uncertainWrites) {
        operation.knownIds.add(number);
      }
    }
  }

  void _mergeFirstPage(MarketRow data, int before, int request) {
    final first = marketRows(data['rows']);
    _mergedFirstPage = (request, first.map((row) => row['id']).toSet());
    final seen = <Object?>{};
    bool retained(MarketRow row) =>
        _mutations[row['id']] == null || _rowChanges[row['id']] != null;
    final incoming = _mergeClaims(first, _mergeRead(first, before)).where(retained).toList();
    rows = [...incoming, ...rows]
        .where((row) => retained(row) && seen.add(row['id'])).toList();
    marketMyOrders.addAll(_loadedListingRows.map((row) => '${row['id']}'));
    total = marketNumber(data['total'])?.toInt() ?? total;
    onListingsRead?.call(incoming, total);
    notifyListeners();
  }
  Future<void> refresh({bool drain = true, ListingReadSection? section}) async {
    if (loading || _disposed) return;
    final source = port;
    final sections = source is MarketplaceListingSections
        ? source as MarketplaceListingSections : null;
    final generation = sections?.generation;
    final round = MarketplaceReadRound();
    final readsListings = sections == null || section == null || section == ListingReadSection.listings;
    loading = true;
    if (readsListings) {
      _readRevision++;
      if (!showingListingReadFailure) error = errorCode = null;
    }
    notifyListeners();
    try {
      final before = _mutation;
      if (readsListings) _firstPageRead = ++_firstPageCheck;
      final request = _firstPageRead;
      if (sections != null) {
        await readListingSections(sections, section, disposed: () => _disposed, round: round,
            applyPage: (result) => _applyListingPage(result, before, request),
            acceptItems: () => _searchVersion == 0);
      } else {
        final result = await round.read(source.read);
        if (_disposed) return;
        _applyListingPage(result, before, request);
        applyListingSupport(result, acceptItems: _searchVersion == 0);
      }
    } on Object catch (e) {
      if (!_disposed) recordListingReadFailure(readsListings ? ListingReadSection.listings : section, e);
    } finally {
      if (!_disposed) {
        loading = false;
        notifyListeners();
      }
    }
    // The drain shares this round's budget; a newer refresh may overtake it.
    if (drain && readsListings && !_disposed && sections?.generation == generation &&
        !hasListingReadFailure) {
      await loadRemaining(round: round);
    }
    round.close();
  }
  void _applyListingPage(MarketRow result, int before, int request) {
    if (request == _firstPageRead) {
      final (mergedRequest, mergedIds) = _mergedFirstPage;
      if (mergedRequest <= request) {
        final first = marketRows(result['rows']);
        _firstListingIds = first.map((row) => row['id']).toSet();
        rows = _mergeClaims(first, _mergeRead(first, before));
        marketMyOrders.addAll(_loadedListingRows.map((row) => row['id'].toString()));
        total = result['total'] as int?;
        _page = 1;
      } else if (!canLoadLaterPages) {
        _firstListingIds = mergedIds;
        rows = rows.where((row) => mergedIds.contains(row['id']) ||
            row['pending'] == true || (_mutations[row['id']] ?? 0) > before).toList();
        _page = 1;
      }
      clearListingPageFailure(firstPage: true);
    }
    manifests = marketRows(result['manifests']);
    _prepared = true;
    unawaited(ensureListingPrices(rows));
  }
  /// Read at most ten pages, even if a filter leaves no scrollable rows.
  Future<void> loadRemaining({MarketplaceReadRound? round}) async {
    if (_draining || loading || _disposed || !canLoadLaterPages) return;
    _draining = true;
    final budget = round ?? MarketplaceReadRound();
    try {
      await marketDrainListingPages(() => !_disposed && !loading && !loadingMore &&
          _page < 10 && total != null && !allListingsLoaded,
          () => _page, () => loadMore(round: budget));
    } finally {
      if (round == null) budget.close();
      _draining = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> loadCategories() async {
    final source = port;
    if (source is! MarketplaceListingLookup || categories.isNotEmpty) return;
    try {
      final found = await (source as MarketplaceListingLookup).categories();
      if (_disposed) return;
      categories = found;
      marketRememberCategories(found);
      notifyListeners();
    } on Object { /* Browsing is optional; search still works. */ }
  }

  Future<void> searchItems(String query, {int? category}) async {
    final source = port;
    if (source is! MarketplaceListingLookup) return;
    if (category != null) {
      itemCategory = category;
      notifyListeners();
    }
    final version = ++_searchVersion;
    _itemQuery = query;
    _itemPage = 1;
    itemsLoading = true;
    notifyListeners();
    try {
      final found = await (source as MarketplaceListingLookup)
          .searchItems(query, category: itemCategory);
      if (_disposed || version != _searchVersion) return;
      items = found;
      itemsMore = found.length >= 20;
    } on Object { /* Preserve current suggestions on a failed search. */ }
    finally {
      if (!_disposed && version == _searchVersion) {
        itemsLoading = false;
        notifyListeners();
      }
    }
  }

  /// Next page of the current item search, appended without duplicates.
  Future<void> searchMoreItems() async {
    final source = port;
    if (source is! MarketplaceListingLookup || !itemsMore || itemsLoading || _disposed) return;
    final version = _searchVersion;
    itemsLoading = true;
    notifyListeners();
    try {
      final found = await (source as MarketplaceListingLookup)
          .searchItems(_itemQuery, category: itemCategory, page: _itemPage + 1);
      if (_disposed || version != _searchVersion) return;
      _itemPage++;
      items = {for (final row in [...items, ...found]) row['id']: row}.values.toList();
      itemsMore = found.length >= 20;
    } on Object { /* Keep what is shown; the next scroll retries. */ }
    finally {
      if (!_disposed && version == _searchVersion) {
        itemsLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore({MarketplaceReadRound? round}) async {
    final source = port;
    if (source is! MarketplaceListingLookup || loading || loadingMore || _disposed ||
        !canLoadLaterPages || _page >= 10 || total == null || allListingsLoaded) {
      return;
    }
    loadingMore = true;
    final budget = round ?? MarketplaceReadRound();
    final revision = _readRevision;
    notifyListeners();
    try {
      final before = _mutation;
      final next = await budget.read(() => (source as MarketplaceListingLookup).nextPage(_page + 1));
      if (_disposed || revision != _readRevision) return;
      final page = marketRows(next['rows']);
      rows = _mergeClaims(page, _mergeRead(
        {for (final row in [...rows, ...page]) row['id']: row}.values.toList(),
        before,
      ));
      marketMyOrders.addAll(_loadedListingRows.map((row) => '${row['id']}'));
      total = next['total'] as int?;
      _page++;
      clearListingPageFailure();
      unawaited(ensureListingPrices(rows));
      notifyListeners();
    } on Object catch (e) {
      if (!_disposed && revision == _readRevision) {
        recordListingReadFailure(ListingReadSection.listings, e, laterPage: true);
      }
    } finally {
      if (round == null) budget.close();
      loadingMore = false;
      if (!_disposed) {
        notifyListeners();
        if (revision != _readRevision) {
          unawaited(Future<void>(() => loadRemaining()));
        }
      }
    }
  }

  Future<bool> write(String operation, MarketRow input, {MarketRow? seed}) async {
    if (pending || _disposed) return false;
    if (pendingWrite(operation, input) != null) {
      error = marketPreviousWritePending;
      errorCode = null;
      notifyListeners();
      return false;
    }
    final id = input['id']?.toString();
    final before = id == null ? seed : _lookupRow(id) ?? seed;
    final attempt = MarketPendingWrite(operation, input, before, target: id,
        knownIds: rows.map((row) => marketEntityId(row['id'])).nonNulls.toSet(),
        completeBaseline: allListingsLoaded);
    pending = true;
    quietBatch = false;
    error = null;
    errorCode = null;
    notifyListeners();
    try {
      return await _writeRow(operation, input, seed);
    } on Object catch (e) {
      if (!_disposed) {
        errorCode = marketplaceFailureCode(e);
        final uncertain = !listingDefiniteRejection(errorCode!);
        if (uncertain) _uncertainWrites.add(attempt);
        error = uncertain ? '结果还在确认中' : '操作未确认，请刷新挂单后核对';
      }
      return false;
    } finally {
      if (!_disposed) {
        pending = false;
        notifyListeners();
      }
    }
  }

  Future<List<MarketRow>> setVisibility(
    List<MarketRow> selected,
    bool visible,
  ) async {
    if (pending || _disposed) return [];
    selected = selected.where((row) => row['pendingCreate'] != true).toList();
    if (selected.isEmpty) return [];
    pending = true;
    batchProcessing = true;
    quietBatch = selected.length > 5;
    notifyListeners();
    final results = <MarketRow>[];
    final affected = <String, int>{};
    String? failureCode;
    // SCM visibility-batch affects a whole side, never use it for arbitrary selection.
    try {
      for (final row in selected) {
        if (_disposed) break;
        final input = <String, Object?>{'id': row['id'], 'visible': visible};
        final id = row['id']?.toString();
        final before = _lookupRow('${row['id']}') ?? row;
        if (pendingWrite('visibility', input) != null) {
          results.add({'name': row['name'], 'success': false, 'state': 'uncertain'});
          continue;
        }
        final attempt = MarketPendingWrite('visibility', input, before, target: id);
        try {
          if (!await _writeRow('visibility', input, row,
              showPending: selected.length <= 5, reconcile: false)) {
            break;
          }
          if (id != null && _mutations[id] != null) affected[id] = _mutations[id]!;
          results.add({'name': row['name'], 'success': true, 'state': 'ok'});
        } on Object catch (e) {
          errorCode = marketplaceFailureCode(e);
          failureCode = errorCode;
          final definite = listingDefiniteRejection(errorCode!);
          // Each row says what happened to it: refused, unconfirmed, or never
          // sent after an unconfirmed one (CX-HALL-FIX2-REVIEW P2).
          results.add({'name': row['name'], 'success': false,
              'state': definite ? 'rejected' : 'uncertain', 'code': errorCode});
          if (!definite) {
            _uncertainWrites.add(attempt);
            error = '结果还在确认中';
            for (final unattempted in selected.skip(results.length)) {
              results.add({'name': unattempted['name'], 'success': false,
                  'state': 'skipped'});
            }
            break;
          }
        }
      }
       if (!_disposed && failureCode != null) {
        errorCode = failureCode;
        error = writeUncertain ? '结果还在确认中' : '操作未确认，请刷新挂单后核对';
      }
    } finally {
      if (!_disposed) {
        batchProcessing = pending = false;
        notifyListeners();
      }
    }
    if (!_disposed && affected.isNotEmpty) unawaited(_reconcileBatch(affected));
    if (!_disposed && quietBatch) {
      final binding = marketplaceAppBinding();
      if (binding == null) {
        quietBatch = false;
      } else {
        binding.addPostFrameCallback((_) {
          if (!_disposed) quietBatch = false;
        });
      }
    }
    return results;
  }

  MarketRow? _lookupRow(String id) =>
      rows.where((row) => row['id']?.toString() == id).firstOrNull ?? findRow?.call(id);

  void Function(MarketRow) listingSignalReceiver() {
    final request = _firstPageCheck, before = _mutation;
    return (data) {
      if (_disposed || request != _firstPageCheck) return;
      final first = marketRows(data['rows']);
      total = marketNumber(data['total'])?.toInt() ?? total;
      final incoming = _mergeClaims(first, _mergeRead(first, before));
      rows = marketReplaceFirstPage(rows, incoming, _firstListingIds, total, first.length)
          .where((row) => !_rowChanges.containsKey(row['id']) || _rowChanges[row['id']] != null)
          .toList();
      _firstListingIds = first.map((row) => row['id']).toSet();
      notifyListeners();
    };
  }

  // Full hall reads already own their merged rows and totals.
  void claimOwnListingRead(List<MarketRow> read, List<MarketRow> merged) {
    final claims = _claimRows(read, merged);
    if (claims.isEmpty) return;
    for (final row in claims) {
      rows = marketMergeRow(rows, 'id', row['id']!, row, insert: true);
    }
    notifyListeners();
  }

  List<MarketRow> _mergeClaims(List<MarketRow> read, List<MarketRow> merged) {
    final claimed = _claimRows(read, merged);
    if (claimed.isEmpty) return merged;
    final replacements = {for (final row in claimed) row['id']: row};
    final temporaryIds = claimed.map((row) => row['replaces']).nonNulls.toSet();
    return [
      for (final row in merged)
        if (!temporaryIds.contains(row['id'])) replacements[row['id']] ?? row,
    ];
  }

  List<MarketRow> _claimRows(List<MarketRow> read, List<MarketRow> merged) {
    if (!_claims.pending) return const [];
    final claimed = <MarketRow>[];
    final byNumber = {for (final row in merged) row['id']: row};
    for (final (id, temporaryId) in _claims.takeMatches(read, (id, listingId) =>
        marketScmListingId(byNumber[id]?['scmListingId']) == listingId &&
        (!_rowChanges.containsKey(id) || _rowChanges[id] != null))) {
      final row = {
        ...byNumber[id]!,
        'orderNumber': id,
        'claimedPublish': true,
        'replaces': ?temporaryId,
      };
      _excludeConfirmedCreate(id);
      if (temporaryId != null) {
        _mutations[temporaryId] = ++_mutation;
        _rowChanges[temporaryId] = null;
        rows = marketMergeRow(rows, 'id', temporaryId, null);
        onRow?.call(temporaryId, null, add: false, settled: false, changes: const {});
      }
      marketMyOrders.add(id);
      final hall = findRow?.call(id);
      onRow?.call(id, hall == null ? row : {
        ...hall, 'orderNumber': id, 'claimedPublish': true, 'replaces': ?temporaryId,
      }, add: true, settled: false, changes: const {});
      claimed.add(row);
    }
    return claimed;
  }

  List<MarketRow> _mergeRead(List<MarketRow> result, int before) {
    result = [
      for (final patch in result)
        if (patch['id'] case final String id)
          _mergeListingSnapshot(id, patch, before)
        else
          patch,
    ];
    for (final entry in _mutations.entries) {
      if (entry.value > before ||
          _rowChanges[entry.key]?['pending'] == true &&
              (_rowChanges[entry.key]?['syncing'] != true ||
                  !result.any((row) => row['id'] == entry.key))) {
        result = marketMergeRow(result, 'id', entry.key, _rowChanges[entry.key],
            insert: true);
      }
    }
    return result;
  }

  MarketRow _mergeListingSnapshot(String id, MarketRow read, int before) {
    final local = _lookupRow(id);
    final row = {
      ...?local,
      ...marketPresentFields(read),
      if (local?['syncing'] == true && (_mutations[id] ?? 0) <= before) ...{
        'pending': false, 'syncing': false,
      },
    };
    if (local?['syncing'] == true && row['syncing'] == false) {
      _mutations[id] = ++_mutation;
      _rowChanges[id] = row;
      onRow?.call(id, row, add: true, settled: true, changes: marketPresentFields(read));
    }
    return row;
  }

  void _setRow(String id, MarketRow? row,
      {bool add = false, bool settled = true, MarketRow changes = const {}}) {
    _mutations[id] = ++_mutation;
    _rowChanges[id] = row;
    rows = marketMergeRow(rows, 'id', id, row, insert: add);
    if (settled || row?['syncing'] == true) {
      if (row == null) {
        marketMyOrders.remove(id);
      } else {
        marketMyOrders.add(id);
      }
    }
    onRow?.call(id, row, add: add, settled: settled, changes: changes);
    notifyListeners();
  }

  Future<bool> _writeRow(String operation, MarketRow input, MarketRow? seed,
      {bool showPending = true, bool reconcile = true}) =>
      AutomaticUpdateGuard.instance.write(false, () => _writeRowCore(operation, input, seed,
          showPending: showPending, reconcile: reconcile));

  Future<bool> _writeRowCore(String operation, MarketRow input, MarketRow? seed,
      {bool showPending = true, bool reconcile = true}) async {
    final source = port;
    final create = operation == 'create';
    final checklist = operation.startsWith('list');
    final target = input['id']?.toString();
    final before = target == null ? null : _lookupRow(target) ?? seed;
    final optimistic = create ? seed : before == null ? null : {
      ...before, ...marketListingEditFields(operation, input),
    };
    final pendingId = create ? 'pending-listing-${++_createSequence}' : target;
    if (create) _unnumberedPublish = false;
    if (!checklist && showPending && pendingId != null && optimistic != null) {
      _setRow(pendingId, {
        ...optimistic, 'id': pendingId, 'pending': true, if (create) 'pendingCreate': true,
      },
          add: create, settled: false);
    }
    MarketRow receipt;
    try {
      if (source is MarketplaceListingResults) {
        receipt = await (source as MarketplaceListingResults).writeResult(operation, input);
      } else {
        await source.write(operation, input);
        receipt = const {};
      }
    } on Object {
      if (!_disposed && showPending && pendingId != null && optimistic != null && !checklist) {
        _setRow(pendingId, create ? null : {...before!, 'pending': false}, settled: false);
      }
      rethrow;
    }
    if (_disposed) return false;
    onReceipt?.call(receipt);
    final raw = receipt['result'];
    final projected = raw is Map && raw['row'] is Map
        ? Map<String, Object?>.from(raw['row'] as Map) : null;
    final id = create ? (raw is Map ? raw['orderNumber'] : raw is String ? raw : null)?.toString() : target;
    final listingId = create && id == null && raw is Map
        ? marketScmListingId(raw['scmListingId']) : null;
    if (create) {
      _excludeConfirmedCreate(id);
      if (seed != null && listingId == null) {
        _setRow(pendingId!, null, settled: false);
      }
    }
    if (checklist) {
      unawaited(_reconcileManifest());
    } else if (operation == 'delete' && id != null) {
      _setRow(id, null);
      if (total != null) total = (total! - 1).clamp(0, 1 << 31);
    } else if (id != null) {
      final syncing = create && !(raw is Map && raw['complete'] == true);
      final changes = {...marketListingEditFields(operation, input), ...marketPresentFields(projected ?? const {})};
      final row = {
        ...?optimistic, ...?_lookupRow(id), ...changes,
        'id': id, 'pending': syncing, 'syncing': syncing,
        if (create && seed != null) 'replaces': pendingId,
      };
      if (create && total != null && _lookupRow(id) == null) total = total! + 1;
      _setRow(id, row, add: create, settled: !syncing, changes: changes);
      if (reconcile) {
        unawaited(_reconcileListing(id, _mutations[id]!, ownVisibility: !create,
            expectedVisibility: input['visible'] as bool?));
      }
    } else if (create) {
      if (listingId == null) {
        _unnumberedPublish = true;
        unawaited(refreshPublishedListings(retryIds: false));
      } else {
        if (!_claims.add(listingId, seed == null ? null : pendingId, _refreshClaimPage) &&
            seed != null) {
          _setRow(pendingId!, null, settled: false);
        }
        unawaited(_refreshClaimPage(immediate: true));
      }
    }
    return true;
  }

  Future<void> _refreshClaimPage({bool immediate = false}) async {
    if (_disposed || (!immediate && _claimPage != null)) return;
    final read = _claimPage = refreshPublishedListings(retryIds: false);
    await read;
    if (identical(_claimPage, read)) _claimPage = null;
  }

  Future<void> refreshPublishedListings({bool retryIds = true}) async {
    if (retryIds) {
      for (final row in rows.where((row) => row['syncing'] == true).toList()) {
        final id = row['id'];
        final mutation = _mutations[id];
        if (id is String && mutation != null) {
          unawaited(_reconcileListing(id, mutation, ownVisibility: false));
        }
      }
    }
    final before = _mutation, request = ++_firstPageCheck;
    try {
      final data = await marketReadFirstListingPage(port);
      if (!_disposed && request == _firstPageCheck) _mergeFirstPage(data, before, request);
    } on Object {
      // A confirmed publish without an ID remains visible as a sync notice.
    }
  }

  Future<void> _reconcileBatch(Map<String, int> affected) async {
    for (final entry in affected.entries) {
      if (_disposed) return;
      if (_mutations[entry.key] != entry.value) continue;
      await _reconcileListing(entry.key, entry.value, ownVisibility: true,
          expectedVisibility: _lookupRow(entry.key)?['visible'] as bool?);
    }
  }

  Future<void> _reconcileListing(String id, int mutation,
      {required bool ownVisibility, bool? expectedVisibility}) async {
    try {
      final (row, _) = await marketReadKnownListing(port, id, disposed: () => _disposed, ownVisibility: ownVisibility);
      if (_disposed || _mutations[id] != mutation || row == null ||
          expectedVisibility != null && row['visible'] != null &&
              row['visible'] != expectedVisibility) {
        return;
      }
      final local = _lookupRow(id);
      final changes = marketPresentFields(row);
      _setRow(id, {...?local, ...changes, 'pending': false, 'syncing': false},
          add: local?['syncing'] == true, changes: changes);
    } on Object {
      // Keep the confirmed local result while a targeted read is unavailable.
    }
  }

  Future<void> _reconcileManifest() async {
    try {
      final data = await marketReadFirstListingPage(port);
      if (_disposed) return;
      manifests = marketRows(data['manifests']);
      notifyListeners();
    } on Object {
      // Keep the existing checklist snapshot.
    }
  }

  @override
  void dispose() {
    _releaseUpdateGuard();
    _disposed = true;
    _claims.dispose();
    super.dispose();
  }
}

bool listingDefiniteRejection(String code) => const {
  ...marketplacePreflightFailures,
  'marketplace.sign_in_required', 'marketplace.forbidden', 'marketplace.busy',
  'marketplace.account_unbound', 'marketplace.trade_time_required',
  'marketplace.contact_required', 'marketplace.account_abnormal', 'marketplace.account_banned',
  'marketplace.listing_limit', 'marketplace.listing_same_item_limit',
  'marketplace.listing_manifest_limit', 'marketplace.listing_item_invalid',
  'marketplace.listing_invalid', 'marketplace.listing_has_ongoing',
  'marketplace.listing_cannot_publish', 'marketplace.listing_quantity_below_ongoing',
  'marketplace.checklist_invalid', 'marketplace.template_limit', 'marketplace.template_system',
  'marketplace.not_owner', 'marketplace.listing_rejected',
  'marketplace.trade_rejected', ...marketQualityRejections,
}.contains(code);

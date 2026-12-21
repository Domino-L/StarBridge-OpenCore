import 'dart:async';
import '../../app/runtime/automatic_update_guard.dart';
import 'package:flutter/widgets.dart';
import 'marketplace_port.dart';
import 'marketplace_realtime_batch.dart';
import 'marketplace_recovery.dart';
import 'marketplace_trade_snapshots.dart';
import 'marketplace_server_versions.dart';
import 'marketplace_row_changes.dart';
import 'marketplace_trade_reconciliation.dart';
import 'marketplace_pending_write.dart';
import 'marketplace_trade_write_policy.dart';
import 'marketplace_trades_ongoing.dart';
import 'marketplace_read_round.dart';
import 'marketplace_trades_pages.dart';
export 'marketplace_trade_write_policy.dart';
export 'marketplace_trade_reconciliation.dart' show tradeItemsTotal;
export 'marketplace_trade_snapshots.dart' show marketplaceAppBinding;
/// Only server-confirmed snapshots enter rows/detail. Requests from old accounts are discarded.
class MarketplaceTradesController extends ChangeNotifier
    with WidgetsBindingObserver, MarketplaceTradeSnapshots {
  MarketplaceTradesController(this.port, {this.language});
  final String Function()? language;
  static const reconciliationInterval = Duration(seconds: 60);
  bool _visible = false, _foreground = true;
  MarketRow? _firstPage;
  final _ownCreates = <String, MarketRow>{};
  final _uncertainWrites = <MarketPendingWrite>[];
  Iterable<MarketPendingWrite> get pendingCreates =>
      _uncertainWrites.where((write) => write.operation == 'create');
  MarketPendingWrite? pendingCreate(MarketRow args, Object? price) =>
      _uncertainWrites.where((write) => write.matches('create', args, price: price)).firstOrNull;
  MarketPendingWrite? pendingTrade(String? number, [String? operation]) => number == null ? null :
      _uncertainWrites.where((write) => write.target == number &&
          (operation == null || write.operation == operation)).firstOrNull;

  void abandonUncertainWrite(MarketPendingWrite write) {
    if (_disposed || !_uncertainWrites.remove(write)) return;
    writeError = error = marketAbandonedWriteWarning;
    writeErrorCode = errorCode = null;
    notifyListeners();
  }
  bool inspectingWrite = false;
  int _writeSerial = 0, _listSnapshot = 0;
  bool _missedRevision = false;
  final _tradeEdits = <String, int>{};
  final _tradePatches = <String, MarketRow>{};
  MarketRow? provisionalTrade;
  String? pendingNumber;
  bool get _shouldCheck => _foreground && (_visible || todo.isNotEmpty || _awaitingRead.isNotEmpty);

  WidgetsBinding? _lifecycle;
  void attachLifecycle(WidgetsBinding binding) {
    if (identical(_lifecycle, binding)) return;
    _lifecycle?.removeObserver(this);
    _lifecycle = binding;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  void setVisible(bool value) {
    attachLifecycle(WidgetsBinding.instance);
    _visible = value;
    _ensureTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _drainInvalidation();
    _ensureTimer();
    if (_foreground && _shouldCheck && _started) unawaited(checkUpdates());
  }

  void _patchPollBaseline(String number, MarketRow patch) {
    if (_ownCreates[number] case final created?) _ownCreates[number] = {...created, ...patch};
    _firstPage = marketPatchTradePage(_firstPage, number, patch);
  }

  void acknowledgeWrite(MarketRow result) {
    final next = marketNumber(result['revision'])?.toInt();
    if (next == null || next <= _revision) return;
    final previous = marketNumber(result['previousRevision'])?.toInt();
    if (_revision >= 0 && _revision != previous) _missedRevision = true;
    _revision = next;
  }
  final MarketplacePort port;
  String? error, errorCode, writeError, writeErrorCode;
  bool get writeUncertain => _uncertainWrites.isNotEmpty;
  String get diagnostic =>
      'StarBridge marketplace; code=${errorCode == "marketplace.forbidden" || writeErrorCode == "marketplace.forbidden" ? "403" : "unavailable"}; utc=${DateTime.now().toUtc().toIso8601String()}';
  void readFailure(Object e) {
    errorCode = e is MarketplaceTradeError ? e.code : 'marketplace.read_failed';
    error = tradeError(e);
    if (marketTradeAuthorizationFailure(e)) _blockAutomaticReads(errorCode!);
  }

  String? _pollBlock;
  int _pollGeneration = 0;
  void _blockAutomaticReads(String reason) {
    _pollBlock = reason;
    ongoingComplete = false;
    _pollGeneration++;
    _timer?.cancel();
    _timer = null;
    _checking = false;
  }

  bool _pollIsCurrent(int epoch, int generation) =>
      _readIsCurrent(epoch, generation) && _pollBlock == null;
  bool _readIsCurrent(int epoch, int generation) =>
      !_disposed && epoch == _epoch && generation == _pollGeneration;
  void _clearPollBlock() {
    _pollBlock = null;
    _revision = -1;
    _firstPage = null;
  }

  void _ensureTimer() {
    if (!_shouldCheck || _liveReady) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (!_started || _disposed || _pollBlock != null || _timer != null) return;
    _timer = Timer.periodic(
      reconciliationInterval,
      (_) => unawaited(checkUpdates()),
    );
  }

  Future<bool> inspectUncertainWrite([String? number]) =>
      inspectPendingWrite(number == null ? _uncertainWrites.firstOrNull : pendingTrade(number));

  Future<bool> inspectPendingWrite(MarketPendingWrite? operation) async {
    if (operation == null || !_uncertainWrites.contains(operation) ||
        pending || inspectingWrite || _disposed) {
      return false;
    }
    final op = operation.operation, args = operation.input, before = operation.before;
    final target = operation.target;
    final epoch = _epoch, serial = _writeSerial;
    inspectingWrite = true;
    notifyListeners();
    try {
      if (target == null) {
        final first = await request('list', {'page': 1});
        if (_disposed || epoch != _epoch || serial != _writeSerial ||
            !_uncertainWrites.contains(operation)) {
          return false;
        }
        final fresh = marketRows(first['rows']);
        for (final row in fresh.reversed) {
          final id = row['transactionNumber'];
          if (id is String && _acceptTradeRead(row, serial)) {
            _applyTrade(id, marketPresentFields(row), insert: true);
          }
        }
        total = marketNumber(first['total'])?.toInt() ?? total;
        if (op != 'create') return false;
        final found = marketFindCreatedTrade(fresh, operation, pendingCreates);
        if (found == null) return false;
        _uncertainWrites.remove(operation);
        _excludeConfirmedCreate(found['transactionNumber'] as String);
        errorCode = writeErrorCode = null;
        error = writeError = null;
        return true;
      }
      final read = op == 'report' ? await request('list', {'page': 1}) :
          await request('detail', {'transactionNumber': target});
      if (_disposed || epoch != _epoch || serial != _writeSerial ||
          !_uncertainWrites.contains(operation)) {
        return false;
      }
      final row = op == 'report' ? marketRows(read['rows'])
          .where((row) => row['transactionNumber'] == target).firstOrNull : read;
      if (row == null || row['transactionNumber'] != target) return false;
      final outcome = marketRequireFreshRejection(
          marketCheckTradeWrite(op, args, before, row), row, operation);
      if (!_acceptTradeRead(row, serial)) return false;
      _applyTrade(target, op == 'report' ? marketPresentFields(row) : _mergeDetail(marketPresentFields(row)));
      if (outcome == MarketWriteCheck.unknown) return false;
      _patchPollBaseline(target, row);
      _uncertainWrites.remove(operation);
      errorCode = writeErrorCode = null;
      error = writeError = outcome == MarketWriteCheck.rejected ? '操作未生效' : null;
      return outcome == MarketWriteCheck.confirmed;
    } on Object catch (e) {
      if (!_disposed && epoch == _epoch) readFailure(e);
      return false;
    } finally {
      if (!_disposed && epoch == _epoch) {
        inspectingWrite = false;
        notifyListeners();
      }
    }
  }

  void _excludeConfirmedCreate(String number) {
    for (final write in pendingCreates) {
      write.knownIds.add(number);
    }
  }

  bool loading = false, pending = false;
  int _epoch = 0, _page = 0, _revision = -1, notices = 0;
  bool _disposed = false, _checking = false, _started = false;
  Timer? _timer;
  StreamSubscription<void>? _changes;
  bool _refreshQueued = false, _liveReady = false;
  int _connection = 0, _healthVersion = 0;
  final _tradeVersions = MarketServerVersions();
  final _liveEdits = <String, int>{};
  int _targetedReadRevision = 0;
  final _awaitingRead = <String, int>{};
  final _readingTrades = <String>{};

  bool _acceptTradeRead(MarketRow row, int serial) {
    final id = row['transactionNumber'];
    if (id is! String) return false;
    if ((_tradeEdits[id] ?? 0) > serial &&
        (!_liveEdits.containsKey(id) || marketRowVersion(row) == null)) {
      return false;
    }
    if (!_tradeVersions.read(id, row)) return false;
    if (_liveEdits.remove(id) case final push? when _tradeEdits[id] == push) {
      _tradeEdits.remove(id);
      _tradePatches.remove(id);
    }
    return true;
  }
  MarketRow _versionedTradeRead(MarketRow row, int serial) =>
      _acceptTradeRead(row, serial) ? row :
      (row['transactionNumber'] is String ? tradeSnapshot(row['transactionNumber'] as String) : null) ?? row;

  late final _live = MarketplaceRealtimeBatch(port, _receiveLive, prepare: (row) =>
      row['kind'] == 'trade' || row['kind'] == 'tradeHealth' ? row : null);
  bool quietLiveBatch = false;
  void _invalidateTrades() {
    if (_disposed || !_started || _pollBlock != null) return;
    _refreshQueued = true;
    _drainInvalidation();
  }

  void _drainInvalidation() {
    if (!_refreshQueued ||
        _checking ||
        loading ||
        pending ||
        _disposed ||
        !_started ||
        !_foreground ||
        _pollBlock != null) {
      return;
    }
    _refreshQueued = false;
    unawaited(checkUpdates(force: true));
  }
  int _detailRequest = 0;
  bool get supported => port is MarketplaceTradePort;
  Future<MarketRow> request(String op, [MarketRow args = const {}]) => supported
      // Only reads carry the UI language (TR10); writes keep their exact payload.
      ? (port as MarketplaceTradePort).trade(op, {
          ...args,
          if (op == 'list' || op == 'detail') 'language': language?.call() ?? 'CN',
        })
      : Future.error(const MarketplaceTradeError('marketplace.unavailable'));
  Future<void> start() async {
    if (_started || !supported || _disposed) return;
    _started = true;
    if (marketplaceAppBinding() case final binding?) attachLifecycle(binding);
    if (port case final MarketplaceTradeEvents events) {
      _changes ??= events.tradeChanges.listen((_) { if (!_liveReady) _invalidateTrades(); });
    }
    _live.start();
    final epoch = _epoch;
    unawaited(recheckHallConnection());
    await refresh();
    if (_disposed || !_started || epoch != _epoch) return;
    _ensureTimer();
    _drainInvalidation();
  }
  Future<void> recheckHallConnection() async {
    if (!_started || _disposed || port is! MarketplaceRealtimeEvents) return;
    _connection = 0;
    _liveReady = false;
    _ensureTimer();
    final epoch = _epoch, health = ++_healthVersion;
    try {
      final row = await request('revision');
      if (epoch == _epoch && health == _healthVersion && row['hallConnection'] is int) {
        _receiveLive([{'kind': 'tradeHealth', 'connection': row['hallConnection']}]);
      }
    } on Object {
      // A failed probe leaves polling enabled.
    }
  }

  Future<void> checkUpdates({bool force = false}) async {
    if (_checking ||
        loading ||
        _disposed ||
        pending ||
        _pollBlock != null ||
        !_foreground ||
        !force && (!_shouldCheck || _liveReady)) {
      return;
    }
    _checking = true;
    final epoch = _epoch, generation = _pollGeneration, serial = _writeSerial;
    try {
      if (_connection > 0) {
        final connection = _connection, health = _healthVersion;
        bool current() => _pollIsCurrent(epoch, generation) && !pending &&
            connection == _connection && health == _healthVersion;
        final first = await request('list', {'page': 1});
        if (!current()) return;
        _listSnapshot++;
        final missing = {..._awaitingRead.keys, ...marketActiveTradeIds([...rows, ...ongoing])};
        for (final row in marketRows(first['rows']).reversed) {
          final number = row['transactionNumber'];
          if (number is String && _acceptTradeRead(row, serial)) {
            _applyTrade(number, marketPresentFields(row), insert: true);
            missing.remove(number);
            _awaitingRead.remove(number);
          }
        }
        _firstPage = first;
        total = marketNumber(first['total'])?.toInt();
        listLoaded = true;
        listFailed = false;
        if (detail?['transactionNumber'] case final String number) missing.add(number);
        for (final id in missing) { _awaitingRead.putIfAbsent(id, () => 0); }
        for (final number in missing) {
          if (!current()) return;
          await _readLiveTrade(number, epoch, generation);
        }
        if (detail?['transactionNumber'] case final String id when !missing.contains(id)) {
          _awaitingRead[id] = ++_targetedReadRevision;
        }
        if (!current()) return;
        _liveReady = _awaitingRead.isEmpty;
        _ensureTimer();
        notifyListeners();
        return;
      }
      // Host revision is local. A remote first-page snapshot also catches
      // lost SCM pushes; an unchanged snapshot never rereads loaded pages/detail.
      for (final number in _awaitingRead.keys.toList()) {
        if (!_pollIsCurrent(epoch, generation) || pending) return;
        await _readLiveTrade(number, epoch, generation);
      }
      MarketRow? first;
      var changed = false;
      if (!force) {
        bool current() => _pollIsCurrent(epoch, generation) && _shouldCheck &&
            !pending && serial == _writeSerial;
        final r = await request('revision');
        if (!current()) return;
        final revision = r['revision'] as int;
        first = await request('list', {'page': 1});
        if (!current()) return;
        changed = _missedRevision || (_revision >= 0 && _revision != revision) ||
            marketTradePageChanged(_firstPage, first, _ownCreates);
        _revision = revision;
        _firstPage = first;
        _missedRevision = false;
        _ownCreates.clear();
      }
      if (force || changed) {
        if (changed) notices++;
        await _refresh(automatic: true, firstPage: first, firstPageSerial: serial);
        if (!_pollIsCurrent(epoch, generation) || !_foreground) return;
        final number = detail?['transactionNumber'];
        if (number is String) await open(number);
        if (!_pollIsCurrent(epoch, generation)) return;
      }
      // Unchanged list: no extra status=1 pages (B1 review P2); the ongoing
      // read runs only with a real list refresh.
    } on Object catch (e) {
      if (_pollIsCurrent(epoch, generation) && marketTradeAuthorizationFailure(e)) {
        // The list can no longer be refreshed (CX-HALL-FIX2-REVIEW P2).
        listFailed = true;
        readFailure(e);
        notifyListeners();
      }
      // Other revision failures retain the last confirmed data.
    } finally {
      if (epoch == _epoch && generation == _pollGeneration) _checking = false;
      _drainInvalidation();
    }
  }

  Future<void> refresh({bool more = false}) => _refresh(more: more);
  Future<void> retryOngoing() => _refresh(ongoingOnly: true);
  Future<void> _readOngoing(int epoch, int generation, {bool probe = false, MarketplaceReadRound? round}) {
    final serial = _writeSerial;
    return readOngoingTradeSnapshot((op, args) => round == null ? request(op, args) : round.read(() => request(op, args)),
        () => _readIsCurrent(epoch, generation),
        (row) => _versionedTradeRead(row, serial), probe: probe, onFailure: readFailure);
  }
  Future<void> _retryOngoing(int epoch, int generation, int serial, bool authorizationProbe, MarketplaceReadRound round) async {
    await _readOngoing(epoch, generation, probe: authorizationProbe, round: round);
    if (!_readIsCurrent(epoch, generation)) return;
    ongoing = marketMergeTradeRead(_tradeEdits, _tradePatches, ongoing, serial, activeOnly: true);
    if (!ongoingFailed && !listFailed) error = errorCode = null;
    if (authorizationProbe && !ongoingFailed && !listFailed) {
      _clearPollBlock();
      error = errorCode = null;
      ongoingFailed = !ongoingComplete;
      _ensureTimer();
    }
  }
  void _receiveLive(List<MarketRow> changes) {
    if (_disposed || !_started) return;
    quietLiveBatch = changes.length > 5;
    for (final push in changes) {
      if (push case {'kind': 'tradeHealth', 'connection': final int connection}) {
        _healthVersion++;
        if (_connection == connection) continue;
        _connection = connection;
        _liveReady = false;
        _ensureTimer();
        if (connection > 0) _invalidateTrades();
      } else if (marketLiveTradePatch(push) case (final number, final row)) {
        final version = marketServerVersion(push['timestamp']);
        switch (_tradeVersions.classify(number, version, known: tradeSnapshot(number) != null)) {
          case MarketPushOrder.ignore: continue;
          case MarketPushOrder.read:
            _awaitingRead[number] = ++_targetedReadRevision;
            _liveReady = false;
            _ensureTimer();
            unawaited(_readLiveTrade(number, _epoch, _pollGeneration));
            continue;
          case MarketPushOrder.apply:
            if (marketTradeWouldRegress(row, tradeSnapshot(number))) continue;
            _tradeVersions.pushed(number, version!);
        }
        final serial = ++_writeSerial;
        final current = tradeSnapshot(number);
        final insert = push['change'] == 'created';
        if (insert && current == null && total != null) total = total! + 1;
        _liveEdits[number] = _tradeEdits[number] = serial;
        _tradePatches[number] = {...?_tradePatches[number], ...row};
        _applyTrade(number, row, insert: insert);
        _patchPollBaseline(number, row);
        if (current == null && !insert) {
          _awaitingRead[number] = ++_targetedReadRevision;
          _liveReady = false;
          _ensureTimer();
          unawaited(_readLiveTrade(number, _epoch, _pollGeneration));
        }
      }
    }
    notifyListeners();
  }
  Future<void> _readLiveTrade(String id, int epoch, int generation) async {
    if (!_readingTrades.add(id)) return;
    final serial = _writeSerial, targeted = _awaitingRead[id];
    try {
      final next = await request('detail', {'transactionNumber': id});
      if (!_pollIsCurrent(epoch, generation) || pending || next['transactionNumber'] != id ||
          next['transactionStatus'] is! num || !_acceptTradeRead(next, serial)) {
        return;
      }
      _applyTrade(id, marketCompleteTradeRead(next, tradeSnapshot(id)), insert: true);
      if (_awaitingRead[id] == targeted) _awaitingRead.remove(id);
      notifyListeners();
    } on Object {
      // Keep this number pending for the next fallback pass.
    } finally {
      if (epoch == _epoch) _readingTrades.remove(id);
    }
  }
  Future<void> _refresh({
    bool more = false,
    bool automatic = false,
    bool ongoingOnly = false,
    MarketRow? firstPage, int? firstPageSerial,
  }) async {
    if (loading ||
        _disposed ||
        !supported ||
        more && ended ||
        _pollBlock != null && (automatic || more)) {
      return;
    }
    final epoch = _epoch, generation = _pollGeneration, serial = firstPageSerial ?? _writeSerial;
    final authorizationProbe = _pollBlock != null;
    final round = MarketplaceReadRound();
    loading = true;
    if (!ongoingOnly) error = null;
    notifyListeners();
    try {
      if (ongoingOnly) {
        await _retryOngoing(epoch, generation, serial, authorizationProbe, round);
        return;
      }
      more = more && !listFailed;
      final nextPage = more ? _page + 1 : 1;
      // A manual retry of an authorization denial probes one page only.
      // Further pages remain explicit pagination after authorization succeeds.
      final lastPage = authorizationProbe
          ? 1
          : more
          ? nextPage
          : (_page < 1 ? 1 : _page);
      final cached = rows;
      _page = lastPage; // Preserve the requested range even when a later page fails.
      await marketReadTradePages((page) async {
        final result = page == 1 && firstPage != null ? firstPage
            : await round.read(() => request('list', {'page': page}));
        if (_readIsCurrent(epoch, generation) && page == 1) _firstPage = result;
        return result;
      }, () => _readIsCurrent(epoch, generation) && (!automatic || _foreground),
      (next, count, page, exhausted, complete) {
        rows = marketMergeTradeRead(_tradeEdits, _tradePatches,
            marketTradePageRows(cached, next.map((row) => _versionedTradeRead(row, serial)).toList(), more, complete), serial);
        total = count;
        listFailed = !complete;
        verifiedTradeNumbers = complete ? null : {for (final row in next) row['transactionNumber']};
        if (!complete) readFailure(const MarketplaceTradeError('marketplace.partial_read'));
        if (complete) _page = page;
        ended = exhausted;
        listLoaded = true;
        notifyListeners();
      }, first: nextPage, last: lastPage, retained: more ? rows.length : 0);
      if (!_readIsCurrent(epoch, generation) || automatic && !_foreground) return;
      listFailed = false;
      error = errorCode = null;
      Object? ongoingError;
      if (!more && !authorizationProbe) {
        try {
          await _readOngoing(epoch, generation, round: round);
        } on Object catch (e) {
          ongoingError = e;
        }
      }
      if (!_readIsCurrent(epoch, generation)) return;
      _listSnapshot++;
      if (!more && serial == _writeSerial) _ownCreates.clear();
      ongoing = marketMergeTradeRead(_tradeEdits, _tradePatches, ongoing, serial, activeOnly: true);
      listFailed = false;
      listLoaded = true;
      if (authorizationProbe) _clearPollBlock();
      if (ongoingError != null) {
        ongoingFailed = true;
        readFailure(ongoingError);
      }
      _ensureTimer();
    } on Object catch (e) {
      if (_readIsCurrent(epoch, generation)) {
        if (ongoingOnly) {
          ongoingFailed = true;
        } else {
          listFailed = true;
        }
        readFailure(e);
      }
    } finally {
      round.close();
      if (!_disposed && epoch == _epoch) {
        loading = false;
        notifyListeners();
        _drainInvalidation();
      }
    }
  }

  String? pendingRef;
  void requestOpen(String ref) {
    pendingRef = ref;
    notifyListeners();
  }
  String? takePendingRef() {
    final ref = pendingRef;
    pendingRef = null;
    return ref;
  }

  /// Resolves an opaque trade reminder in the current account.
  Future<MarketRow?> openRef(String ref) => _openTrade({'transactionRef': ref});

  MarketRow _mergeDetail(MarketRow next) {
    final number = next['transactionNumber'];
    final previous = ongoing.where((r) => r['transactionNumber'] == number).firstOrNull ??
        rows.where((r) => r['transactionNumber'] == number).firstOrNull;
    return marketTradeDetailSnapshot(next, previous, detail, _tradePatches[number]);
  }
  Future<void> open(String number) async {
    await _openTrade({'transactionNumber': number});
  }

  Future<MarketRow?> _openTrade(MarketRow input) async {
    final epoch = _epoch, generation = _pollGeneration;
    final requestId = ++_detailRequest, serial = _writeSerial;
    bool current() => _readIsCurrent(epoch, generation) && requestId == _detailRequest;
    try {
      final next = await request('detail', input);
      if (!current() || !_acceptTradeRead(next, serial)) return null;
      detail = _mergeDetail(next);
      error = errorCode = null;
      notifyListeners();
      return detail;
    } on Object catch (e) {
      if (current()) {
        readFailure(e);
        notifyListeners();
      }
      return null;
    }
  }

  Future<String?> submit(String op, MarketRow args, {MarketRow seed = const {}}) =>
      AutomaticUpdateGuard.instance.write<String?>(null, () => _submit(op, args, seed: seed));

  Future<String?> _submit(String op, MarketRow args, {MarketRow seed = const {}}) async {
    if (pending || _disposed) return null;
    final price = op == 'create' ? seed['amount'] : null;
    if (_uncertainWrites.any((write) => write.matches(op, args, price: price))) {
      writeError = error = marketPreviousWritePending;
      writeErrorCode = errorCode = null;
      notifyListeners();
      return null;
    }
    final epoch = _epoch, generation = _pollGeneration;
    final target = args['transactionNumber'] as String?;
    final original = target == null ? seed : tradeSnapshot(target) ?? seed;
    final attempt = marketStartTradeWrite(op, args, original, target, price,
        [...rows, ...ongoing], complete: listLoaded && ended);
    _writeSerial++;
    pending = true;
    pendingNumber = args['transactionNumber'] as String?;
    if (op == 'create' && seed.isNotEmpty) {
      provisionalTrade = {
        ...marketConfirmedTrade(op, seed, args),
        'transactionNumber': 'pending-trade',
        'pending': true,
      };
    }
    writeError = null;
    writeErrorCode = null;
    error = null;
    notifyListeners();
    try {
      final result = await request(op, args);
      if (_disposed || epoch != _epoch) return null;
      final returned = result['transactionNumber'] as String?;
      final number = returned ?? (result['confirmed'] == true ? target : null);
      if (number == null || number.isEmpty || result['confirmed'] == false ||
          target != null && number != target) {
        throw const MarketplaceTradeError('marketplace.unavailable');
      }
      acknowledgeWrite(result);
      final create = op == 'create';
      _liveEdits.remove(number);
      final serial = _tradeEdits[number] = ++_writeSerial;
      final patch = marketConfirmedTrade(op, original, args)..['transactionNumber'] = number;
      if (create) {
        _excludeConfirmedCreate(number);
        _ownCreates[number] = patch;
        if (provisionalTrade != null) patch['replaces'] = 'pending-trade';
      } else {
        _patchPollBaseline(number, patch);
      }
      _tradePatches[number] = patch;
      _applyTrade(number, patch, insert: create);
      if (create && total != null) total = total! + 1;
      if (_pollIsCurrent(epoch, generation)) {
        unawaited(_reconcileTrade(number, epoch, generation, serial));
      }
      return number;
    } on Object catch (e) {
      if (!_disposed && epoch == _epoch) {
        writeErrorCode = marketplaceFailureCode(e);
        final uncertain = marketUncertainTradeFailure(writeErrorCode);
        if (uncertain) _uncertainWrites.add(attempt);
        writeError = uncertain ? '结果还在确认中' : tradeError(e, writing: true);
        errorCode = writeErrorCode;
        error = writeError;
        // SCM says I already reported it (maybe from another client): hide the
        // report action so it cannot be resubmitted; no handling status is
        // invented (B1 review P2).
        final number = args['transactionNumber'];
        if (op == 'report' && writeErrorCode == 'marketplace.report_exists' && number is String) {
          MarketRow mark(MarketRow row) => row['transactionNumber'] == number
              ? {...row, 'hasReported': true, 'canReport': false} : row;
          rows = rows.map(mark).toList();
          ongoing = ongoing.map(mark).toList();
          if (detail != null) detail = mark(detail!);
        }
        notifyListeners();
      }
      return null;
    } finally {
      if (!_disposed && epoch == _epoch) {
        pending = false;
        pendingNumber = null;
        provisionalTrade = null;
        notifyListeners();
        _drainInvalidation();
      }
    }
  }

  void _applyTrade(String number, MarketRow patch, {bool insert = false}) {
    if (detail?['transactionNumber'] == number) _detailRequest++;
    applyTradeSnapshot(number, patch, insert: insert);
  }

  Future<void> _reconcileTrade(String number, int epoch, int generation, int serial, {bool insert = false}) async {
    final snapshot = _listSnapshot;
    try {
      final next = await request('detail', {'transactionNumber': number});
      if (!_pollIsCurrent(epoch, generation) || _tradeEdits[number] != serial ||
          snapshot != _listSnapshot ||
          next['transactionNumber'] != number) {
        return;
      }
      final local = tradeSnapshot(number);
      final expectedDelivery = marketNumber(_tradePatches[number]?['deliveryStatus']);
      final actualDelivery = marketNumber(next['deliveryStatus']);
      if (expectedDelivery != null && actualDelivery != null &&
          actualDelivery < expectedDelivery) {
        return;
      }
      if (!_acceptTradeRead(next, serial)) return;
        final patch = marketCompleteTradeRead(next, local);
      _tradePatches[number] = patch;
      _applyTrade(number, patch, insert: insert);
      _patchPollBaseline(number, patch);
      notifyListeners();
    } on Object {
      // Keep the confirmed local state until an explicit or periodic read.
    }
  }
  void reset() {
    _live.stop();
    _connection = 0;
    _liveReady = false;
    _tradeVersions.clear();
    _liveEdits.clear();
    _awaitingRead.clear();
    _readingTrades.clear();
    unawaited(_changes?.cancel());
    _changes = null;
    _refreshQueued = false;
    _epoch++;
    _pollGeneration++;
    _pollBlock = null;
    _timer?.cancel();
    _timer = null;
    _started = false;
    _checking = false;
    _detailRequest++;
    rows = [];
    verifiedTradeNumbers = null;
    ongoing = [];
    ongoingTotal = null;
    ongoingComplete = ongoingLoaded = ongoingFailed = false;
    listFailed = listLoaded = false;
    detail = null;
    errorCode = null;
    writeErrorCode = null;
    writeError = null;
    error = null;
    pending = false;
    loading = false;
    ended = false;
    total = null;
    _page = 0;
    _revision = -1;
    _firstPage = null;
    _ownCreates.clear();
    _uncertainWrites.clear();
    inspectingWrite = false;
    _missedRevision = false;
    _tradeEdits.clear();
    _tradePatches.clear();
    pendingNumber = null;
    provisionalTrade = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _live.stop();
    _lifecycle?.removeObserver(this);
    unawaited(_changes?.cancel());
    _changes = null;
    _refreshQueued = false;
    _disposed = true;
    _epoch++;
    _pollGeneration++;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

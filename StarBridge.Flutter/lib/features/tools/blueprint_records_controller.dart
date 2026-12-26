import 'dart:async';

import 'package:flutter/foundation.dart';

import 'catalog_port.dart';
import 'blueprint_records_port.dart';

import 'mission_records_controller.dart' show RecordScanController;

String blueprintOwnedKey(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();

bool blueprintOwned(CatalogRow row, Set<String> keys) {
  for (final field in ['blueprintName', 'blueprintNameCn']) {
    final value = row[field];
    if (value is String &&
        keys.contains(blueprintOwnedKey(value)) &&
        value.trim().isNotEmpty) {
      return true;
    }
  }
  return false;
}

final class BlueprintRecord {
  BlueprintRecord(CatalogRow row)
    : name = row['name'] as String,
      key = row['key'] as String? ?? '',
      nameEn = switch (row['nameEn']) {
        final String value when value.trim().isNotEmpty => value,
        _ => null,
      },
      count = row['count'] as int,
      lastReceivedAt = DateTime.parse(row['lastReceivedAt'] as String);
  final String key, name;

  /// English name from a Chinese client's second log line, when present.
  final String? nameEn;

  /// The match key prefers the English name; the original name is a fallback.
  Iterable<String> get matchKeys => [
    if (nameEn case final en?) blueprintOwnedKey(en),
    blueprintOwnedKey(name),
    blueprintOwnedKey(key),
  ];

  /// A matched catalog row names the record in the UI language (D1377);
  /// an unmatched record keeps the name the game logged.
  String displayName(String languageCode, CatalogRow? catalog) {
    final field = languageCode == 'zh' ? 'blueprintNameCn' : 'blueprintName';
    final value = catalog?[field];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return languageCode == 'zh' ? name : nameEn ?? name;
  }
  final int count;
  final DateTime lastReceivedAt;
}

/// One route owns one summary and scan. Retiring its port clears account data.
final class BlueprintRecordsController extends ChangeNotifier
    implements RecordScanController {
  BlueprintRecordsController(this.port) {
    port?.addListener(_retire);
  }
  final BlueprintRecordsPort? port;
  List<BlueprintRecord> records = [];

  /// Catalog rows seen on pages this route loaded, by match key. The catalog
  /// is paged remotely, so only rows the user has loaded can name a record.
  final Map<String, CatalogRow> _seen = {};
  void learn(Iterable<CatalogRow> rows) {
    for (final row in rows) {
      for (final field in ['blueprintName', 'blueprintNameCn']) {
        final value = row[field];
        if (value is String && value.trim().isNotEmpty) {
          _seen[blueprintOwnedKey(value)] = row;
        }
      }
    }
  }

  CatalogRow? catalogRow(BlueprintRecord record) {
    for (final key in record.matchKeys) {
      if (_seen[key] case final row?) return row;
    }
    return null;
  }
  Set<String> keys = {};
  int total = 0;
  bool imported = false;
  bool loaded = false, loading = false;
  @override
  bool busy = false, cancelling = false;
  bool importAvailable = false;

  String? reason, scanId;
  @override
  String? error;
  @override
  CatalogRow? progress;
  CatalogRow? result;
  Timer? _poll;
  int _epoch = 0, _readEpoch = 0;
  bool _disposed = false;

  bool get visible => !_disposed && port?.readable == true;
  bool get importSupported => visible && port?.importSupported == true;
  bool get canImport =>
      visible &&
      loaded &&
      importAvailable &&
      port?.importSupported == true &&
      !busy &&
      !loading;

  void _retire() {
    if (_disposed) return;
    _epoch++;
    _readEpoch++;
    _poll?.cancel();
    records = [];
    keys = {};
    total = 0;
    imported = false;
    loaded = loading = busy = cancelling = importAvailable = false;
    reason = error = scanId = null;
    progress = result = null;
    notifyListeners();
    if (visible) unawaited(load());
  }

  Future<void> load() async {
    if (!visible) return;
    final epoch = _epoch, readEpoch = ++_readEpoch;
    loading = true;
    notifyListeners();
    try {
      final (data, next) = await _readAll(epoch, readEpoch);
      if (!_current(epoch) || readEpoch != _readEpoch) return;
      final nextTotal = data['total'] as int;
      final available = data['importAvailable'] as bool;
      final nextReason = data['importUnavailableReason'] as String?;
      imported = data['imported'] as bool;
      records = next;
      total = nextTotal;
      keys = {
        for (final record in next) ...record.matchKeys,
      }..remove('');
      loaded = true;
      importAvailable = available;
      reason = nextReason;
      error = null;
    } catch (_) {
      if (_current(epoch) && readEpoch == _readEpoch) error = 'readError';
    } finally {
      if (_current(epoch) && readEpoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Host pages by response bytes; follow nextCursor until it is absent.
  /// A changed record set invalidates the cursor: start over once.
  static const maxPages = 200;
  Future<(CatalogRow, List<BlueprintRecord>)> _readAll(
    int epoch,
    int readEpoch,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final next = <BlueprintRecord>[];
      try {
        String? cursor;
        for (var page = 0; ; page++) {
          final data = await port!.request('read', {'cursor': ?cursor});
          if (!_current(epoch) || readEpoch != _readEpoch) return (data, next);
          next.addAll(
            (data['records'] as List).cast<CatalogRow>().map(
              BlueprintRecord.new,
            ),
          );
          final more = data['nextCursor'];
          if (more is! String || more.isEmpty || page + 1 >= maxPages) {
            return (data, next);
          }
          cursor = more;
        }
      } on BlueprintRecordsFailure catch (failure) {
        if (failure.code != 'blueprintRecords.invalidCursor' || attempt > 0) {
          rethrow;
        }
      }
    }
  }

  bool _current(int epoch) => !_disposed && epoch == _epoch && visible;

  Future<void> startImport() async {
    if (!canImport) return;
    final epoch = _epoch;
    busy = true;
    cancelling = false;
    progress = {'phase': 'discovering', 'filesDone': 0, 'filesTotal': 0};
    result = null;
    error = null;
    notifyListeners();
    try {
      final data = await port!.request('importStart');
      if (!_current(epoch)) return;
      final id = data['scanId'];
      if (id is! String || id.isEmpty) throw const BlueprintRecordsFailure();
      scanId = id;
      if (cancelling) await _cancel(epoch);
      if (_current(epoch)) await _readProgress(epoch);
    } catch (failure) {
      if (!_current(epoch)) return;
      error =
          failure is BlueprintRecordsFailure &&
              failure.code == 'blueprintRecords.busy'
          ? 'busyError'
          : 'importError';
      busy = cancelling = false;
      progress = null;
      scanId = null;
      if (failure is BlueprintRecordsFailure &&
          failure.code == 'blueprintRecords.unavailable') {
        // BridgeRemoteException retains the code only. The local summary owns
        // the up-to-date gate reason, including consent changed after opening.
        await load();
      }
      if (_current(epoch)) notifyListeners();
    }
  }

  Future<void> _readProgress(int epoch) async {
    if (!_current(epoch) || scanId == null) return;
    try {
      final data = await port!.request('importRead', {'scanId': scanId});
      if (!_current(epoch)) return;
      final phase = data['phase'];
      if (!const {
        'discovering',
        'scanning',
        'done',
        'cancelled',
        'failed',
      }.contains(phase)) {
        throw const BlueprintRecordsFailure('blueprintRecords.invalidRequest');
      }
      error = null;
      progress = data;
      if (phase == 'done' || phase == 'cancelled' || phase == 'failed') {
        busy = cancelling = false;
        scanId = null;
        progress = null;
        if (phase == 'done') {
          final outcome = data['result'];
          if (outcome is! Map) throw const BlueprintRecordsFailure();
          result = Map<String, Object?>.from(outcome);

          await load();
        } else if (phase == 'failed') {
          error = 'importError';
        } else {
          error = 'cancelled';
        }
      } else {
        _poll = Timer(const Duration(milliseconds: 400), () {
          unawaited(_readProgress(epoch));
        });
      }
    } catch (failure) {
      if (!_current(epoch)) return;
      if (!busy ||
          failure is BlueprintRecordsFailure &&
              const {
                'blueprintRecords.scanNotFound',
                'blueprintRecords.storageUnavailable',
                'blueprintRecords.unavailable',
                'blueprintRecords.accountChanged',
                'blueprintRecords.invalidRequest',
              }.contains(failure.code)) {
        busy = cancelling = false;
        scanId = null;
        progress = null;
        error = 'importError';
        notifyListeners();
        return;
      }
      // The scan lives independently of a polling RPC. Retain its ID so the
      // user can cancel it; never start a second scan or replay importStart.
      error = 'importError';
      _poll = Timer(const Duration(seconds: 2), () {
        unawaited(_readProgress(epoch));
      });
    }
    if (_current(epoch)) notifyListeners();
  }

  @override
  Future<void> cancelImport() async {
    if (!busy || cancelling) return;
    cancelling = true;
    notifyListeners();
    if (scanId != null) await _cancel(_epoch);
  }

  Future<void> _cancel(int epoch) async {
    try {
      await port!.request('importCancel', {'scanId': scanId});
      // Read the authoritative terminal phase: a committed result wins a race
      // with cancellation. The existing serial poll continues to that phase.
    } catch (_) {
      if (_current(epoch)) {
        cancelling = false;
        error = 'importError';
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch++;
    _poll?.cancel();
    port?.removeListener(_retire);
    if (scanId != null && port?.importSupported == true) {
      unawaited(
        port!
            .request('importCancel', {'scanId': scanId})
            .catchError((_) => <String, Object?>{}),
      );
    }
    super.dispose();
  }
}

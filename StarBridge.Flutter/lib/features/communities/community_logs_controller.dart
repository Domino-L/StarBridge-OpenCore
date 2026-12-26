import 'dart:async';

import 'package:flutter/foundation.dart';

import 'communities_module.dart';
import 'community_logs_port.dart';

final class CommunityLogsController extends ChangeNotifier {
  CommunityLogsController(this.port, this.targetRef) {
    _subscription = port.invalidations.listen((_) => invalidate());
  }
  final CommunityLogsPort port;
  final String targetRef;
  late final StreamSubscription<void> _subscription;
  CommunityLogPage? snapshot;
  // Keep the server page intact. Only earlier pages in this query can
  // contribute additional selectable rows.
  final _earlier = <String, CommunityLogEntry>{};
  Iterable<CommunityLogEntry> get visibleEntries sync* {
    final page = snapshot;
    if (page == null) return;
    yield* _earlier.values;
    yield* page.items;
  }

  bool Function()? isVisible;
  bool refreshPending = false;
  CommunityLogEntry? pendingDeletion;
  String type = 'All', query = '';
  String? error, lastOutcome;
  bool loading = false,
      submitting = false,
      invalidated = false,
      _closed = false;
  int _epoch = 0;
  int get readEpoch => _epoch;
  bool _current(int epoch) => !_closed && !invalidated && epoch == _epoch;
  bool get canDelete =>
      !_closed &&
      !invalidated &&
      !loading &&
      !submitting &&
      port.logDeletionAvailable &&
      snapshot?.canDelete == true;

  Future<void> load({
    String? filter,
    String? search,
    int offset = 0,
    bool quiet = false,
    bool append = false,
  }) async {
    if (_closed || invalidated || submitting) return;
    if (quiet && (loading || pendingDeletion != null)) return;
    final previous = snapshot;
    final continuing =
        append &&
        previous != null &&
        previous.next == offset &&
        filter == null &&
        search == null;
    if (!continuing && !quiet) {
      _earlier.clear();
    }
    refreshPending = false;
    final epoch = ++_epoch;
    type = filter ?? type;
    query = (search ?? query).trim();
    if (!quiet && !continuing) snapshot = null;
    pendingDeletion = null;
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (!port.logsAvailable) throw const CommunityFailure('unavailable');
      final result = await port.readLogs(targetRef, type, query, offset);
      if (!_current(epoch)) return;
      if (result.targetRef != targetRef ||
          result.type != type ||
          result.query != query ||
          result.offset != offset) {
        throw const CommunityFailure('dataInvalid');
      }
      if (continuing) {
        for (final row in previous.items) {
          _earlier[row.logRef] = row;
        }
      }
      for (final row in result.items) {
        _earlier.remove(row.logRef);
      }
      snapshot = result;
    } catch (e) {
      if (_current(epoch)) {
        _failure(e is CommunityFailure ? e.code : 'unavailable');
        if (error == 'unavailable' && (quiet || continuing)) {
          snapshot = previous;
        } else {
          snapshot = null;
          _earlier.clear();
        }
      }
    } finally {
      if (_current(epoch)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void selectForDeletion(CommunityLogEntry entry) {
    if (!canDelete ||
        !snapshot!.items.contains(entry) &&
            !identical(_earlier[entry.logRef], entry)) {
      return;
    }
    pendingDeletion = entry;
    notifyListeners();
  }

  void cancelDeletion() {
    if (_closed || submitting) return;
    pendingDeletion = null;
    notifyListeners();
  }

  Future<void> confirmDeletion() async {
    if (!canDelete || pendingDeletion == null) return;
    final entry = pendingDeletion!;
    final epoch = ++_epoch;
    submitting = true;
    error = lastOutcome = null;
    notifyListeners();
    try {
      final result = await port.deleteLog(targetRef, entry.logRef);
      if (!_current(epoch)) return;
      lastOutcome = result.status;
      if (result.status != 'accepted') {
        _failure(result.error ?? 'outcomeUnknown');
      }
    } catch (_) {
      if (_current(epoch)) {
        lastOutcome = 'unknown';
        _failure('outcomeUnknown');
      }
    } finally {
      if (_current(epoch)) {
        // The Host consumes this reference on send. Re-read and explicitly select before any new attempt.
        submitting = false;
        _earlier.clear();
        pendingDeletion = null;
        snapshot = null;
        notifyListeners();
      }
    }
    if (_current(epoch) && lastOutcome == 'accepted') {
      if (isVisible?.call() == false) {
        refreshPending = true;
      } else {
        await load();
      }
    }
  }

  void _failure(String code) {
    error = code;
    if ({'identityUnavailable', 'notAllowed', 'notFound'}.contains(code)) {
      _earlier.clear();
      invalidated = true;
      snapshot = null;
      pendingDeletion = null;
      query = '';
      loading = submitting = false;
      notifyListeners();
    }
  }

  void invalidate() {
    if (_closed) return;
    _epoch++;
    _earlier.clear();
    invalidated = true;
    snapshot = null;
    pendingDeletion = null;
    query = '';
    error = 'identityUnavailable';
    lastOutcome = null;
    loading = submitting = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _earlier.clear();
    _closed = true;
    _epoch++;
    snapshot = null;
    pendingDeletion = null;
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

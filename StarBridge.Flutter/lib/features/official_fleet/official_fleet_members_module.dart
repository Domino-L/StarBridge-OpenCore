import 'dart:async';

import 'package:flutter/foundation.dart';

import 'official_fleet_members_models.dart';
import 'official_fleet_connected_members.dart';
import 'official_fleet_members_port.dart';
import 'official_fleet_members_query.dart';
import 'official_fleet_members_summary_paging.dart';
import 'official_fleet_profile_access.dart';
import 'official_fleet_self_presence.dart';
export 'official_fleet_self_presence.dart';
export 'official_fleet_members_module_api.dart';
import 'official_fleet_members_module_api.dart';

OfficialFleetMembersModule createOfficialFleetMembersModule(
  OfficialFleetMembersPort port, {
  DateTime Function()? now,
}) => _DefaultOfficialFleetMembersModule(port, now ?? DateTime.now);

/// Pauses timers without discarding the retained member query or snapshot.
void setFleetMembersVisible(OfficialFleetMembersModule module, bool visible) {
  if (module is! _DefaultOfficialFleetMembersModule || module._visible == visible) return;
  module._visible = visible;
  module._clearRetry();
  if (visible && module._retryVisible && module._retryableFailure) {
    unawaited(module.refresh(silent: true));
  }
  module._scheduleRealtimeExpiry();
}

/// Members and chat own retries independently of fleet retention.
void setOfficialFleetMembersRetryVisible(OfficialFleetMembersModule module, bool visible) {
  if (module is! _DefaultOfficialFleetMembersModule || module._retryVisible == visible) return;
  module._retryVisible = visible;
  module._clearRetry();
  if (visible && module._visible && module._retryableFailure) {
    unawaited(module.refresh(silent: true));
  }
}
final class _DefaultOfficialFleetMembersModule
    implements OfficialFleetMembersModule {
  _DefaultOfficialFleetMembersModule(this._port, this._now) {
    _subscription = _port.invalidations.listen((_) {
      if (!_disposed && _visible && _query != null) {
        unawaited(refresh());
      }
    });
    if (_port case final OfficialFleetMembersActivityPort activity) {
      _runtimeChanges = activity.runtimeChanges.listen((_) {
        if (!_disposed && _visible && !_suspended && _query != null) {
          unawaited(refresh(silent: true));
        }
      });
      _runtimeInvalidations = activity.runtimeScopeInvalidations.listen((_) {
        final query = _query;
        if (_disposed || !_visible || _suspended || query == null) return;
        ++_requestRevision;
        _readTask = null;
        _pendingReread = false;
        _snapshot = null;
        _clearSummary();
        _linkedDataCleared = false;
        _clearRetry();
        _selectedMemberRef.value = null;
        _revokeLinkedData();
        _projection.value = OfficialFleetMemberDirectoryProjection.loading(
          query,
          presenceWasShown: _presenceShown,
        );
        unawaited(refresh());
      });
    }
  }

  final OfficialFleetMembersPort _port;
  @override
  void setRuntimeActivityVisible(bool visible) {
    if (_port case final OfficialFleetMembersActivityPort activity) {
      activity.setRuntimeActivityVisible(visible);
    }
  }

  final DateTime Function() _now;
  final ValueNotifier<OfficialFleetMemberDirectoryProjection> _projection =
      ValueNotifier(const OfficialFleetMemberDirectoryProjection.idle());
  final _summary = ValueNotifier(
    const OfficialFleetMemberDirectoryProjection.idle(),
  );
  Timer? _realtimeExpiry;
  bool _visible = true, _retryVisible = true;
  List<OfficialFleetMember> _summaryRows = const [];
  Map<String, DateTime> _summaryReadAt = const {};

  @override
  ValueListenable<OfficialFleetMemberDirectoryProjection> get realtimeSummary =>
      _summary;

  late final StreamSubscription<void> _subscription;
  StreamSubscription<void>? _runtimeChanges, _runtimeInvalidations;
  OfficialFleetMemberDirectoryQuery? _query;
  final ValueNotifier<String?> _selectedMemberRef = ValueNotifier(null);
  double _scrollOffset = 0;
  final _revocations = StreamController<void>.broadcast();

  // One stable stream object: scopes compare it across rebuilds.
  @override
  late final Stream<void> linkedDataRevocations = _revocations.stream;

  void _revokeLinkedData() {
    if (!_revocations.isClosed) _revocations.add(null);
  }

  @override
  ValueListenable<String?> get selectedMemberRef => _selectedMemberRef;
  @override
  double get scrollOffset => _scrollOffset;

  @override
  void selectMember(String? memberRef) {
    if (_disposed || _suspended) return;
    if (memberRef != null &&
        (_linkedDataCleared && _projection.value.refreshFailed ||
            !_projection.value.members.any(
              (member) => member.memberRef == memberRef,
            ))) {
      // A member page stays closed while identity-aware rows are retained.
      return;
    }
    _selectedMemberRef.value = memberRef;
  }

  @override
  void rememberScrollOffset(double value) {
    if (!_disposed && !_suspended && value.isFinite && value >= 0) {
      _scrollOffset = value;
    }
  }

  int _requestRevision = 0;
  Future<void>? _readTask;
  bool _pendingReread = false;
  OfficialFleetMemberDirectorySnapshot? _snapshot;

  /// The current retained rows had identity-linked data removed (0.7.4 #68).
  bool _linkedDataCleared = false;
  Listenable? _localChanges;
  OfficialFleetSelfPresence Function(String)? _localPresence;
  (String, String)? _lastLocalPresence;

  @override
  void bindSelfPresence(
    Listenable changes,
    OfficialFleetSelfPresence Function(String) read,
  ) {
    _localChanges?.removeListener(_publishLocal);
    _localChanges = changes;
    _localPresence = read;
    _lastLocalPresence = null;
    changes.addListener(_publishLocal);
    _publishLocal();
  }

  void _publishLocal() {
    if (_disposed || _suspended) return;
    final query = _query;
    final local = query == null ? null : _localPresence?.call(query.sourceRef);
    final previousKey = _lastLocalPresence;
    _lastLocalPresence = query == null || local == null
        ? null
        : (query.sourceRef, local.key);
    if (previousKey != null &&
        _lastLocalPresence != null &&
        previousKey.$1 == _lastLocalPresence!.$1 &&
        previousKey.$2 != _lastLocalPresence!.$2) {
      scheduleMicrotask(() {
        if (!_disposed &&
            !_suspended &&
            _query?.sourceRef == query?.sourceRef) {
          unawaited(refresh(silent: true));
        }
      });
    }
    _expireRealtime();
    _projectLocalSummary();
    final snapshot = _snapshot;
    if (_disposed ||
        _suspended ||
        snapshot == null ||
        _projection.value.availability !=
            OfficialFleetMemberDirectoryAvailability.available ||
        // Retained identity-aware rows must not be rebuilt from the last full
        // snapshot (that would bring linked data back).
        _linkedDataCleared && _projection.value.refreshFailed) {
      return;
    }
    final previous = _projection.value;
    final next = _project(snapshot, previous.lastReadAtUtc);
    if (listEquals(previous.members, next.members)) return;
    _projection.value = previous.isRefreshing
        ? OfficialFleetMemberDirectoryProjection.refreshing(next)
        : next;
  }

  OfficialFleetMemberDirectoryProjection _project(
    OfficialFleetMemberDirectorySnapshot snapshot,
    DateTime? readAt,
  ) {
    final old = {for (final m in _projection.value.members) m.memberRef: m};
    final local = snapshot.runtimeCapabilities.presence
        ? _localPresence?.call(snapshot.query.sourceRef)
        : null;
    if (local != null) {
      _lastLocalPresence = (snapshot.query.sourceRef, local.key);
    }
    final runtimeReadAt = snapshot.runtimeCapabilities.presence ? readAt : null;
    final now = _now().toUtc();
    _presenceShown =
        _presenceShown ||
        snapshot.availability ==
                OfficialFleetMemberDirectoryAvailability.available &&
            snapshot.runtimeCapabilities.presence;
    return OfficialFleetMemberDirectoryProjection.fromSnapshot(
      snapshot,
      lastReadAtUtc: readAt,
      presenceWasShown: _presenceShown,
      projectedMembers: snapshot.members.map((member) {
        final next = snapshot.connectedMembers != null ? member : _projectTimedRow(member, runtimeReadAt, now, local);
        final previous = old[next.memberRef];
        return previous != null && previous.sameValue(next) ? previous : next;
      }).toList(),
    );
  }

  bool _suspended = true;
  bool _disposed = false;
  bool _presenceShown = false;

  // After the initial backoff, retry failed reads once per visible minute.
  static const _retryDelays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];
  Timer? _retry;
  int _retries = 0;

  bool get _retryableFailure => const {
    'officialFleet.members.error.transient',
    'officialFleet.members.error.unavailable',
  }.contains(_projection.value.failureKey ?? _summary.value.failureKey);

  void _clearRetry() {
    _retry?.cancel();
    _retry = null;
    _retries = 0;
  }

  void _retryAfterFailure() {
    _retry?.cancel();
    _retry = null;
    final failure = _projection.value.failureKey ?? _summary.value.failureKey;
    if (failure == null) {
      _retries = 0;
      return;
    }
    if (!_visible || !_retryVisible || !_retryableFailure) {
      return;
    }
    final delay = _retries < _retryDelays.length
        ? _retryDelays[_retries++]
        : const Duration(seconds: 60);
    _retry = Timer(delay, () {
      _retry = null;
      unawaited(refresh(silent: true));
    });
  }

  @override
  ValueListenable<OfficialFleetMemberDirectoryProjection> get projection =>
      _projection;

  @override
  Future<void> open(String sourceRef) async {
    if (_disposed || sourceRef.isEmpty) {
      return;
    }
    _suspended = false;
    if (_query?.sourceRef == sourceRef) {
      if (_projection.value.availability ==
          OfficialFleetMemberDirectoryAvailability.idle) {
        await refresh();
      }
      return;
    }
    reset();
    _suspended = false;
    _query = OfficialFleetMemberDirectoryQuery(sourceRef: sourceRef);
    _selectedMemberRef.value = null;
    _scrollOffset = 0;
    await refresh();
  }

  @override
  Future<void> search(String value) {
    final search = value.trim();
    if (!OfficialFleetMemberDirectoryQuery.isValidSearch(search)) {
      return Future.value();
    }
    return _replaceQuery(
      (query) => query.copyWith(search: search, pageNumber: 1),
    );
  }

  @override
  Future<void> setFilter(OfficialFleetMemberFilter value) async {
    if (value != OfficialFleetMemberFilter.all &&
        !_projection.value.runtimeCapabilities.presence) {
      return;
    }
    if (!_projection.value.supportedFilters.contains(value)) return;
    await _replaceQuery(
      (query) => query.copyWith(filter: value, pageNumber: 1),
    );
  }

  @override
  Future<void> setPageSize(int value) async {
    if (![25, 50, 100].contains(value)) return;
    await _replaceQuery(
      (query) => query.copyWith(pageSize: value, pageNumber: 1),
    );
  }

  @override
  Future<void> goToPage(int value) {
    final totalPages = _projection.value.totalPages;
    if (totalPages == null || totalPages < 1) return Future.value();
    final page = value.clamp(1, totalPages);
    return _replaceQuery((query) => query.copyWith(pageNumber: page));
  }

  Future<void> _replaceQuery(
    OfficialFleetMemberDirectoryQuery Function(
      OfficialFleetMemberDirectoryQuery query,
    )
    update,
  ) async {
    final query = _query;
    if (_disposed || _suspended || query == null) {
      return;
    }
    final next = update(query);
    if (sameOfficialFleetMembersQuery(query, next)) return refresh();
    _query = next;
    _readTask = null;
    _pendingReread = false;
    _snapshot = null;
    _linkedDataCleared = false;
    _clearRetry();
    _selectedMemberRef.value = null;
    _scrollOffset = 0;
    await _refresh(updateSummary: false);
  }

  @override
  Future<void> refresh({bool silent = false}) => _refresh(silent: silent);

  Future<void> _refresh({bool silent = false, bool updateSummary = true}) {
    final query = _query;
    if (_disposed || _suspended || query == null) {
      return Future.value();
    }
    // Any read in progress decides what comes next, not an older retry.
    _retry?.cancel();
    _retry = null;
    if (_readTask != null) {
      if (silent) _pendingReread = true;
      if (!silent) _showLoading(query);
      return _readTask!;
    }
    final revision = ++_requestRevision;
    if (!silent) _showLoading(query);
    return _readTask = _drainRead(query, revision, updateSummary).whenComplete(
      () {
        if (revision == _requestRevision) _readTask = null;
      },
    );
  }

  Future<void> _drainRead(
    OfficialFleetMemberDirectoryQuery query,
    int revision,
    bool updateSummary,
  ) async {
    do {
      _pendingReread = false;
      await _read(query, revision, updateSummary);
      updateSummary = true;
      if (_disposed ||
          !_visible ||
          _suspended ||
          revision != _requestRevision) {
        return;
      }
    } while (_pendingReread);
    _retryAfterFailure();
  }

  void _showLoading(OfficialFleetMemberDirectoryQuery query) {
    final previous = _projection.value;
    _projection.value =
        previous.availability ==
                OfficialFleetMemberDirectoryAvailability.available &&
            previous.query != null &&
            sameOfficialFleetMembersQuery(previous.query!, query)
        ? OfficialFleetMemberDirectoryProjection.refreshing(previous)
        : OfficialFleetMemberDirectoryProjection.loading(
            query,
            presenceWasShown: _presenceShown,
          );
  }

  Future<void> _read(
    OfficialFleetMemberDirectoryQuery query,
    int revision,
    bool updateSummary,
  ) async {
    final snapshot = await _readCurrentPage(query, revision);
    if (snapshot == null || !_current(revision)) return;
    if (snapshot.availability !=
        OfficialFleetMemberDirectoryAvailability.available) {
      if (_projection.value.refreshFailed) {
        if (updateSummary) {
          if (isOfficialFleetSummaryPage(query)) {
            _retainSummaryAfterFailure(snapshot);
          } else {
            await _refreshSummary(query, revision);
          }
        }
      } else {
        _retainSummaryAfterFailure(snapshot);
      }
    } else if (snapshot.connectedMembers != null) {
      _summaryRows = const [];
      _summaryReadAt = const {};
      _summary.value = connectedFleetSummary(snapshot, _projection.value.lastReadAtUtc);
    } else if (isOfficialFleetSummaryPage(query)) {
      await _refreshSummary(
        query,
        revision,
        first: snapshot,
        readAt: _projection.value.lastReadAtUtc,
      );
    } else if (updateSummary || _summary.value.query == null) {
      await _refreshSummary(query, revision);
    }
  }

  bool _current(int revision) =>
      !_disposed && !_suspended && revision == _requestRevision;

  Future<OfficialFleetMemberDirectorySnapshot?> _readCurrentPage(
    OfficialFleetMemberDirectoryQuery query,
    int revision,
  ) async {
    try {
      final snapshot = await _port.read(query);
      if (!_current(revision)) return null;
      if (snapshot.availability == OfficialFleetMemberDirectoryAvailability.unavailable &&
          query.filter != OfficialFleetMemberFilter.all) {
        await _replaceQuery((q) => q.copyWith(filter: OfficialFleetMemberFilter.all, pageNumber: 1));
        return null;
      }
      if (snapshot.query.sourceRef != query.sourceRef ||
          snapshot.query.search != query.search ||
          snapshot.query.filter != query.filter ||
          snapshot.query.pageNumber != query.pageNumber ||
          snapshot.query.pageSize != query.pageSize ||
          snapshot.members.any((member) => member.memberRef.trim().isEmpty) ||
          snapshot.members.map((member) => member.memberRef).toSet().length !=
              snapshot.members.length) {
        throw StateError('Invalid member directory projection');
      }
      _expireRealtime();
      final previous = _projection.value;
      if (snapshot.availability ==
              OfficialFleetMemberDirectoryAvailability.unavailable &&
          snapshot.transientFailure &&
          previous.availability ==
              OfficialFleetMemberDirectoryAvailability.available &&
          previous.query != null &&
          sameOfficialFleetMembersQuery(previous.query!, query)) {
        // 0.7.4 #68 (调度 11-22, option 乙): a transient failure keeps the
        // rows so the list does not go blank. Identity-aware rows still clear
        // linked data: the member page closes and identity-linked fields are
        // removed until a successful read. Legacy SCM-only rows (no identity
        // state) keep the earlier retention unchanged. Authorization or
        // identity failures still clear everything (they are not transient).
        final identityAware =
            _linkedDataCleared ||
            previous.members.any((member) => member.identityState != null);
        if (identityAware) {
          _linkedDataCleared = true;
          _selectedMemberRef.value = null;
          _revokeLinkedData();
        }
        _projection.value = OfficialFleetMemberDirectoryProjection.retained(
          previous,
          failureKey:
              snapshot.failureKey ?? 'officialFleet.members.error.transient',
          members: identityAware
              ? [
                  for (final member in previous.members)
                    member.withoutIdentityLinkedData(),
                ]
              : null,
        );
        return snapshot;
      }
      if (!snapshot.members.any(
        (member) => member.memberRef == _selectedMemberRef.value,
      )) {
        _selectedMemberRef.value = null;
      }
      _linkedDataCleared = false;
      if (snapshot.availability !=
              OfficialFleetMemberDirectoryAvailability.available ||
          withdrawsOfficialFleetProfileAccess(
            previous.members,
            snapshot.members,
          )) {
        _revokeLinkedData();
      }
      _snapshot = snapshot;
      final readAt = _now().toUtc();
      final available =
          snapshot.availability ==
          OfficialFleetMemberDirectoryAvailability.available;
      _projection.value = _project(snapshot, available ? readAt : null);
      _scheduleRealtimeExpiry();
      return snapshot;
    } on Object {
      if (!_current(revision)) return null;
      _selectedMemberRef.value = null;
      _snapshot = null;
      _clearSummary();
      _linkedDataCleared = false;
      _revokeLinkedData();
      _projection.value = OfficialFleetMemberDirectoryProjection.fromSnapshot(
        OfficialFleetMemberDirectorySnapshot.unavailable(
          query: query,
          failureKey: 'officialFleet.members.error.unavailable',
        ),
        presenceWasShown: _presenceShown,
      );
      return null;
    }
  }

  Future<void> _refreshSummary(
    OfficialFleetMemberDirectoryQuery query,
    int revision, {
    OfficialFleetMemberDirectorySnapshot? first,
    DateTime? readAt,
  }) => readOfficialFleetSummary(
    port: _port,
    query: query,
    current: () => _current(revision),
    reconcile: () async {
      if (!_current(revision)) return (false, null, null);
      if (!_pendingReread) return (true, null, null);
      // Consume one hint only. A new hint during this read waits for the next
      // summary page, so even continuous hints cannot starve the bounded pass.
      _pendingReread = false;
      final next = await _readCurrentPage(query, revision);
      if (!_current(revision) || next == null) return (false, null, null);
      if (next.availability !=
          OfficialFleetMemberDirectoryAvailability.available) {
        _retainSummaryAfterFailure(next);
        return (false, null, null);
      }
      return (
        true,
        isOfficialFleetSummaryPage(query) ? next : null,
        _projection.value.lastReadAtUtc,
      );
    },
    now: _now,
    clear: _clearSummary,
    retainFailure: _retainSummaryAfterFailure,
    first: first,
    readAt: readAt,
    publish: (rows, pageReads, first, firstReadAt, pages) {
      _summaryRows = rows;
      _summaryReadAt = pageReads;
      final local = _localPresence?.call(query.sourceRef);
      final now = _now().toUtc();
      _summary.value = OfficialFleetMemberDirectoryProjection.fromSnapshot(
        OfficialFleetMemberDirectorySnapshot.available(
          query: OfficialFleetMemberDirectoryQuery(sourceRef: query.sourceRef),
          members: rows,
          totalCount: first.totalCount,
          totalPages: pages,
          onlineCount: null,
          inGameCount: null,
          coverage: first.coverage,
          runtimeCapabilities: first.runtimeCapabilities,
        ),
        projectedMembers: [
          for (final row in rows)
            _projectTimedRow(row, pageReads[row.memberRef], now, local),
        ],
        lastReadAtUtc: firstReadAt,
        presenceWasShown: true,
      );
      _expireRealtime();
      _scheduleRealtimeExpiry();
    },
  );

  void _projectLocalSummary() {
    final previous = _summary.value;
    final query = previous.query;
    if (query == null || previous.refreshFailed) return;
    final local = _localPresence?.call(query.sourceRef);
    if (local == null) return;
    final now = _now().toUtc();
    final rows = [
      for (final row in _summaryRows)
        _projectTimedRow(row, _summaryReadAt[row.memberRef], now, local),
    ];
    if (rows.length == previous.members.length &&
        Iterable<int>.generate(rows.length)
            .any((index) => !rows[index].sameValue(previous.members[index]))) {
      _summary.value = OfficialFleetMemberDirectoryProjection.retained(
        previous,
        failureKey: null,
        members: rows,
      );
    }
  }

  void _retainSummaryAfterFailure(
    OfficialFleetMemberDirectorySnapshot failure,
  ) {
    final previous = _summary.value;
    _summaryRows = const [];
    if (!failure.transientFailure || previous.lastReadAtUtc == null) {
      _clearSummary();
      _summary.value = OfficialFleetMemberDirectoryProjection.fromSnapshot(
        failure,
        presenceWasShown: previous.presenceWasShown,
      );
      return;
    }
    _summary.value = OfficialFleetMemberDirectoryProjection.retained(
      previous,
      failureKey: failure.failureKey,
      members: [
        for (final member in previous.members)
          member.withoutIdentityLinkedData(),
      ],
    );
    _expireRealtime();
    _scheduleRealtimeExpiry();
  }

  // Matches the existing 30-second overlay realtime validity window.
  static const _runtimeReadLifetime = Duration(seconds: 30);

  static bool _runtimeExpired(DateTime? readAt, DateTime now) =>
      readAt != null && now.difference(readAt) >= _runtimeReadLifetime;

  static OfficialFleetMember _projectTimedRow(
    OfficialFleetMember row,
    DateTime? readAt,
    DateTime now,
    OfficialFleetSelfPresence? local,
  ) {
    final timed = _runtimeExpired(readAt, now)
        ? row.withoutExpiredRuntime()
        : row;
    return local?.project(timed) ?? timed;
  }

  DateTime? _rowReadAt(
    ValueNotifier<OfficialFleetMemberDirectoryProjection> target,
    OfficialFleetMember row,
  ) => target == _summary
      ? _summaryReadAt[row.memberRef]
      : target.value.lastReadAtUtc;

  void _expireRealtime() {
    final now = _now().toUtc();
    for (final target in [_projection, _summary]) {
      final previous = target.value;
      if (!previous.runtimeCapabilities.presence || previous.connectedMembers != null) continue;
      final query = previous.query;
      final local = query == null
          ? null
          : _localPresence?.call(query.sourceRef);
      final rows = [
        for (final row in previous.members)
          if (_runtimeExpired(_rowReadAt(target, row), now))
            _projectTimedRow(row, _rowReadAt(target, row), now, local)
          else
            row,
      ];
      if (listEquals(previous.members, rows)) continue;
      target.value = OfficialFleetMemberDirectoryProjection.retained(
        previous,
        failureKey: previous.failureKey,
        isRefreshing: previous.isRefreshing,
        clearRuntimeCounts: true,
        members: rows,
      );
    }
  }

  void _scheduleRealtimeExpiry() {
    _realtimeExpiry?.cancel();
    if (!_visible || _disposed) return;
    _expireRealtime();
    // Review fixtures have static snapshots; live ports reconcile against a clock.
    if (_port is! OfficialFleetMembersActivityPort) return;
    DateTime? next;
    for (final target in [_projection, _summary]) {
      if (!target.value.runtimeCapabilities.presence || target.value.connectedMembers != null) continue;
      for (final row in target.value.members) {
        if (row.starBridgeConnected != true || row.runtimeExpired) continue;
        final deadline = _rowReadAt(target, row)?.add(_runtimeReadLifetime);
        if (deadline != null && (next == null || deadline.isBefore(next))) {
          next = deadline;
        }
      }
    }
    if (next != null) {
      _realtimeExpiry = Timer(next.difference(_now().toUtc()), () {
        _expireRealtime();
        _scheduleRealtimeExpiry();
      });
    }
  }

  void _clearSummary() {
    _summaryRows = const [];
    _summaryReadAt = const {};
    _summary.value = const OfficialFleetMemberDirectoryProjection.idle();
    _scheduleRealtimeExpiry();
  }

  @override
  void reset({bool preserveQuery = false}) {
    if (_disposed) {
      return;
    }
    ++_requestRevision;
    if (_port case final OfficialFleetMembersActivityPort activity) {
      activity.retireRuntimeActivity();
    }
    _readTask = null;
    _pendingReread = false;
    _snapshot = null;
    _linkedDataCleared = false;
    _suspended = true;
    _presenceShown = false;
    _clearSummary();
    _clearRetry();
    _selectedMemberRef.value = null;
    _revokeLinkedData();
    if (!preserveQuery) {
      _query = null;
      _scrollOffset = 0;
    }
    _projection.value = const OfficialFleetMemberDirectoryProjection.idle();
    _scheduleRealtimeExpiry();
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _revokeLinkedData();
    unawaited(_revocations.close());
    _clearRetry();
    _localChanges?.removeListener(_publishLocal);
    unawaited(_runtimeChanges?.cancel());
    unawaited(_runtimeInvalidations?.cancel());
    _requestRevision++;
    unawaited(_subscription.cancel());
    _realtimeExpiry?.cancel();
    _summary.dispose();
    _projection.dispose();
    _selectedMemberRef.dispose();
    unawaited(_port.close());
  }
}

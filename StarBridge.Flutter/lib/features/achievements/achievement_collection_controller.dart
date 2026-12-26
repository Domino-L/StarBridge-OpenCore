import 'dart:async';

import 'package:flutter/foundation.dart';

import '../account/account_models.dart';
import '../onboarding/connection_mode_port.dart';
import 'achievement_collection_port.dart';
import 'achievement_read_scope.dart';

final class AchievementCollectionController
    extends ValueNotifier<AchievementCollection> {
  AchievementCollectionController({
    required this.account,
    required this.port,
    this.mode,
    this.lazy = false,
    this.permanentMilestones = true,
    DateTime Function()? clock,
    this.freshFor = const Duration(minutes: 5),
    this.handoffTimeout = const Duration(seconds: 20),
  }) : _clock = clock ?? DateTime.now,
       super(
         AchievementCollection(
           generation: account.value.generation,
           status: AchievementCollectionStatus.loading,
         ),
       ) {
    account.addListener(_onScopeChanged);
    mode?.addListener(_onScopeChanged);
    if (port case AchievementCollectionInvalidations source) {
      _invalidations = source.invalidations.listen((_) => _invalidate());
    }
    if (port case AchievementCollectionChanges source) {
      _changes = source.changes.listen(
        (_) => _contentChanged(
          local: permanentMilestones && port is AchievementRecoveryPort,
        ),
      );
    }
    if (permanentMilestones && port is AchievementRecoveryPort) {
      _recoveries = (port as AchievementRecoveryPort).recoveries.listen((
        generation,
      ) {
        if (generation == account.value.generation) recover();
      });
    }
    _onScopeChanged();
  }

  final ValueListenable<AccountProjection> account;
  final AchievementCollectionPort port;
  final ConnectionModeControl? mode;
  final bool lazy, permanentMilestones;
  final Duration freshFor;

  /// 12-03: how long cached awards may say "syncing" while the account is
  /// still restoring. After it the page says why and offers a retry.
  final Duration handoffTimeout;
  Timer? _handoffWait;
  AccountDisplayHandoff? _handoffWaitProof;
  bool _handoffTimedOut = false;
  bool get handoffTimedOut => _handoffTimedOut;
  final DateTime Function() _clock;
  StreamSubscription<void>? _invalidations, _changes;
  Object? _scope, _dataScope, _pendingScope, _baseScope;
  ({int generation, String id, Object mode})? _retainedDisplay;
  Future<void>? _pendingRead;
  DateTime? _readAt;
  bool get hasMaterializedHandoff => _canHandoff;
  bool get preservesScopePresentation =>
      _canHandoff ||
      account.value.isSignedIn &&
          value.isReady &&
          value.cachedAtUtc == null &&
          _dataScope != null &&
          (_baseScope == achievementReadBaseScope(account.value, mode) ||
              _followsProvenModeGeneration);
  int _readEpoch = 0;
  bool _disposed = false, _stale = true, _refreshQueued = false;

  StreamSubscription<int>? _recoveries;
  Timer? _retry, _probe, _expiry;
  int _retrySeconds = 1, _pages = 0;
  bool _queuedLocal = false;
  bool _invalidResult = false;
  bool _wasOnline = false;
  bool _probeOnAttach = false;

  bool get _online =>
      !_disposed &&
      account.value.isSignedIn &&
      !account.value.hasRetainedDisplayRead &&
      (mode == null || !mode!.failed && mode!.allowsOnlineTraffic);

  void _cancelRecovery() {
    _retry?.cancel();
    _probe?.cancel();
    _retrySeconds = 1;
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      if (_probe?.isActive == true) _probeOnAttach = true;
      _cancelRecovery();
    }
  }

  // Page lifetime is narrower than listener lifetime (e.g. the leaderboard).
  void attachPage() {
    if (++_pages != 1 || !permanentMilestones) return;
    if (_online && _probeOnAttach) _scheduleProbe();
    if (_online &&
        !needsRefresh &&
        _pendingRead == null &&
        port is AchievementRecoveryPort) {
      unawaited(refresh(check: true));
    }
    _expiry = Timer.periodic(const Duration(minutes: 2), (_) {
      if (!_online ||
          !hasListeners ||
          _pendingRead != null ||
          _invalidResult ||
          _retry?.isActive == true) {
        return;
      }
      if (port is AchievementRecoveryPort) {
        unawaited(refresh(check: true));
      } else if (needsRefresh) {
        unawaited(ensureLoaded());
      }
    });
  }

  void detachPage() {
    if (--_pages == 0) _expiry?.cancel();
  }

  void recover() {
    if (!_online || !permanentMilestones) return;
    if (!hasListeners) {
      _probeOnAttach = true;
      _stale = true;
      return;
    }
    if (_probe?.isActive == true && !_invalidResult) return;
    _scheduleProbe();
    _contentChanged(local: true);
  }

  void _scheduleProbe() {
    _probeOnAttach = false;
    _probe?.cancel();
    _probe = Timer(const Duration(seconds: 3), () {
      if (!_online ||
          !hasListeners ||
          _invalidResult ||
          _retry?.isActive == true) {
        return;
      }
      if (_pendingRead != null) {
        _queue(local: true);
      } else if (port is AchievementRecoveryPort) {
        unawaited(refresh(check: true));
      }
    });
  }

  void _queue({required bool local}) {
    _queuedLocal = local && (!_refreshQueued || _queuedLocal);
    _refreshQueued = true;
  }

  void _scheduleRetry() {
    if (!_online ||
        !hasListeners ||
        _refreshQueued ||
        _retry?.isActive == true) {
      return;
    }
    final scope = _scope;
    _retry = Timer(Duration(seconds: _retrySeconds), () {
      if (_online && hasListeners && _scope == scope && _pendingRead == null) {
        unawaited(refresh());
      }
    });
    _retrySeconds = (_retrySeconds * 2).clamp(1, 30);
  }

  bool get canRefresh {
    final current = account.value;
    final control = mode;
    final offline =
        control != null &&
        !control.failed &&
        control.snapshot.isOffline &&
        control.snapshot.offlineAccount != null;
    final retained =
        current.hasRetainedDisplayRead &&
        (control == null || !control.failed && control.allowsOnlineTraffic);
    final signedIn =
        current.isSignedIn ||
        current.sessionState == AccountSessionState.legacySignedIn;
    return !_disposed &&
        (offline ||
            retained ||
            signedIn && (control == null || control.allowsOnlineTraffic));
  }

  bool get needsRefresh =>
      !_disposed &&
      (_stale ||
          !value.isReady ||
          _readAt == null ||
          value.cachedAtUtc == null &&
              _clock().toUtc().difference(_readAt!) >= freshFor);

  Future<void> ensureLoaded() => _disposed
      ? Future.value()
      : _pendingRead ?? (needsRefresh ? refresh() : Future.value());

  void _onScopeChanged() {
    final resumed = _scope != null && !_wasOnline && _online;
    _wasOnline = _online;
    final next = achievementReadScope(account.value, mode);
    final base = achievementReadBaseScope(account.value, mode);
    final sameBase = base == _baseScope || _followsProvenModeGeneration;
    _baseScope = base;
    if (next == _scope) return;
    _cancelRecovery();
    _scope = next;
    _probeOnAttach = false;
    if (sameBase &&
        account.value.isSignedIn &&
        value.isReady &&
        value.cachedAtUtc == null &&
        _dataScope != null) {
      final reading = _pendingRead != null;
      ++_readEpoch;
      _pendingRead = null;
      _pendingScope = null;
      _dataScope = next;
      if (reading || _stale) {
        _stale = true;
        value = _retain(value, refreshing: true);
        if (!lazy || hasListeners) unawaited(refresh());
      }
      return;
    }
    if (_canHandoff) {
      ++_readEpoch;
      _pendingRead = null;
      _pendingScope = null;
      _dataScope = next;
      _stale = true;
      _refreshQueued = false;
      if (canRefresh && (!lazy || hasListeners)) {
        unawaited(refresh());
        return;
      }
      // The same proof can span both account generations and a mode recheck.
      final proof = account.value.displayHandoff!;
      final waitingFor = _handoffWaitProof;
      if (waitingFor != null &&
          (waitingFor.sourceGeneration != proof.sourceGeneration ||
              waitingFor.displayKey != proof.displayKey ||
              !waitingFor.matchesRoute(proof.route))) {
        _stopHandoffWait();
      }
      final generation = account.value.generation;
      if (_handoffTimedOut) {
        if (value.generation != generation) {
          value = _retain(value, generation: generation, failed: true);
        }
        return;
      }
      _waitForHandoff();
      value = _retain(value, generation: generation, refreshing: true);
      return;
    }
    _invalidate();
    if (resumed && permanentMilestones && port is AchievementRecoveryPort) {
      if (hasListeners) {
        _scheduleProbe();
      } else {
        _probeOnAttach = true;
      }
    }
  }

  bool get _followsProvenModeGeneration {
    final current = account.value;
    final proof = current.hasDisplayHandoff ? current.displayHandoff : null;
    return proof != null &&
        current.isSignedIn &&
        current.generation == proof.generation &&
        mode?.snapshot.scope == proof.generation &&
        _baseScope ==
            achievementReadBaseScope(
              current,
              mode,
              modeScope: proof.sourceGeneration,
            );
  }

  bool get _canHandoff {
    final current = account.value, source = _retainedDisplay;
    final proof = current.hasDisplayHandoff ? current.displayHandoff : null;
    return proof != null &&
        source != null &&
        value.isReady &&
        value.cachedAtUtc != null &&
        source.id == proof.displayKey &&
        source.generation == proof.sourceGeneration &&
        (_reconcilingMode(proof, source.mode) ||
            (mode == null || !mode!.failed && mode!.allowsOnlineTraffic) &&
                (source.mode == achievementModeScope(mode) ||
                    (mode?.snapshot.scope == proof.generation &&
                        source.mode ==
                            achievementModeScope(
                              mode,
                              scope: proof.sourceGeneration,
                            ))));
  }

  bool _reconcilingMode(AccountDisplayHandoff proof, Object previousMode) {
    final control = mode;
    final continuity = control is ConnectionModeDisplayContinuitySource
        ? (control as ConnectionModeDisplayContinuitySource).displayContinuity
        : null;
    return control != null &&
        !control.failed &&
        control.snapshot.state == ConnectionModeState.unavailable &&
        continuity != null &&
        continuity.sourceGeneration == proof.sourceGeneration &&
        continuity.generation == proof.generation &&
        previousMode ==
            achievementModeScope(
              control,
              snapshot: ConnectionModeSnapshot(
                scope: continuity.sourceGeneration,
                revision: continuity.revision,
                state: ConnectionModeState.online,
              ),
            );
  }

  AchievementCollection _empty() => AchievementCollection(
    generation: account.value.generation,
    status: canRefresh
        ? AchievementCollectionStatus.loading
        // Not signed in: syncing needs an account, so ask to sign in (12-02 wording).
        : mode?.snapshot.state == ConnectionModeState.local
        ? AchievementCollectionStatus.signedOut
        : mode != null && !mode!.allowsOnlineTraffic
        ? AchievementCollectionStatus.unavailable
        : switch (account.value.sessionState) {
            AccountSessionState.loading => AchievementCollectionStatus.loading,
            AccountSessionState.signedOut ||
            AccountSessionState.reauthorizationRequired =>
              AchievementCollectionStatus.signedOut,
            _ => AchievementCollectionStatus.unavailable,
          },
  );

  void _invalidate() {
    if (_disposed) return;
    _cancelRecovery();
    _probeOnAttach = false;
    _invalidResult = false;
    ++_readEpoch;
    _pendingRead = null;
    _pendingScope = null;
    _dataScope = null;
    _retainedDisplay = null;
    _readAt = null;
    _stale = true;
    _refreshQueued = false;
    _stopHandoffWait();
    value = _empty();
    if (!lazy || hasListeners) unawaited(refresh());
  }

  void _contentChanged({bool local = false}) {
    if (_disposed) return;
    _stale = true;
    if (_pendingRead != null) {
      _queue(local: local);
    } else if (!lazy || hasListeners) {
      unawaited(refresh(local: local));
    }
  }

  /// Starts the capped wait once. Background refreshes during the same wait
  /// keep its deadline; only an explicit retry ([refresh] with `user`) or a
  /// new handoff starts a fresh one.
  void _waitForHandoff({bool restart = false}) {
    if (!restart && (_handoffWait?.isActive ?? false)) return;
    _handoffWait?.cancel();
    _handoffWaitProof = account.value.displayHandoff;
    _handoffTimedOut = false;
    _handoffWait = Timer(handoffTimeout, () {
      if (_disposed || canRefresh) return;
      if (!value.isReady || !value.isRefreshing) return;
      _handoffTimedOut = true;
      value = _retain(value, failed: true);
    });
  }

  void _stopHandoffWait() {
    _handoffWait?.cancel();
    _handoffWait = null;
    _handoffWaitProof = null;
    _handoffTimedOut = false;
  }

  /// [user]: the person asked (refresh or retry); background refreshes leave
  /// a timed-out handoff wait as it is.
  Future<void> refresh({
    bool user = false,
    bool local = false,
    bool check = false,
  }) {
    if (_disposed) return Future.value();
    final scope = achievementReadScope(account.value, mode);
    if (_pendingRead != null && _pendingScope == scope) return _pendingRead!;
    _retry?.cancel();
    final epoch = ++_readEpoch;
    if (!canRefresh) {
      if (_canHandoff) {
        if (_handoffTimedOut && !user) return Future.value();
        _waitForHandoff(restart: user);
        value = _retain(
          value,
          generation: account.value.generation,
          refreshing: true,
        );
        return Future.value();
      }
      _stopHandoffWait();
      _dataScope = null;
      _readAt = null;
      value = _empty();
      return Future.value();
    }
    _stopHandoffWait();
    final previous = value.isReady && _dataScope == scope ? value : null;
    if (!check) {
      value = previous == null
          ? AchievementCollection(
              generation: account.value.generation,
              status: AchievementCollectionStatus.loading,
            )
          : _retain(
              previous,
              generation: account.value.generation,
              refreshing: true,
              failed: previous.refreshFailed,
            );
    }
    final task = _read(
      scope,
      epoch,
      account.value.generation,
      previous,
      local: (local || check) && _online && permanentMilestones,
      revision: check ? previous?.revision ?? 0 : 0,
    );
    _pendingScope = scope;
    _pendingRead = task;
    unawaited(
      task.then((_) {
        if (_disposed || !identical(_pendingRead, task)) return;
        _pendingRead = null;
        _pendingScope = null;
        if (_refreshQueued) {
          _refreshQueued = false;
          _stale = true;
          if (!lazy || hasListeners) unawaited(refresh(local: _queuedLocal));
        }
      }),
    );
    return task;
  }

  Future<void> _read(
    Object scope,
    int epoch,
    int generation,
    AchievementCollection? previous, {
    required bool local,
    required int revision,
  }) async {
    AchievementCollection? result;
    try {
      final source = port;
      result = local && source is AchievementRecoveryPort
          ? await (source as AchievementRecoveryPort).readLocal(
              generation: generation,
              revision: revision,
            )
          : await port.read(generation: generation);
    } on TimeoutException {
      result = AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.unavailable,
        transientFailure: true,
      );
    } catch (_) {
      result = AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.unavailable,
      );
    }
    if (_disposed ||
        epoch != _readEpoch ||
        achievementReadScope(account.value, mode) != scope) {
      return;
    }
    if (result == null) return;
    final retry =
        result.generation == generation &&
        (result.isReady ? result.refreshFailed : result.transientFailure);
    _invalidResult =
        !retry && (!result.isReady || result.generation != generation);
    if (!retry) _retrySeconds = 1;
    if (result.generation == generation && result.isReady) {
      final id = account.value.hasRetainedDisplayRead
          ? account.value.retainedReadId
          : null;
      _retainedDisplay =
          result.cachedAtUtc != null &&
              id != null &&
              (mode == null || !mode!.failed && mode!.allowsOnlineTraffic)
          ? (generation: generation, id: id, mode: achievementModeScope(mode))
          : null;
      _dataScope = scope;
      _readAt = _clock().toUtc();
      _stale = _refreshQueued || retry;
      value = AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        // These are permanent server-confirmed milestones for this exact
        // account scope, not grants inferred from local game evidence.
        earnedAt: permanentMilestones
            ? {...result.earnedAt, ...?previous?.earnedAt}
            : result.earnedAt,
        rarityState: result.rarityState,
        percentages: result.percentages,
        tiers: result.tiers,
        contractRecords: result.contractRecords,
        completedContracts: result.completedContracts,
        catalog: result.catalog,
        ownedIds: result.ownedIds,
        progress: permanentMilestones
            ? _mergeProgress(previous?.progress, result.progress)
            : result.progress,
        cachedAtUtc: result.cachedAtUtc,
        synchronizedAtUtc:
            result.synchronizedAtUtc ?? result.cachedAtUtc ?? _readAt,
        revision: result.revision,
        refreshFailed: result.refreshFailed,
      );
    } else if (result.generation == generation &&
        result.status == AchievementCollectionStatus.unavailable &&
        previous != null &&
        (permanentMilestones || result.transientFailure)) {
      _stale = true;
      value = _retain(previous, generation: generation, failed: true);
    } else {
      _retainedDisplay = null;
      _dataScope = null;
      _readAt = null;
      _stale = true;
      value = AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.unavailable,
      );
    }
    if (retry && epoch == _readEpoch) _scheduleRetry();
  }

  static Map<String, num>? _mergeProgress(
    Map<String, num>? previous,
    Map<String, num>? next,
  ) {
    if (previous == null && next == null) return null;
    final merged = {...?previous};
    for (final entry in (next ?? const <String, int>{}).entries) {
      if (!merged.containsKey(entry.key) || entry.value > merged[entry.key]!) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  AchievementCollection _retain(
    AchievementCollection previous, {
    bool refreshing = false,
    bool failed = false,
    int? generation,
  }) => AchievementCollection(
    generation: generation ?? previous.generation,
    status: AchievementCollectionStatus.ready,
    earnedAt: previous.earnedAt,
    catalog: previous.catalog,
    ownedIds: previous.ownedIds,
    unknownIds: previous.unknownIds,
    progress: previous.progress,
    completedContracts: previous.completedContracts,
    rarityState: previous.rarityState,
    percentages: previous.percentages,
    tiers: previous.tiers,
    contractRecords: previous.contractRecords,
    cachedAtUtc: previous.cachedAtUtc,
    synchronizedAtUtc: previous.synchronizedAtUtc,
    isRefreshing: refreshing,
    revision: previous.revision,
    refreshFailed: failed,
  );

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelRecovery();
    _expiry?.cancel();
    unawaited(_recoveries?.cancel());
    _handoffWait?.cancel();
    ++_readEpoch;
    account.removeListener(_onScopeChanged);
    mode?.removeListener(_onScopeChanged);
    unawaited(_invalidations?.cancel());
    unawaited(_changes?.cancel());
    super.dispose();
  }
}

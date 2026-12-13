import 'dart:async';

import '../../features/communities/community_hangar_sharing_port.dart';
import '../../features/settings/community_join_hangar_choice.dart';
import '../../features/settings/community_sharing.dart';
import '../../features/settings/event_sharing_controller.dart';
import '../../features/settings/event_save_settlement.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../features/settings/local_privacy_controller.dart';
import 'community_join_pending_store.dart';
import 'community_event_retry_settlement.dart';
import 'community_sharing_explicit_save.dart';

(String, String) communityJoinMembership(CommunitySharingTarget target) =>
    (target.code.toLowerCase(), target.joinedAt);

/// Persists incomplete join choices and serializes retries per membership and lane.
final class CommunitySharingRecovery {
  CommunitySharingRecovery({
    required this.privacy,
    required this.ready,
    required this.hangarSharing,
    required this.accountKey,
    required this.pendingStore,
    required this.eventController,
    required this.readOwner,
    required this.acceptOwner,
    required this.currentOwner,
    this.sessionGeneration,
    required this.isDisposed,
    required this.promptMembership,
    required this.onChanged,
    required this.defaultAllowed,
  });
  final LocalPrivacyController privacy;
  final bool Function() ready;
  final CommunityHangarSharingPort? hangarSharing;
  final String? Function()? accountKey;
  final CommunityJoinPendingStore? pendingStore;
  final EventSharingController? eventController;
  final Future<String?> Function() readOwner;
  final bool Function(String) acceptOwner;
  final String? Function() currentOwner;
  final int? Function()? sessionGeneration;
  final bool Function() isDisposed;
  final (String, String)? Function() promptMembership;
  final void Function() onChanged;
  final bool Function(CommunitySharingTarget) defaultAllowed;
  String? get _owner => currentOwner();
  bool get _disposed => isDisposed();
  final PendingJoinChoices _savedPending = {};
  final _eventBases = <(String, String), EventSaveBasis?>{};
  bool restorePending = true;
  final _retries =
      <
        ((String, String), String),
        (CommunitySharingTarget, Future<bool> Function())
      >{};
  Timer? _retryTimer;
  bool _retrying = false;
  final _inFlight =
      <(CommunityExplicitSaveScope, (String, String)), Future<bool>>{};
  late final _explicit = CommunitySharingExplicitSave(
    privacy: privacy,
    accountKey: accountKey,
    sessionGeneration: sessionGeneration,
    readOwner: readOwner,
    acceptOwner: acceptOwner,
    currentOwner: currentOwner,
    isDisposed: isDisposed,
    retryFlights: (scope) => [
      for (final entry in _inFlight.entries)
        if (entry.key.$1 == scope) entry.value,
    ],
    scheduleRetry: scheduleRetry,
    hasMembership: hasMembership,
    prunePending: prunePending,
    settleLane: _settleExplicitLane,
    hangarSharing: hangarSharing,
    invalidateEvents: (owner, targets) {
      if (_owner != owner) return;
      for (final target in targets) {
        if (!mayInvalidateEventPending(this, target)) continue;
        final key = communityJoinMembership(target);
        _retries.remove((key, 'events'));
        _eventBases.remove(key);
        final remaining = _savedPending[key]?.without('events');
        if (remaining == null || remaining.isEmpty) {
          _savedPending.remove(key);
        } else {
          _savedPending[key] = remaining;
        }
      }
      persistPending(owner);
      scheduleRetry();
      onChanged();
    },
  );
  CommunityExplicitSaveScope _scope(String owner, String lane) =>
      (owner, sessionGeneration?.call(), lane);
  bool _current(CommunityExplicitSaveScope scope) =>
      !_disposed &&
      (_owner == null || _owner == scope.$1) &&
      _scope(scope.$1, scope.$3) == scope;
  PendingJoinChoice? pendingChoice((String, String) membership) =>
      _savedPending[membership];
  bool isRecovered((String, String) membership) {
    final choice = _savedPending[membership];
    if (choice == null ||
        choice.scopeFields == 0 ||
        hasScopeRetry(membership)) {
      return false;
    }
    return choice.isPositive('scope') ||
        ['events', 'hangar'].any(
          (lane) =>
              choice.isPositive(lane) &&
              !_retries.containsKey((membership, lane)),
        );
  }

  EventSaveBasis? eventBasisFor((String, String) key) => _eventBases[key];
  bool hasScopeRetry((String, String) membership) =>
      _retries.containsKey((membership, 'scope'));
  bool hasRetry((String, String) membership) =>
      _retries.keys.any((key) => key.$1 == membership);
  void readInitialPending(String owner) {
    final stored = pendingStore?.read(owner, removeDifferentOwner: false);
    if (stored != null) restorePendingEventChoices(_savedPending, _eventBases, stored);
  }

  void clearPending() {
    _savedPending.clear();
    _eventBases.clear();
    _explicit.clearIntents();
    restorePending = true;
  }
  void clearRetries() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retries.clear();
  }

  void dispose() => clearRetries();
  bool hasMembership(CommunitySharingTarget target) =>
      !privacy.communityTargetsFailed &&
      (privacy.communityTargets?.communities.any(
            (row) =>
                communityJoinMembership(row) == communityJoinMembership(target),
          ) ??
          false);
  void prunePending() {
    final owner = _owner;
    final targets = privacy.communityTargets;
    if (owner == null || targets == null || privacy.communityTargetsFailed) {
      return;
    }
    final current = targets.communities.map(communityJoinMembership).toSet();
    if (_savedPending.keys.every(current.contains)) return;
    _savedPending.removeWhere((key, _) => !current.contains(key));
    _retries.removeWhere((key, _) => !current.contains(key.$1));
    persistPending(owner);
  }

  void persistPending(String owner) {
    final store = pendingStore;
    if (_disposed || owner != _owner || store == null) return;
    store.replace(owner, _savedPending);
  }

  Future<EventSaveOutcome> saveExplicitEvents(
    String ownerKey,
    Map<CommunitySharingTarget, EventSharingChoice?> choices,
    Future<EventSaveOutcome> Function(void Function(int), bool Function()) save,
  ) => saveEventsWithTermination(this, _explicit, ownerKey, choices, save);
  Future<HangarExplicitSave> captureHangarSave() =>
      _explicit.captureHangarSave();
  void rememberPending(
    String owner,
    CommunitySharingTarget target,
    PendingJoinChoice choice, {
    EventSaveBasis? eventBasis,
    bool eventBasisCaptured = false,
  }) {
    if (_disposed || _owner != owner || !hasMembership(target)) return;
    final key = communityJoinMembership(target);
    rememberPendingEventBasis(_eventBases, key, choice, eventBasis, captured: eventBasisCaptured);
    if (choice.isEmpty) {
      _savedPending.remove(key);
    } else {
      _savedPending[key] = choice;
    }
    persistPending(owner);
  }

  Future<void> restore(String owner) async {
    final store = pendingStore;
    final targets = privacy.communityTargets;
    if (store == null ||
        !restorePending ||
        targets == null ||
        privacy.communityTargetsFailed ||
        privacy.savedSettings == null) {
      return;
    }
    restorePending = false;
    final stored = store.read(owner);
    restorePendingEventChoices(_savedPending, _eventBases, stored);
    prunePending();
    for (final target in targets.communities) {
      final key = communityJoinMembership(target);
      final choice = _savedPending[key];
      if (choice == null) continue;
      if (!await check(owner, target)) {
        if (!_disposed && _owner == owner) restorePending = true;
        return;
      }
      if (choice.scopeFields == 0 && !hasScopeRetry(key)) {
        await saveScope(
          owner,
          target,
          target.choice(fields: 0),
          recovering: true,
        );
      } else {
        await _resumeAfterScope(owner, target);
      }
    }
  }

  bool _scopeSaved(CommunitySharingTarget target) =>
      _savedPending[communityJoinMembership(target)]?.scopeFields == null &&
      privacy.savedSettings?.communities?.any(target.matches) == true;
  bool _hangarScopeReady(CommunitySharingTarget target) {
    final pending = _savedPending[communityJoinMembership(target)];
    // An explicit refusal can narrow hangar sharing without a joined scope.
    return _scopeSaved(target) ||
        pending != null &&
            pending.scopeFields == null &&
            pending.explicitHangar &&
            pending.hangar == false;
  }

  Future<void> _resumeAfterScope(
    String owner,
    CommunitySharingTarget target, {
    bool defer = false,
  }) async {
    final key = communityJoinMembership(target);
    final choice = _savedPending[key];
    if (choice == null) return;
    if (_scopeSaved(target) &&
        choice.events != null &&
        !choice.isPositive('events') &&
        eventController != null &&
        !_retries.containsKey((key, 'events')) &&
        !_explicit.isSaving(_scope(owner, 'events'))) {
      await saveEvents(owner, target, choice.events!, defer: defer);
    }
    if (_hangarScopeReady(target) &&
        choice.hangar == false &&
        hangarSharing?.hangarSharingAvailable == true &&
        !_retries.containsKey((key, 'hangar')) &&
        !_explicit.isSaving(_scope(owner, 'hangar'))) {
      await saveHangar(owner, target, false, defer: defer);
    }
  }

  Future<bool> saveEvents(
    String owner,
    CommunitySharingTarget target,
    EventSharingChoice choice, {
    bool automatic = false,
    bool defer = false,
  }) {
    final basis = pendingEventBasis(
      _eventBases,
      eventController,
      target,
      choice,
    );
    return _saveOrRetry(
      owner,
      target,
      'events',
      (current) async {
        final key = communityJoinMembership(target);
        if (_savedPending[key]?.events != choice) return true;
        if (!_scopeSaved(target)) return false;
        final publicationRevision = automatic ? privacy.revision : null;
        bool canDefault() =>
            !automatic ||
            privacy.revision == publicationRevision && defaultAllowed(target);
        final bool saved;
        if (!automatic) {
          // Join saves can arrive while the event controller is still loading.
          // Await authority before entering settlement's snapshot-based path.
          await eventController!.refresh();
          if (!current()) return false;
          final attempt = EventSaveAttempt();
          final outcome = await eventController!.saveChoicesOutcome(
            {target.code: choice},
            originalMemberships: {target.code: target.joinedAt},
            attempt: attempt,
            conflictTermination: () =>
                captureEventTermination(this, owner, [target]),
            conflictCurrent: eventConflictCurrent(this, owner, target),
            basis: basis == null
                ? null
                : EventSaveBasis(
                    revision: basis.revision,
                    memberships: basis.memberships,
                    choices: basis.choices,
                    edits: {target.code: choice},
                    revisions: basis.revisions,
                  ),
            retryCurrent: () =>
                current() &&
                _savedPending[key]?.events == choice &&
                hasMembership(target),
            retryObserveRevision: choice.effectiveTypes == 0
                ? (revision) =>
                      _rememberVersion(owner, target, eventRevision: revision)
                : null,
            recoveredWithoutBasis: basis == null,
            recoveredRevision: _savedPending[key]?.eventRevision,
            omitUnconfirmedCommunities: true,
          );
          if (outcome == EventSaveOutcome.conflict) {
            _explicit.invalidateEventScopes(owner, [target]);
            return false;
          }
          if (outcome == EventSaveOutcome.stale) {
            if (current()) _retries.remove((key, 'events'));
            return false;
          }
          if (outcome == EventSaveOutcome.failed && attempt.conflict) {
            final pending = _savedPending[key];
            _explicit.invalidateEventScopes(owner, [target]);
            retainNarrowedEventRetry(
              this,
              owner,
              target,
              pending,
              attempt.edits[target.code],
              attempt.revision,
            );
            return false;
          }
          saved = outcome == EventSaveOutcome.saved;
        } else {
          saved = await eventController!.saveJoinedCommunityChoice(
            target,
            choice,
            preserveExisting: automatic, basisRevision: basis?.basisRevision,
            membershipCurrent: () async =>
                await check(owner, target) &&
                current() &&
                _savedPending[key]?.events == choice &&
                canDefault(),
            acceptRevision: choice.effectiveTypes != 0
                ? null
                : (revision) =>
                      _rememberVersion(owner, target, eventRevision: revision),
            beforeWrite: () =>
                current() &&
                _savedPending[key]?.events == choice &&
                canDefault(),
            expectedPublicationRevision: publicationRevision,
          );
        }
        final confirmed = saved && await check(owner, target) && current();
        final pending = _savedPending[key];
        if (confirmed &&
            pending?.events == choice &&
            !_explicit.hasIntent(owner, 'events', key.$1)) {
          rememberPending(owner, target, pending!.without('events'));
        }
        return confirmed;
      },
      automatic: automatic,
      defer: defer,
    );
  }

  Future<bool> saveHangar(
    String owner,
    CommunitySharingTarget target,
    bool choice, {
    bool automatic = false,
    bool defer = false,
  }) => _saveOrRetry(
    owner,
    target,
    'hangar',
    (current) async {
      final key = communityJoinMembership(target);
      if (_savedPending[key]?.hangar != choice) return true;
      if (!_hangarScopeReady(target)) return false;
      final saved = await saveJoinedCommunityHangarChoice(
        port: hangarSharing!,
        target: target,
        share: choice,
        membershipCurrent: () async =>
            await check(owner, target) &&
            current() &&
            _savedPending[key]?.hangar == choice &&
            (!automatic || defaultAllowed(target)),
        acceptVersion: choice
            ? null
            : (version) =>
                  _rememberVersion(owner, target, hangarVersion: version),
      );
      final pending = _savedPending[key];
      if (saved &&
          current() &&
          pending?.hangar == choice &&
          !_explicit.hasIntent(owner, 'hangar', key.$1)) {
        rememberPending(owner, target, pending!.without('hangar'));
      }
      return saved;
    },
    automatic: automatic,
    defer: defer,
  );
  bool _rememberVersion(
    String owner,
    CommunitySharingTarget target, {
    int? eventRevision,
    String? hangarVersion,
  }) {
    final pending = _savedPending[communityJoinMembership(target)];
    if (pending == null) return false;
    // Refusals survive unrelated writes. Each attempt reads fresh authority
    // and rechecks the membership before resubmitting the same narrowing intent.
    rememberPending(
      owner,
      target,
      PendingJoinChoice(
        scopeFields: pending.scopeFields,
        events: pending.events,
        hangar: pending.hangar,
        eventRevision: eventRevision ?? pending.eventRevision,
        hangarVersion: hangarVersion ?? pending.hangarVersion,
        automatic: pending.automatic,
        explicitEvents: pending.explicitEvents,
        explicitHangar: pending.explicitHangar,
      ),
    );
    return true;
  }

  Future<bool> check(String owner, CommunitySharingTarget target) async {
    if (_disposed || !ready()) return false;
    final epoch = privacy.scopeEpoch;
    final active = await readOwner();
    if (_disposed ||
        active == null ||
        !acceptOwner(active) ||
        owner != active ||
        !ready() ||
        epoch != privacy.scopeEpoch) {
      return false;
    }
    return hasMembership(target);
  }

  Future<bool> _saveOrRetry(
    String owner,
    CommunitySharingTarget target,
    String lane,
    Future<bool> Function(bool Function() current) save, {
    bool automatic = false,
    bool defer = false,
  }) async {
    if (_disposed || _owner != owner) return false;
    final key = (communityJoinMembership(target), lane);
    final scope = _scope(owner, lane);
    final eventVersion = _explicit.eventVersion(owner, target);
    Object? laneChoice(PendingJoinChoice? choice) => switch (lane) {
      'scope' => choice?.scopeFields,
      'events' => choice?.events,
      'hangar' => choice?.hangar,
      _ => null,
    };
    final queued = _savedPending[key.$1];
    final submitted = laneChoice(queued);
    if (submitted == null) return true;
    final positive = queued!.isPositive(lane);
    if (positive && defer) {
      onChanged();
      return false;
    }
    late final (CommunitySharingTarget, Future<bool> Function()) pending;
    Future<bool> attempt() async {
      if (lane == 'events' &&
          eventVersion != _explicit.eventVersion(owner, target)) {
        if (_retries[key] == pending) _retries.remove(key);
        return false;
      }
      final attemptScope = _scope(owner, lane);
      final epoch = privacy.scopeEpoch;
      bool current() =>
          _current(attemptScope) &&
          (lane != 'events' ||
              eventVersion == _explicit.eventVersion(owner, target)) &&
          _owner == owner &&
          epoch == privacy.scopeEpoch &&
          _retries[key] == pending &&
          laneChoice(_savedPending[key.$1]) == submitted;
      if (!current()) return false;
      try {
        if (!await privacy.refreshCommunityTargets()) return false;
        if (!await check(owner, target) || !current()) return false;
        if (automatic && !defaultAllowed(target)) return false;
        return await save(current);
      } on Object {
        return false;
      }
    }

    _retries[key] = pending = (target, attempt);
    if (defer) {
      scheduleRetry();
      return false;
    }
    final saved = await _runSave(scope, key, pending);
    if ((saved || positive || _owner != owner) && _retries[key] == pending) {
      _retries.remove(key);
    }
    scheduleRetry();
    onChanged();
    return saved;
  }

  Future<bool> _runSave(
    CommunityExplicitSaveScope scope,
    ((String, String), String) key,
    (CommunitySharingTarget, Future<bool> Function()) pending,
  ) async {
    final flight = (scope, key.$1);
    var previous = _inFlight[flight];
    while (previous != null) {
      await previous;
      previous = _inFlight[flight];
    }
    if (!_current(scope) ||
        _explicit.isSaving(scope) ||
        _retries[key] != pending) {
      return false;
    }
    final task = pending.$2();
    _inFlight[flight] = task;
    try {
      return await task;
    } finally {
      if (identical(_inFlight[flight], task)) _inFlight.remove(flight);
    }
  }

  void scheduleRetry() {
    if (_disposed ||
        !_retries.keys.any(
          (key) => _savedPending[key.$1]?.isPositive(key.$2) == false,
        )) {
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    _retryTimer ??= Timer(const Duration(seconds: 5), _retry);
  }

  Future<void> _retry() async {
    _retryTimer = null;
    if (_disposed || _retrying || _retries.isEmpty) return;
    final currentOwner = _owner;
    if (currentOwner != null &&
        _retries.keys.every(
          (key) => _explicit.isSaving(_scope(currentOwner, key.$2)),
        )) {
      return;
    }
    if (!ready()) {
      scheduleRetry();
      return;
    }
    _retrying = true;
    try {
      final epoch = privacy.scopeEpoch;
      final owner = await readOwner();
      if (_disposed ||
          epoch != privacy.scopeEpoch ||
          owner == null ||
          !acceptOwner(owner)) {
        return;
      }
      if (!await privacy.refreshCommunityTargets()) return;
      if (_disposed || epoch != privacy.scopeEpoch || _owner != owner) return;
      prunePending();
      for (final entry in _retries.entries.toList()) {
        final scope = _scope(owner, entry.key.$2);
        if (_disposed ||
            epoch != privacy.scopeEpoch ||
            _owner != owner ||
            _retries[entry.key] != entry.value ||
            _explicit.isSaving(scope) ||
            _inFlight.containsKey((scope, entry.key.$1)) ||
            _savedPending[entry.key.$1]?.isPositive(entry.key.$2) == true ||
            (isRecovered(entry.key.$1) && promptMembership() == entry.key.$1)) {
          continue;
        }
        final (target, _) = entry.value;
        if (await _runSave(scope, entry.key, entry.value) &&
            _retries[entry.key] == entry.value) {
          _retries.remove(entry.key);
          if (entry.key.$2 == 'scope') {
            await _resumeAfterScope(owner, target);
          }
        }
      }
    } finally {
      _retrying = false;
      scheduleRetry();
      onChanged();
    }
  }

  Future<bool> saveScope(
    String owner,
    CommunitySharingTarget target,
    CommunitySharingScope scope, {
    bool automatic = false,
    bool recovering = false,
  }) async {
    if (_owner != owner || !hasMembership(target) || !target.matches(scope)) {
      return false;
    }
    final key = communityJoinMembership(target);
    final previous = _savedPending[key];
    rememberPending(
      owner,
      target,
      PendingJoinChoice(
        scopeFields: scope.fields,
        events: previous?.events,
        hangar: previous?.hangar,
        eventRevision: previous?.eventRevision,
        hangarVersion: previous?.hangarVersion,
        automatic: previous?.automatic ?? automatic,
        explicitEvents: previous?.explicitEvents ?? false,
        explicitHangar: previous?.explicitHangar ?? false,
      ),
    );
    final saved = await _saveOrRetry(owner, target, 'scope', (current) async {
      final saved = await _writeScope(
        owner,
        target,
        scope,
        automatic: automatic,
      );
      final confirmed =
          saved &&
          await check(owner, target) &&
          current() &&
          privacy.savedSettings?.communities?.any(
                (item) => target.matches(item) && item.fields == scope.fields,
              ) ==
              true;
      final pending = _savedPending[key];
      if (confirmed && pending != null) {
        rememberPending(owner, target, pending.without('scope'));
      }
      return confirmed;
    }, automatic: automatic);
    if (saved && recovering) await _resumeAfterScope(owner, target);
    return saved;
  }

  Future<bool> _writeScope(
    String owner,
    CommunitySharingTarget target,
    CommunitySharingScope scope, {
    required bool automatic,
  }) async {
    final epoch = privacy.scopeEpoch;
    if (privacy.needsReload) await privacy.refresh();
    if (_disposed ||
        !ready() ||
        epoch != privacy.scopeEpoch ||
        !hasMembership(target) ||
        !privacy.canEdit ||
        automatic && (!defaultAllowed(target) || privacy.dirty)) {
      return false;
    }
    final saved = privacy.savedSettings?.communities
        ?.where(target.matches)
        .firstOrNull;
    if (saved?.fields == scope.fields || automatic && saved != null) {
      persistPending(owner);
      return true;
    }
    final defaultRevision = automatic ? privacy.revision : null;
    final wasDirty = privacy.dirty;
    if (privacy.draft?.communities == null) privacy.enableCommunityChoices();
    if (!privacy.editCommunity(
      saved?.copyWith(fields: scope.fields) ?? scope,
    )) {
      return false;
    }
    final staged = privacy.draft;
    final result = await privacy.save(
      onlyCommunity: target.code,
      defaultAuthority: defaultRevision == null
          ? null
          : (
              revision: defaultRevision,
              membershipCurrent: () => check(owner, target),
            ),
      onLocalCommitted: () => persistPending(owner),
    );
    if (!result && !wasDirty && identical(privacy.draft, staged)) {
      privacy.discard();
    }
    return result;
  }

  void _settleExplicitLane(
    String owner,
    String lane,
    bool saved, {
    required CommunitySharingTarget target,
    required bool onlyIfPending,
    EventSharingChoice? events,
    int? eventRevision,
    EventSaveBasis? eventBasis,
    bool? hangar,
    String? hangarVersion,
  }) {
    if (_owner != owner) return;
    final key = communityJoinMembership(target);
    final previous = _savedPending[key] ?? const PendingJoinChoice();
    if (onlyIfPending && !previous.isPositive(lane)) {
      final closed = lane == 'hangar'
          ? hangar == false
          : events?.effectiveTypes == 0;
      if (!saved || !closed) return;
    }
    if ((lane == 'events'
            ? previous.events == null
            : previous.hangar == null) &&
        (saved || onlyIfPending)) {
      return;
    }
    if (!privacy.communityTargetsFailed &&
        privacy.communityTargets != null &&
        !hasMembership(target)) {
      prunePending();
      return;
    }
    final remaining = previous.without(lane);
    if (lane == 'events') {
      _eventBases.remove(key);
      if (!saved && eventBasis != null) _eventBases[key] = eventBasis;
    }
    final next = saved
        ? remaining
        : PendingJoinChoice(
            scopeFields: remaining.scopeFields,
            events: events ?? remaining.events,
            eventRevision: events?.effectiveTypes == 0
                ? eventRevision
                : remaining.eventRevision,
            hangar: hangar ?? remaining.hangar,
            hangarVersion: hangar == false
                ? hangarVersion
                : remaining.hangarVersion,
            automatic: previous.automatic,
            explicitEvents: events != null || remaining.explicitEvents,
            explicitHangar: hangar != null || remaining.explicitHangar,
          );
    _retries.remove((key, lane));
    if (next.isEmpty) {
      _savedPending.remove(key);
    } else {
      _savedPending[key] = next;
    }
    persistPending(owner);
    if (!saved && !next.isEmpty) {
      if (events != null && eventController != null && _scopeSaved(target)) {
        unawaited(saveEvents(owner, target, events, defer: true));
      } else if (hangar != null &&
          hangarSharing != null &&
          _hangarScopeReady(target)) {
        unawaited(saveHangar(owner, target, hangar, defer: true));
      }
    }
    onChanged();
  }
}

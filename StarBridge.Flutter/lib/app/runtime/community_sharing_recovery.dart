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
import 'community_join_confirm.dart';
import 'community_join_pending_book.dart';
import 'community_unfinished_stops.dart';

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
    this.asksEvents = false,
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

  /// Activity can be shared here, though perhaps not just now.
  final bool asksEvents;
  bool get hasEvents => asksEvents || eventController != null;
  bool get hasHangar => hangarSharing != null;
  String? get _owner => currentOwner();
  bool get _disposed => isDisposed();
  late final book = JoinPendingBook(pendingStore, isOwner);
  PendingJoinChoices get _savedPending => book.choices;
  Map<(String, String), EventSaveBasis?> get _eventBases => book.bases;
  bool restorePending = true;
  final _retries =
      <
        ((String, String), String),
        (CommunitySharingTarget, Future<bool> Function())
      >{};
  final _stops = UnfinishedStops();
  late final _pace = RetryPace(_retry);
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
        // What he refused in the dialog stays until it is off.
        if (_ownConflict && !pendingShares(key, 'events')) continue;
        book.replace(key, _savedPending[key]?.without('events'));
      }
      persistPending(owner);
      scheduleRetry();
      onChanged();
    },
  );
  bool _ownConflict = false;
  void _outdateEvents(String owner, CommunitySharingTarget target) {
    _ownConflict = true;
    _explicit.invalidateEventScopes(owner, [target]);
    _ownConflict = false;
  }
  CommunityExplicitSaveScope _scope(String owner, String lane) =>
      (owner, sessionGeneration?.call(), lane);
  bool _current(CommunityExplicitSaveScope scope) =>
      !_disposed &&
      (_owner == null || _owner == scope.$1) &&
      _scope(scope.$1, scope.$3) == scope;
  PendingJoinChoice? pendingChoice((String, String) membership) =>
      _savedPending[membership];
  bool pendingShares((String, String) membership, String lane) =>
      _savedPending[membership]?.isPositive(lane) == true;

  /// Refused and not off yet, so it is tried again.
  bool refuses((String, String) membership, String lane) =>
      _savedPending[membership]?.of(lane) != null &&
      !pendingShares(membership, lane);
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

  /// Organizations where switching off has failed so far.
  ({List<String> shared, List<String> unknown}) get notStopped =>
      _stops.names(privacy, _savedPending);

  /// He has switched it on again since, so it is not switched off any more.
  bool _yields(
    String owner,
    CommunitySharingTarget target,
    String lane,
    Object? now, {
    required bool shared,
    bool fresh = true,
  }) {
    final key = communityJoinMembership(target);
    if (!_stops.reopened(key, lane, now, shared: shared, fresh: fresh)) {
      return false;
    }
    final pending = _savedPending[key];
    _retries.remove((key, lane));
    if (pending != null) rememberPending(owner, target, pending.without(lane));
    return true;
  }

  EventSaveBasis? eventBasisFor((String, String) key) => _eventBases[key];
  bool retries((String, String) membership, String lane) =>
      _retries.containsKey((membership, lane));
  bool hasScopeRetry((String, String) membership) =>
      retries(membership, 'scope');
  bool hasRetry((String, String) membership) =>
      _retries.keys.any((key) => key.$1 == membership);
  void readInitialPending(String owner) =>
      book.load(owner, removeDifferentOwner: false);

  void clearPending() {
    book.forget();
    _stops.clear();
    _explicit.clearIntents();
    restorePending = true;
  }
  void clearRetries() {
    _pace.stop();
    _retries.clear();
  }

  void dispose() => clearRetries();
  bool hasMembership(CommunitySharingTarget target) =>
      !privacy.communityTargetsFailed && _listed(target);

  /// In the last list there was, though it may not be readable now. Enough to
  /// keep a refusal, which is carried out once the list can be read.
  bool _listed(CommunitySharingTarget target) =>
      privacy.communityTargets?.communities.any(
        (row) =>
            communityJoinMembership(row) == communityJoinMembership(target),
      ) ==
      true;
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

  bool persistPending(String owner) => book.persist(owner);

  // One press of the dialog: see JoinConfirm.
  final _confirming = <(String, String)>{};
  int chosen((String, String) key, String lane) => book.chosen(key, lane);
  bool isChoosing(String owner, (String, String) key, String lane) =>
      _explicit.hasIntent(owner, lane, key.$1);
  bool isOwner(String owner) => !_disposed && _owner == owner;

  Future<T> confirming<T>((String, String) key, Future<T> Function() run) async {
    _confirming.add(key);
    try {
      return await run();
    } finally {
      _confirming.remove(key);
      final owner = _owner;
      if (owner != null) unawaited(resumeRefusals(owner));
    }
  }

  /// A try from before he pressed ends first.
  Future<void> idle((String, String) key) async {
    while (true) {
      final flight = _inFlight.entries
          .where((entry) => entry.key.$2 == key)
          .firstOrNull;
      if (flight == null) return;
      await flight.value;
    }
  }

  /// What is to be shared now is not switched off any more.
  void dropRetry((String, String) key, String lane) =>
      _retries.remove((key, lane));

  void settle(String owner, CommunitySharingTarget target, String lane) {
    final pending = _savedPending[communityJoinMembership(target)];
    if (pending != null) rememberPending(owner, target, pending.without(lane));
  }

  /// Takes up every refusal nobody is working on: written down by an earlier
  /// run, or unavailable until now.
  Future<void> resumeRefusals(String owner) async {
    if (!isOwner(owner) || restorePending || privacy.communityTargetsFailed) {
      return;
    }
    if (book.unwritten) persistPending(owner);
    scheduleRetry();
    for (final target
        in privacy.communityTargets?.communities ??
            const <CommunitySharingTarget>[]) {
      final key = communityJoinMembership(target);
      if (_confirming.contains(key)) continue;
      if (_savedPending[key]?.scopeFields == 0 && !hasScopeRetry(key)) {
        await refuseScope(owner, target);
      }
      if (!isOwner(owner)) return;
      if (!_confirming.contains(key)) await _resumeAfterScope(owner, target);
    }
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
    if (_disposed || _owner != owner) return;
    final key = communityJoinMembership(target);
    if (!hasMembership(target) && (choice.shares || !_listed(target))) return;
    rememberPendingEventBasis(_eventBases, key, choice, eventBasis, captured: eventBasisCaptured);
    book.replace(key, choice);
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
    restorePending = !book.load(owner);
    if (restorePending) return scheduleRetry();
    prunePending();
    await resumeRefusals(owner);
  }

  bool _scopeSaved(CommunitySharingTarget target) =>
      _savedPending[communityJoinMembership(target)]?.scopeFields == null &&
      privacy.savedSettings?.communities?.any(target.matches) == true;

  Future<void> _resumeAfterScope(
    String owner,
    CommunitySharingTarget target, {
    bool defer = false,
  }) async {
    final key = communityJoinMembership(target);
    final choice = _savedPending[key];
    if (choice == null) return;
    // Switching off does not wait for the four items.
    if (choice.events != null &&
        !choice.isPositive('events') &&
        eventController != null &&
        !_retries.containsKey((key, 'events')) &&
        !_explicit.isSaving(_scope(owner, 'events'))) {
      await saveEvents(owner, target, choice.events!, defer: defer);
    }
    if (choice.hangar == false &&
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
    bool defer = false,
    bool Function()? stands,
    bool Function(EventSharingChoice now)? opens,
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
        if (_savedPending[key]?.events != choice) return false;
        if (choice.effectiveTypes != 0 && !_scopeSaved(target)) return false;
          // Join saves can arrive while the event controller is still loading.
          // Await authority before entering settlement's snapshot-based path.
          await eventController!.refresh();
          if (!current()) return false;
          final now = activityChoice(eventController, target);
          if (choice.effectiveTypes == 0 &&
              now != null &&
              _yields(owner, target, 'events', now, shared: now.effectiveTypes != 0)) {
            return false;
          }
          if (opens != null) {
            if (now == null) return false;
            if (now == choice) {
              settle(owner, target, 'events');
              return true;
            }
            if (!opens(now)) return false;
          }
          final attempt = EventSaveAttempt();
          final chosen = _savedPending[key];
          final outcome = await eventController!.saveChoicesOutcome(
            {target.code: choice},
            originalMemberships: {target.code: target.joinedAt},
            attempt: attempt,
            conflictTermination: () =>
                captureEventTermination(this, owner, [target]),
            conflictCurrent: eventConflictCurrent(this, owner, target),
            basis: basis == null
                ? null
                : basisEditing(basis, {target.code: choice}),
            retryCurrent: () =>
                current() &&
                _savedPending[key]?.events == choice &&
                stands?.call() != false &&
                hasMembership(target),
            retryObserveRevision: choice.effectiveTypes == 0
                ? (revision) =>
                      book.read(owner, key, eventRevision: revision)
                : null,
            recoveredWithoutBasis: basis == null,
            recoveredRevision: _savedPending[key]?.eventRevision,
            omitUnconfirmedCommunities: true,
          );
          if (outcome == EventSaveOutcome.conflict) {
            _outdateEvents(owner, target);
            if (choice.effectiveTypes != 0 ||
                _owner != owner ||
                _explicit.hasIntent(owner, 'events', key.$1) ||
                pendingShares(key, 'events')) {
              return false;
            }
            final now = activityChoice(eventController, target);
            if (now?.effectiveTypes == 0) {
              settle(owner, target, 'events');
              return true;
            }
            if (now != null && _yields(owner, target, 'events', now, shared: true)) return false;
            // Still on, so switching it off is tried again.
            retainNarrowedEventRetry(this, owner, target, chosen, choice, null);
            return false;
          }
          if (outcome == EventSaveOutcome.stale) {
            if (current()) _retries.remove((key, 'events'));
            return false;
          }
          if (outcome == EventSaveOutcome.failed && attempt.conflict) {
            final pending = _savedPending[key];
            _outdateEvents(owner, target);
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
          final saved = outcome == EventSaveOutcome.saved;
        final confirmed = saved && await check(owner, target) && current();
        final pending = _savedPending[key];
        if (confirmed &&
            pending?.events == choice &&
            !_explicit.hasIntent(owner, 'events', key.$1)) {
          rememberPending(owner, target, pending!.without('events'));
        }
        return confirmed;
      },
      defer: defer,
    );
  }

  Future<bool> saveHangar(
    String owner,
    CommunitySharingTarget target,
    bool choice, {
    bool defer = false,
    bool Function(bool now)? opens,
  }) => _saveOrRetry(
    owner,
    target,
    'hangar',
    (current) async {
      final key = communityJoinMembership(target);
      if (_savedPending[key]?.hangar != choice) return false;
      if (choice && !_scopeSaved(target)) return false;
      bool? now;
      final saved = await saveJoinedCommunityHangarChoice(
        port: hangarSharing!,
        target: target,
        share: choice,
        observed: (shared) {
          now = shared;
          _stops.saw(key, 'hangar', shared);
        },
        membershipCurrent: () async =>
            await check(owner, target) &&
            current() &&
            _savedPending[key]?.hangar == choice,
        acceptVersion: choice
            ? (_) => opens?.call(now ?? false) ?? true
            : (version) => book.read(owner, key, hangarVersion: version),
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
    defer: defer,
  );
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
    bool defer = false,
  }) async {
    final key = (communityJoinMembership(target), lane);
    if (_disposed || _owner != owner) return false;
    final scope = _scope(owner, lane);
    final eventVersion = _explicit.eventVersion(owner, target);
    final queued = _savedPending[key.$1];
    final submitted = queued?.of(lane);
    if (submitted == null) return false; // Nothing here has been confirmed.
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
      if (lane == 'scope' && privacy.needsReload) await privacy.refresh();
      final attemptScope = _scope(owner, lane);
      final epoch = privacy.scopeEpoch;
      bool current() =>
          _current(attemptScope) &&
          (lane != 'events' ||
              eventVersion == _explicit.eventVersion(owner, target)) &&
          _owner == owner &&
          epoch == privacy.scopeEpoch &&
          _retries[key] == pending &&
          _savedPending[key.$1]?.of(lane) == submitted;
      if (!current()) return false;
      try {
        if (!await privacy.refreshCommunityTargets()) return false;
        if (!await check(owner, target) || !current()) return false;
        return await save(current);
      } on Object {
        return false;
      }
    }

    // Saved elsewhere meanwhile: read that, then once more.
    bool again() =>
        lane == 'scope' && privacy.needsReload && _retries[key] == pending;
    Future<bool> tries() async => await attempt() || again() && await attempt();
    _retries[key] = pending = (target, tries);
    if (defer) {
      scheduleRetry();
      return false;
    }
    _stops.begin(key.$1, lane);
    _pace.stop(); // Chosen just now, so not left for a slow round.
    final saved = await _runSave(scope, key, pending);
    if (!saved) _stops.failed(key.$1, lane);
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
        !book.unwritten && !_retries.keys.any(
          (key) => _savedPending[key.$1]?.isPositive(key.$2) == false,
        )) {
      _pace.stop();
      return;
    }
    _pace.start();
  }

  Future<void> _retry() async {
    if (_disposed || _retrying) return;
    final currentOwner = _owner;
    if (book.unwritten && currentOwner != null && persistPending(currentOwner)) {
      onChanged();
    }
    if (_retries.isEmpty) {
      if (book.unwritten) _pace.slower();
      return scheduleRetry();
    }
    if (currentOwner != null &&
        _retries.keys.every(
          (key) => _explicit.isSaving(_scope(currentOwner, key.$2)),
        )) {
      return;
    }
    _pace.slower();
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
      if (!await privacy.refreshCommunityTargets()) {
        _stops.nothingRead();
        return;
      }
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
            pendingShares(entry.key.$1, entry.key.$2)) {
          continue;
        }
        final (target, _) = entry.value;
        if (await _runSave(scope, entry.key, entry.value) &&
            _retries[entry.key] == entry.value) {
          _retries.remove(entry.key);
          _pace.reset();
          if (entry.key.$2 == 'scope') {
            await _resumeAfterScope(owner, target);
          }
        } else {
          _stops.failed(entry.key.$1, entry.key.$2);
        }
      }
    } finally {
      _retrying = false;
      scheduleRetry();
      onChanged();
    }
  }

  /// Switches the four items off, now or as soon as it can be done. Whether they
  /// are off, and what the last try did.
  Future<({bool off, ScopeWrite written})> refuseScope(
    String owner,
    CommunitySharingTarget target,
  ) async {
    final key = communityJoinMembership(target);
    var again = false;
    var written = ScopeWrite.failed;
    final off = await _saveOrRetry(owner, target, 'scope', (current) async {
      final fields = savedScope(privacy, target)?.fields;
      // The first try goes by what was read before he chose.
      final fresh = again;
      again = true;
      if (_yields(owner, target, 'scope', fields, shared: (fields ?? 0) != 0, fresh: fresh)) {
        return false;
      }
      written = await writeJoinedScope(
        privacy,
        target,
        fields: 0,
        sharing: _savedPending[key]?.shares == true,
        current: () => ready() && current() && hasMembership(target),
        persist: () => persistPending(owner),
      );
      final confirmed =
          await check(owner, target) &&
          current() &&
          savedScope(privacy, target)?.fields == 0;
      if (confirmed) settle(owner, target, 'scope');
      return confirmed;
    });
    // Or a try from before he pressed has done it meanwhile.
    final done =
        isOwner(owner) &&
        !refuses(key, 'scope') &&
        savedScope(privacy, target)?.fields == 0;
    return (off: off || done, written: written);
  }

  /// He has chosen again since, so an earlier answer is not written any more.
  void forgetScope(CommunitySharingTarget target) {
    final key = communityJoinMembership(target);
    final owner = _owner, pending = _savedPending[key];
    book.chose(key, 'scope');
    _retries.remove((key, 'scope'));
    if (owner == null || pending?.scopeFields == null) return;
    rememberPending(owner, target, pending!.without('scope'));
    onChanged();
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
    if (!onlyIfPending) book.chose(key, lane);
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
        : remaining.notSaved(
            events: events,
            eventRevision: eventRevision,
            hangar: hangar,
            hangarVersion: hangarVersion,
          );
    _retries.remove((key, lane));
    _stops.begin(key, lane);
    book.replace(key, next);
    persistPending(owner);
    if (!saved && !next.isEmpty) {
      if (events != null &&
          eventController != null &&
          (events.effectiveTypes == 0 || _scopeSaved(target))) {
        unawaited(saveEvents(owner, target, events, defer: true));
      } else if (hangar != null &&
          hangarSharing != null &&
          (!hangar || _scopeSaved(target))) {
        unawaited(saveHangar(owner, target, hangar, defer: true));
      }
    }
    onChanged();
  }
}

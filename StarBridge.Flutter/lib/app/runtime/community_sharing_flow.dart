import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import '../../features/settings/community_sharing.dart';
import '../../features/communities/community_hangar_sharing_port.dart';
import '../../features/settings/community_sharing_dialog.dart';
import '../../features/settings/event_sharing_controller.dart';
import '../../features/settings/event_save_settlement.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../features/settings/local_privacy_controller.dart';
import 'community_join_pending_store.dart';
import 'community_sharing_defaults.dart';
import 'community_sharing_recovery.dart';
import 'community_event_retry_settlement.dart';
import 'startup_prompt_queue.dart';

/// Membership discovery also observes admissions completed on another client.
/// Existing memberships require confirmation. A newly observed membership may
/// use the defaults only while the saved, account-bound grant is active.
final class CommunitySharingFlow {
  CommunitySharingFlow({
    required this.privacy,
    required this.queue,
    required this.ready,
    this.membershipChanges,
    this.hangarSharing,
    this.accountKey,
    this.pendingStore,
    BridgeClientSession? eventSession,
  }) : _session = eventSession,
       _discoveryScopeEpoch = privacy.scopeEpoch,
       _events =
           eventSession?.hostCapabilities.contains('eventSharing.settings') ==
               true
           ? EventSharingController(eventSession!)
           : null {
    privacy.addListener(_changed);
    privacy.requestCommunityConfirmation = _review;
    _events?.addListener(_changed);
    if (_events != null) {
      eventExplicitSave[eventSession!] = _recovery.saveExplicitEvents;
    }
    if (hangarSharing != null) {
      hangarExplicitSave[hangarSharing!] = _recovery.captureHangarSave;
    }
    membershipChanges?.addListener(_membershipChanged);
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _poll());
  }
  final LocalPrivacyController privacy;
  final StartupPromptQueue queue;
  final bool Function() ready;
  final Listenable? membershipChanges;
  final CommunityHangarSharingPort? hangarSharing;
  final String? Function()? accountKey;
  final CommunityJoinPendingStore? pendingStore;
  final EventSharingController? _events;
  final BridgeClientSession? _session;
  final _observingSince = DateTime.now().toUtc();
  final _deferred = <(String, String)>{};
  String? _owner;
  late final _recovery = CommunitySharingRecovery(
    privacy: privacy,
    ready: ready,
    hangarSharing: hangarSharing,
    accountKey: accountKey,
    pendingStore: pendingStore,
    eventController: _events,
    readOwner: _readOwner,
    acceptOwner: _acceptOwner,
    currentOwner: () => _owner,
    sessionGeneration: () => _session?.activeGeneration,
    isDisposed: () => _disposed,
    promptMembership: () =>
        _promptTarget == null ? null : communityJoinMembership(_promptTarget!),
    onChanged: _changed,
    defaultAllowed: _defaultAllowed,
  );
  final Object _key = Object();
  late final Timer _timer;
  Timer? _membershipRefresh;
  bool _discovering = false;
  bool _discoveryPending = false;
  int _discoveryScopeEpoch;
  bool _disposed = false, _showing = false;
  StarBridgeDialogRoute<void>? _route;
  CommunitySharingTarget? _promptTarget;
  int? _promptEpoch;
  bool _reconcilingOwner = false;
  bool _restoring = false;
  bool get _eligible =>
      !_disposed &&
      ready() &&
      !_discovering &&
      privacy.communitySharingSupported &&
      privacy.canEdit &&
      !privacy.dirty &&
      privacy.publicationView.firstUseRequired == false &&
      const {
        'applied',
        'pending',
        'publishing',
        'identityRequired',
        'reconnecting',
        'inactive',
        'withdrawn',
      }.contains(privacy.publicationView.state);

  List<CommunitySharingTarget> get _pending => [
    for (final target in privacy.unconfirmedCommunities)
      if (!_deferred.contains(communityJoinMembership(target)) &&
          !_recovery.isRecovered(communityJoinMembership(target)) &&
          _recovery
                  .pendingChoice(communityJoinMembership(target))
                  ?.scopeFields !=
              0 &&
          !_recovery.hasScopeRetry(communityJoinMembership(target)))
        target,
  ];

  List<CommunitySharingTarget> get _unsaved => [
    for (final target
        in privacy.communityTargets?.communities ??
            const <CommunitySharingTarget>[])
      if (_recovery.isRecovered(communityJoinMembership(target)) &&
          _canReviewPending(
            _recovery.pendingChoice(communityJoinMembership(target)),
          ))
        target,
  ];

  bool _canReviewPending(PendingJoinChoice? choice) =>
      choice?.isPositive('scope') == true ||
      (choice?.isPositive('events') == true && _events != null) ||
      (choice?.isPositive('hangar') == true &&
          hangarSharing?.hangarSharingAvailable == true);

  void wake({bool accountChanged = false}) {
    if (accountChanged) _recovery.restorePending = true;
    _changed();
  }

  void _review() => unawaited(_reviewPending());

  Future<void> _reviewPending() async {
    _deferred.clear();
    await _poll();
    if (!_showing &&
        _eligible &&
        (_unsaved.isNotEmpty || _pending.isNotEmpty)) {
      queue.cancel(_key);
      await _show(reviewUnsaved: _unsaved.isNotEmpty);
    }
  }

  Future<String?> _readOwner() async {
    final key = accountKey;
    if (key != null) return key();
    final session = _session;
    if (session == null) return 'local:${privacy.scopeEpoch}';
    try {
      final account = await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      final context = account.accountContext;
      if (context != null &&
          account.sessionGeneration == session.activeGeneration) {
        return jsonEncode(context.toJson());
      }
    } on Object {
      // Bridge invalidation can temporarily suspend access to the account.
    }
    return null;
  }

  bool _acceptOwner(String owner) {
    final previous = _owner;
    if (previous != null && owner != previous) {
      pendingStore?.clearOwner(previous);
      _recovery.clearRetries();
      _deferred.clear();
      _recovery.clearPending();
      _owner = owner;
      _dismiss();
      return false;
    }
    _owner = owner;
    if (previous == null) _recovery.readInitialPending(owner);
    return true;
  }

  void _membershipChanged() {
    if (_disposed) return;
    _changed();
    _membershipRefresh?.cancel();
    if (_discovering) {
      // Remember the event now, even if this round ends before debounce expires.
      unawaited(_poll());
      return;
    }
    _membershipRefresh = Timer(const Duration(milliseconds: 100), _poll);
  }

  void _syncDiscoveryScope() {
    if (_discoveryScopeEpoch == privacy.scopeEpoch) return;
    _discoveryScopeEpoch = privacy.scopeEpoch;
    _recovery.restorePending = true;
    _discoveryPending = false;
    _membershipRefresh?.cancel();
  }

  Future<void> _poll() async {
    if (_disposed || !ready()) return;
    _syncDiscoveryScope();
    if (_discovering) {
      _discoveryPending = true;
      return;
    }
    final epoch = privacy.scopeEpoch;
    final previous = privacy.communityTargets;
    _discovering = true;
    try {
      await privacy.refreshCommunityTargets();
      if (_disposed || epoch != privacy.scopeEpoch) return;
      final owner = await _readOwner();
      if (_disposed || epoch != privacy.scopeEpoch) return;
      if (owner == null || !_acceptOwner(owner)) return;
      _recovery.prunePending();
      final observed = await privacy.refreshPublicationForDefault();
      if (observed && epoch == privacy.scopeEpoch && _canDefault) {
        if (previous != null) {
          final known = previous.communities
              .map(communityJoinMembership)
              .toSet();
          await _applyNewDefaults(known);
        }
        if (epoch == privacy.scopeEpoch) {
          await _fillMissingEventChoices(owner);
        }
      }
    } finally {
      _discovering = false;
      _syncDiscoveryScope();
      _changed();
      if (_discoveryPending) {
        // A boolean coalesces all requests during this round into one reread.
        _discoveryPending = false;
        unawaited(_poll());
      }
    }
  }

  bool get _canDefault => canApplyCommunitySharingDefaults(
    privacy,
    ready: ready,
    disposed: _disposed,
  );

  bool _defaultAllowed(CommunitySharingTarget target) =>
      _canDefault && allowsCommunitySharingDefault(privacy, target);

  Future<void> _fillMissingEventChoices(String owner) async {
    final events = _events;
    if (events == null || !_canDefault || privacy.dirty || _showing) return;
    // A saved positive scope is required before filling a separate event row.
    bool confirmed(CommunitySharingTarget target) => privacy
        .savedSettings!
        .communities!
        .any((scope) => target.matches(scope) && scope.fields != 0);
    final targets = privacy.communityTargets!.communities
        .where(confirmed)
        .toList();
    if (targets.isEmpty) return;
    await events.refresh();
    for (final target in targets) {
      if (_owner != owner || !_canDefault || privacy.dirty || !events.canEdit) {
        return;
      }
      final membership = communityJoinMembership(target);
      if (_deferred.contains(membership) ||
          _recovery.pendingChoice(membership) != null ||
          _recovery.hasRetry(membership) ||
          events.hasCommunityChoice(target) ||
          !confirmed(target)) {
        continue;
      }
      const choice = EventSharingChoice(
        enabled: true,
        selectedTypes: EventSharingChoice.allTypes,
      );
      final basis = await _newDefaultEventBasis(owner, target, choice);
      if (basis == null) continue;
      _recovery.rememberPending(
        owner,
        target,
        const PendingJoinChoice(events: choice, automatic: true),
        eventBasis: basis, eventBasisCaptured: true,
      );
      await _recovery.saveEvents(owner, target, choice, automatic: true);
    }
  }

  Future<void> _applyNewDefaults(Set<(String, String)> known) async {
    final owner = await _readOwner();
    if (owner == null || _disposed || !_acceptOwner(owner) || !_canDefault) {
      return;
    }
    final targets = privacy.unconfirmedCommunities
        .where(
          (target) =>
              !known.contains(communityJoinMembership(target)) &&
              DateTime.parse(target.joinedAt).isAfter(_observingSince),
        )
        .toList();
    for (final target in targets) {
      if (!_canDefault ||
          !await _recovery.check(owner, target) ||
          !_canDefault) {
        return;
      }
      final membership = communityJoinMembership(target);
      if (_deferred.contains(membership) ||
          _recovery.pendingChoice(membership) != null ||
          _recovery.hasRetry(membership) ||
          privacy.savedSettings!.communities!.any(target.matches)) {
        continue;
      }

      const defaults = EventSharingChoice(
        enabled: true,
        selectedTypes: EventSharingChoice.allTypes,
      );
      final events = _events != null ? defaults : null;
      final hangar = hangarSharing?.hangarSharingAvailable == true
          ? true
          : null;
      final basis = events == null ? null :
          await _newDefaultEventBasis(owner, target, events);
      if (events != null && basis == null) continue;
      _recovery.rememberPending(
        owner,
        target,
        PendingJoinChoice(events: events, hangar: hangar, automatic: true),
        eventBasis: basis, eventBasisCaptured: true,
      );
      final scope = target.choice(fields: 15);
      final epoch = privacy.scopeEpoch;
      final scopeSaved = await _recovery.saveScope(
        owner,
        target,
        scope,
        automatic: true,
      );
      bool hasCurrentPositiveScope() =>
          !_disposed &&
          _owner == owner &&
          privacy.scopeEpoch == epoch &&
          _recovery.hasMembership(target) &&
          privacy.savedSettings?.communities?.any(
                (scope) => target.matches(scope) && scope.fields != 0,
              ) ==
              true;

      if (!scopeSaved || !hasCurrentPositiveScope()) continue;
      if (events != null) {
        await _recovery.saveEvents(owner, target, events, automatic: true);
      }
      if (hangar != null && hasCurrentPositiveScope()) {
        await _recovery.saveHangar(owner, target, hangar, automatic: true);
      }
      if (hasCurrentPositiveScope()) {
        privacy.recordCommunityDefaultsApplied(target.name);
      }
    }
  }

  Future<EventSaveBasis?> _newDefaultEventBasis(String owner,
      CommunitySharingTarget target, EventSharingChoice choice) async {
    final events = _events;
    if (events == null) return null;
    final epoch = privacy.scopeEpoch;
    final generation = _session?.activeGeneration;
    // Only new automatic intent gets fresh authority. Existing pending entries
    // were skipped above and keep their original (possibly null) basis.
    // The event directory may lag the privacy directory by one read; retry
    // once, otherwise the next membership change starts discovery again.
    for (var attempt = 0; attempt < 2; attempt++) {
      await events.refresh();
      if (_disposed || _owner != owner || privacy.scopeEpoch != epoch ||
          _session?.activeGeneration != generation ||
          !_defaultAllowed(target) || privacy.dirty ||
          !_recovery.hasMembership(target)) {
        return null;
      }
      final basis = capturePendingEventBasis(events, target, choice);
      if (basis != null) return basis;
    }
    return null;
  }

  void _changed() {
    if (_disposed) return;
    final epochChanged = _discoveryScopeEpoch != privacy.scopeEpoch;
    _syncDiscoveryScope();
    final target = _promptTarget;
    if (target != null &&
        (!ready() ||
            (!privacy.communityTargetsFailed &&
                privacy.communityTargets != null &&
                !_recovery.hasMembership(target)))) {
      _dismiss();
    }
    if (_owner != null &&
        (epochChanged ||
            (_promptEpoch != null &&
                _promptEpoch != privacy.scopeEpoch &&
                privacy.communityTargets != null))) {
      unawaited(_reconcileOwner());
    }
    _recovery.scheduleRetry();
    if (!_discovering &&
        !_showing &&
        ready() &&
        pendingStore != null &&
        _recovery.restorePending &&
        privacy.savedSettings != null &&
        privacy.communityTargets != null &&
        !privacy.communityTargetsFailed) {
      unawaited(_restore());
    }
    privacy.communitySharingUnsaved.value =
        !privacy.communityTargetsFailed && _unsaved.isNotEmpty;
    if (!_eligible || _showing || _restoring || _pending.isEmpty) {
      return;
    }
    queue.enqueue(
      _key,
      priority: 150,
      eligible: () =>
          _eligible && !_showing && !_restoring && _pending.isNotEmpty,
      show: _show,
    );
  }

  Future<void> _restore() async {
    if (_restoring) return;
    _restoring = true;
    final epoch = privacy.scopeEpoch;
    var restored = false;
    try {
      final owner = await _readOwner();
      if (_disposed ||
          owner == null ||
          epoch != privacy.scopeEpoch ||
          !_acceptOwner(owner)) {
        return;
      }
      await _recovery.restore(owner);
      restored = !_recovery.restorePending;
    } finally {
      _restoring = false;
      if (restored) _changed();
    }
  }

  Future<void> _reconcileOwner() async {
    if (_reconcilingOwner) return;
    _reconcilingOwner = true;
    final epoch = privacy.scopeEpoch;
    try {
      final owner = await _readOwner();
      if (!_disposed &&
          owner != null &&
          epoch == privacy.scopeEpoch &&
          _acceptOwner(owner) &&
          _promptTarget != null) {
        _promptEpoch = epoch;
      }
    } finally {
      _reconcilingOwner = false;
    }
  }

  Future<void> _show({bool reviewUnsaved = false}) async {
    if (!_eligible) return;
    final navigator = queue.navigator;
    if (navigator == null) return;
    _showing = true;
    try {
      await privacy.refreshCommunityTargets();
      if (!_eligible || !navigator.mounted) {
        return;
      }
      final owner = await _readOwner();
      if (_disposed || owner == null || !navigator.mounted) return;
      if (!_acceptOwner(owner) || !_eligible) return;
      await _recovery.restore(owner);
      final choices = reviewUnsaved ? _unsaved : _pending;
      if (!_eligible || choices.isEmpty || !navigator.mounted) return;
      final target = choices.first;
      final membership = communityJoinMembership(target);
      await _events?.refresh();
      if (!await _recovery.check(owner, target) ||
          !_eligible ||
          !navigator.mounted ||
          !(reviewUnsaved ? _unsaved : _pending).any(
            (candidate) => communityJoinMembership(candidate) == membership,
          )) {
        return;
      }
      _promptTarget = target;
      _promptEpoch = privacy.scopeEpoch;
      final recovery = _recovery.isRecovered(membership)
          ? _recovery.pendingChoice(membership)
          : null;
      final scopePending = recovery?.scopeFields;
      final showEvents =
          _events != null &&
          (recovery == null ||
              recovery.events != null &&
                  (scopePending != null || recovery.isPositive('events')));
      final showHangar =
          hangarSharing?.hangarSharingAvailable == true &&
          (recovery == null ||
              recovery.hangar != null &&
                  (scopePending != null || recovery.isPositive('hangar')));
      final savedScope = privacy.savedSettings?.communities
          ?.where(target.matches)
          .firstOrNull;
      var eventBasis = recovery != null
          ? _recovery.eventBasisFor(membership)
          : capturePendingEventBasis(
              _events,
              target,
              EventSharingChoice.unconfirmed,
            );
      await showStarBridgeDialog<void>(
        navigator.context,
        source: InteractionSource.programmatic,
        onRouteCreated: (route) => _route = route,
        barrierDismissible: false,
        builder: (_) => CommunitySharingDialog(
          target: target,
          legacyTransition: privacy.draft?.communities == null,
          sharingEnabled: privacy.draft?.publicationEnabled == true,
          automaticRetry: true,
          initialFields: scopePending ?? savedScope?.fields ?? 15,
          scopeAlreadySaved:
              scopePending == null && (savedScope?.fields ?? 0) != 0,
          initialHangar: recovery?.hangar ?? true,
          initialEvents:
              recovery?.events ??
              (_events != null &&
                      _events.canEdit &&
                      _events.hasCommunityChoice(target) &&
                      _events.targets!.communities.any(
                        (row) =>
                            communityJoinMembership(row) ==
                            communityJoinMembership(target),
                      )
                  ? _events.choice(
                      _events.targets!.communities
                          .firstWhere(
                            (row) =>
                                communityJoinMembership(row) ==
                                communityJoinMembership(target),
                          )
                          .code,
                    )
                  : const EventSharingChoice(
                      enabled: true,
                      selectedTypes: EventSharingChoice.allTypes,
                    )),
          onDefer: () => _deferred.add(communityJoinMembership(target)),
          onChoicesConfirmed: (events, hangar) {
            final pending = _recovery.pendingChoice(membership);
            _recovery.rememberPending(
              owner,
              target,
              PendingJoinChoice(
                scopeFields: pending?.scopeFields,
                events: events ?? pending?.events,
                hangar: hangar ?? pending?.hangar,
                eventRevision: events == null ? pending?.eventRevision : null,
                hangarVersion: hangar == null ? pending?.hangarVersion : null,
              ),
              eventBasis: events == null ? null : eventBasis,
              eventBasisCaptured: events != null,
            );
          },
          onSaveEvents: showEvents
              ? (choice) {
                  eventSettlementNotices[_session!] = null;
                  return _recovery.saveEvents(owner, target, choice);
                }
              : null,
          eventConflictReadback: () {
            if (eventSettlementNotices[_session!] != true ||
                _events?.canEdit != true) {
              return null;
            }
            // The dialog presents this authoritative value before a new consent.
            eventBasis = capturePendingEventBasis(
              _events,
              target,
              EventSharingChoice.unconfirmed,
            );
            return _events!.choice(target.code);
          },
          onSaveHangar: showHangar
              ? (share) => _recovery.saveHangar(owner, target, share)
              : null,
          onSave: (scope) => _recovery.saveScope(owner, target, scope),
        ),
      );
    } finally {
      _route = null;
      _promptTarget = null;
      _promptEpoch = null;
      _showing = false;
      _changed();
    }
  }

  void _dismiss() {
    final route = _route;
    _route = null;
    _promptTarget = null;
    _promptEpoch = null;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void dispose() {
    _disposed = true;
    if (_session != null &&
        eventExplicitSave[_session] == _recovery.saveExplicitEvents) {
      eventExplicitSave[_session] = null;
    }
    final hangar = hangarSharing;
    if (hangar != null &&
        hangarExplicitSave[hangar] == _recovery.captureHangarSave) {
      hangarExplicitSave[hangar] = null;
    }
    _discoveryPending = false;
    _timer.cancel();
    _recovery.dispose();
    if (privacy.requestCommunityConfirmation == _review) {
      privacy.requestCommunityConfirmation = null;
      privacy.communitySharingUnsaved.value = false;
    }
    _membershipRefresh?.cancel();
    membershipChanges?.removeListener(_membershipChanged);
    privacy.removeListener(_changed);
    _events?.removeListener(_changed);
    _events?.dispose();
    queue.cancel(_key);
    _dismiss();
  }
}

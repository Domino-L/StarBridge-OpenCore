import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import '../../features/settings/community_join_hangar_choice.dart';
import '../../features/settings/community_join_offer.dart';
import '../../features/settings/community_sharing.dart';
import '../../features/communities/community_hangar_sharing_port.dart';
import '../../features/settings/community_sharing_dialog.dart';
import '../../features/settings/event_sharing_controller.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../features/settings/local_privacy_controller.dart';
import 'community_join_pending_store.dart';
import 'community_join_confirm.dart';
import 'community_sharing_explicit_save.dart';
import 'community_sharing_recovery.dart';
import 'startup_prompt_queue.dart';

/// Membership discovery also observes admissions completed on another client.
/// Every membership requires confirmation. Nothing is shared by itself.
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
    privacy.organizationPrivacy.onChosen = _recovery.forgetScope;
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
    asksEvents: _session != null,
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
    _discovering = true;
    try {
      await privacy.refreshCommunityTargets();
      if (_disposed || epoch != privacy.scopeEpoch) return;
      final owner = await _readOwner();
      if (_disposed || epoch != privacy.scopeEpoch) return;
      if (owner == null || !_acceptOwner(owner)) return;
      _recovery.prunePending();
      unawaited(_recovery.resumeRefusals(owner));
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
        !_recovery.book.unwritten &&
        privacy.savedSettings != null &&
        privacy.communityTargets != null &&
        !privacy.communityTargetsFailed) {
      unawaited(_restore());
    }
    privacy.communitySharingUnsaved.value =
        !privacy.communityTargetsFailed && _unsaved.isNotEmpty;
    privacy.showNotStopped(_recovery.notStopped);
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
      // Asked all the same while the file cannot be read; that is tried again.
      if (restored || _recovery.book.unwritten) _changed();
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
      // Something else may have saved since.
      await privacy.refresh(silently: true);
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
      final row = savedScope(privacy, target);
      final asksFirst = row == null && !privacy.joinsUnticked(target);
      final hangarOn = await sharesHangarWith(hangarSharing, target);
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
      final earlier = row == null ? privacy.joinOffer(target) : null;
      // In it for some time, and never asked: only what is on is ticked.
      final before =
          asksFirst &&
          privacy.joinedBefore(
            target,
            activity: activityChoice(_events, target)?.effectiveTypes.sign == 1,
            hangar: hangarOn,
          );
      final blank = before || row == null && !asksFirst;
      final locked = scopePending == null && (row?.fields ?? 0) != 0;
      final confirm = JoinConfirm(
        _recovery,
        owner,
        target,
        open: () => !_disposed && identical(_promptTarget, target),
        offersHangar: showHangar,
        offersEvents: showEvents,
        hangar: hangarOn,
        events: activityChoice(_events, target),
      );
      await showStarBridgeDialog<void>(
        navigator.context,
        source: InteractionSource.programmatic,
        onRouteCreated: (route) => _route = route,
        barrierDismissible: false,
        builder: (_) => CommunitySharingDialog(
          target: target,
          sharingEnabled: privacy.draft?.publicationEnabled == true,
          shown: () => confirm.draw(locked: locked),
          onConfirm: confirm.press,
          offersHangar: showHangar,
          offersEvents: showEvents,
          retries: (lane) => _recovery.refuses(membership, lane),
          suggested: !blank && recovery == null && row == null,
          limited: earlier != null,
          initialFields:
              recovery?.scopeFields ?? row?.fields ?? (blank ? 0 : 15),
          initialHangar:
              recovery?.hangar ?? (before ? hangarOn == true : !blank),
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
                      enabled: false,
                      selectedTypes: EventSharingChoice.allTypes,
                    )),
          onDefer: () => _deferred.add(communityJoinMembership(target)),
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
    privacy.organizationPrivacy.onChosen = null;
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
      privacy.showNotStopped((shared: const [], unknown: const []));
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

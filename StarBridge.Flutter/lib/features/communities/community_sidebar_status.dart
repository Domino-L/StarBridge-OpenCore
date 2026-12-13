import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../official_fleet/official_fleet_rally.dart';
import 'communities_module.dart';
import 'community_workspace_port.dart';

typedef CommunityPresenceCount = ({int inGame, int online});

abstract interface class CommunitySidebarMutePort {
  ValueListenable<Map<String, bool>> get sidebarMuted;
  bool get hasSidebarMuteProjection;
}

CommunityPresenceCount? countCommunitySidebarPresence(
  Iterable<CommunityWorkspaceMember> members,
) {
  var inGame = 0, online = 0;
  for (final member in members) {
    // The workspace bridge already projects presence for the current viewer.
    // Use only that projection, including its explicit offline/hidden mapping.
    if (!member.publicOnline) continue;
    online++;
    if (member.publicInGame) inGame++;
  }
  return inGame == 0 && online == 0 ? null : (inGame: inGame, online: online);
}

/// A read-only projection of the workspace reads already made by the app.
/// Unobserved and incomplete rosters are absent. A count past its window
/// (or after a failed read) stays and is reported stale, so the sidebar row
/// keeps the last number with a weak hint instead of vanishing (user 11-27).
/// Only lost access to the organization removes it.
final class CommunitySidebarPresence extends ChangeNotifier {
  CommunitySidebarPresence(this.now);

  /// One fallback presence round without an activity push
  /// (CommunityWorkspaceReads.presenceRoundInterval, 5 minutes) plus one
  /// minute of slack. It was 150 s from the old 2-minute rounds, so quiet
  /// organizations showed "稍前" between rounds (调度 11-28).
  static const freshness = Duration(minutes: 6);
  final DateTime Function() now;
  int _rotationRounds = 1;

  /// Rounds the runner needs to read every organization once (more than one
  /// round's limit rotate): a count stays fresh for that many rounds.
  set rotationRounds(int value) => _rotationRounds = value < 1 ? 1 : value;
  Duration get _window => freshness * _rotationRounds;
  final _entries =
      <
        String,
        ({
          CommunityPresenceCount count,
          DateTime fetchedAt,
          DateTime countedAt,
          DateTime freshUntil,
        })
      >{};
  Timer? _expiry;
  bool _notifyQueued = false, _disposed = false;

  // Background presence rounds can land while the sidebar is building
  // (build112 follow-up): notify after that frame instead of mid-build.
  void _notify() {
    if (_disposed) return;
    SchedulerPhase? phase;
    try {
      phase = SchedulerBinding.instance.schedulerPhase;
    } catch (_) {
      phase = null; // No binding (plain unit tests): nothing is building.
    }
    if (phase != SchedulerPhase.persistentCallbacks) {
      notifyListeners();
      return;
    }
    if (_notifyQueued) return;
    _notifyQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyQueued = false;
      if (!_disposed) notifyListeners();
    });
  }

  // Counts expire lazily in [count]; the timer only refreshes listeners, so
  // it runs only while a sidebar listens and never outlives the widgets.
  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_expiry == null && _entries.isNotEmpty) _expire();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _expiry?.cancel();
      _expiry = null;
    }
  }

  /// The last complete count, fresh or stale; null only when never read.
  CommunityPresenceCount? count(String target) => _entries[target]?.count;

  /// The count is past its window (rounds x [freshness]) or its last read
  /// failed.
  bool isStale(String target) {
    final entry = _entries[target];
    return entry != null && !now().isBefore(entry.freshUntil);
  }

  /// When a stale count was counted (never later than the local clock), so
  /// the row can say how old it is; null while fresh or never read.
  DateTime? staleSince(String target) =>
      isStale(target) ? _entries[target]!.countedAt : null;

  void observe(CommunityWorkspace workspace) {
    // Only a complete, unfiltered first page counts; a search, a later page or
    // an incomplete roster is ignored and the last complete count stays.
    if (workspace.query.isNotEmpty ||
        workspace.offset != 0 ||
        workspace.next != null) {
      return;
    }
    // A complete roster with nobody online is a real zero: it replaces an
    // older non-zero count (the row itself still shows nothing for zero).
    final count =
        countCommunitySidebarPresence(workspace.members) ??
        (inGame: 0, online: 0);
    final observedAt = now();
    final fetchedAt = workspace.fetchedAt;
    final countedAt = fetchedAt.isAfter(observedAt) ? observedAt : fetchedAt;
    final freshUntil = countedAt.add(_window);
    final target = workspace.targetRef;
    final previous = _entries[target];
    // An older snapshot never overwrites a newer count (R1 P2).
    if (previous != null && fetchedAt.isBefore(previous.fetchedAt)) return;
    _entries[target] = (
      count: count,
      fetchedAt: fetchedAt,
      countedAt: countedAt,
      freshUntil: freshUntil,
    );
    _expire();
    final wasStale =
        previous != null && !observedAt.isBefore(previous.freshUntil);
    if (previous?.count != count ||
        (wasStale && observedAt.isBefore(freshUntil))) {
      _notify();
    }
  }

  /// Access to the organization is gone: the count is removed.
  void forget(String target) {
    if (_entries.remove(target) == null) return;
    _expire();
    _notify();
  }

  /// A complete read failed for another reason: keep the number, mark stale.
  void markStale(String target) {
    final entry = _entries[target];
    if (entry == null || !now().isBefore(entry.freshUntil)) return;
    _entries[target] = (
      count: entry.count,
      fetchedAt: entry.fetchedAt,
      countedAt: entry.countedAt,
      freshUntil: now(),
    );
    _expire();
    _notify();
  }

  /// The complete joined list no longer has these organizations (kicked,
  /// left elsewhere, dissolved): their counts are removed (R1 P1).
  void retain(Set<String> joined) {
    final before = _entries.length;
    _entries.removeWhere((target, _) => !joined.contains(target));
    if (_entries.length == before) return;
    _expire();
    _notify();
  }

  /// Only a complete joined list ([next] is null) proves an organization is
  /// gone (R1 P1).
  void retainListed(Iterable<CommunityCard> rows, Object? next) {
    if (next == null) retain({for (final row in rows) row.targetRef});
  }

  void clear() {
    _expiry?.cancel();
    _expiry = null;
    if (_entries.isEmpty) return;
    _entries.clear();
    _notify();
  }

  void _expire() {
    _expiry?.cancel();
    _expiry = null;
    final time = now();
    // Entries stay; the timer only tells listeners when the next one turns
    // stale, so the row can show how old the count is.
    DateTime? next;
    for (final entry in _entries.values) {
      if (!entry.freshUntil.isAfter(time)) continue;
      if (next == null || entry.freshUntil.isBefore(next)) {
        next = entry.freshUntil;
      }
    }
    if (next != null && hasListeners) {
      _expiry = Timer(next.difference(time), () {
        _expire();
        _notify();
      });
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    super.dispose();
  }
}

@immutable
final class CommunitySidebarRally {
  const CommunitySidebarRally(this.id, this.expiresAt);

  /// Main-fleet navigation can use the same row presentation when it lands.
  static CommunitySidebarRally? fromOfficialFleet(
    OfficialFleetRallyController controller,
  ) {
    final rally = controller.current;
    if (rally == null ||
        !rally.activeAt(controller.now()) ||
        rally.answer == OfficialFleetRallyAnswer.cannot) {
      return null;
    }
    return CommunitySidebarRally(rally.rallyId, rally.expiresAt);
  }

  final String id;
  final DateTime expiresAt;

  int minutesAt(DateTime now) {
    final remaining = expiresAt.difference(now).inMicroseconds;
    return remaining <= 0
        ? 0
        : (remaining + Duration.microsecondsPerMinute - 1) ~/
              Duration.microsecondsPerMinute;
  }

  Duration untilMinuteChanges(DateTime now, int minutes) =>
      expiresAt.subtract(Duration(minutes: minutes - 1)).difference(now);
}

/// The consumer owns this alongside the controller, outside the row's
/// lifecycle. A quiet or collapsed sighting consumes the same presentation.
final class CommunitySidebarRallySightings {
  final _seen = <String>{};

  bool observe(CommunitySidebarRally rally) => _seen.add(rally.id);
}

extension CommunitySidebarMuteProjection on CommunitiesModule {
  ValueListenable<Map<String, bool>>? get sidebarMuted {
    final owner = port;
    return owner is CommunitySidebarMutePort
        ? (owner as CommunitySidebarMutePort).sidebarMuted
        : null;
  }

  bool sidebarRowMuted(CommunityCard row) =>
      !row.displayOnly && (sidebarMuted?.value[row.key] ?? false);

  bool get hasTaskbarChatAttention => taskbarChatAttentionCount > 0;

  int get taskbarChatAttentionCount => joined
      // An organization with unknown mute state still counts.
      .where((row) => !row.displayOnly && !sidebarRowMuted(row))
      .fold(0, (total, row) => total + chatAttention.count(row.targetRef));
}

/// Observes the Host's existing membership and notification-policy reads.
final class BridgeCommunitySidebarMute implements CommunitySidebarMutePort {
  BridgeCommunitySidebarMute(this.session) {
    _muteUpdates = session.events.listen(_receiveMute, onDone: _clearMute);
  }

  final BridgeClientSession session;

  @override
  bool get hasSidebarMuteProjection =>
      session.hostCapabilities.contains('communities.sidebarMuteChanged');

  final _muted = ValueNotifier<Map<String, bool>>(const {});
  late final StreamSubscription<BridgeEnvelope> _muteUpdates;
  int? _muteGeneration;

  @override
  ValueListenable<Map<String, bool>> get sidebarMuted => _muted;

  void _clearMute() {
    if (_closed) return;
    if (_muted.value.isNotEmpty) _muted.value = const {};
  }

  void _receiveMute(BridgeEnvelope event) {
    if (_muteGeneration != session.activeGeneration) _clearMute();
    if (event.name != 'communities.sidebarMuteChanged' ||
        event.sessionGeneration != session.activeGeneration ||
        event.payload['schemaVersion'] != 1) {
      return;
    }
    final refs = event.payload['organizations'];
    if (refs is! Map ||
        refs.length > 64 ||
        refs.entries.any(
          (entry) =>
              entry.key is! String ||
              !_sidebarRef.hasMatch(entry.key as String) ||
              entry.value is! bool,
        )) {
      return;
    }
    final next = Map<String, bool>.unmodifiable(refs.cast<String, bool>());
    _muteGeneration = event.sessionGeneration;
    if (!mapEquals(next, _muted.value)) _muted.value = next;
  }

  static final _sidebarRef = RegExp(r'^[a-f0-9]{32}$');
  bool _closed = false;

  /// Idempotent: the communities adapter may be closed more than once (mode
  /// retirement, then disposal); the notifier is disposed exactly once.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _muteUpdates.cancel();
    _muted.dispose();
  }
}

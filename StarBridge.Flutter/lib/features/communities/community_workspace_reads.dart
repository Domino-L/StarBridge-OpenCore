import 'communities_module.dart';
import 'community_sidebar_status.dart';
import 'community_workspace_port.dart';

/// Account-owned read coordination, independent of a page's search or section.
/// Only the unfiltered first page is briefly reused; commands never use this.
final class CommunityWorkspaceReads {
  CommunityWorkspaceReads(this.now);
  final DateTime Function() now;
  late final sidebarPresence = CommunitySidebarPresence(now);
  final _snapshots = <String, ({CommunityWorkspace value, DateTime at})>{};
  final _pending = <(String, String, int), Future<CommunityWorkspace>>{};
  CommunityWorkspacePort? _owner;
  int _epoch = 0;

  CommunityWorkspace? peek(CommunityWorkspacePort port, String target) {
    if (!identical(_owner, port)) return null;
    final entry = _snapshots[target];
    if (entry == null) return null;
    final age = now().difference(entry.at);
    return !age.isNegative && age < const Duration(seconds: 10)
        ? entry.value
        : null;
  }

  Future<CommunityWorkspace> read(
    CommunityWorkspacePort port,
    String target,
    String query,
    int offset, {
    bool reuseFresh = false,
  }) {
    if (_owner != null && !identical(_owner, port)) {
      return Future.error(const CommunityFailure('identityUnavailable'));
    }
    _owner = port;
    query = query.trim();
    final key = (target, query, offset);
    final running = _pending[key];
    if (running != null) return running;
    if (reuseFresh && query.isEmpty && offset == 0) {
      final cached = peek(port, target);
      if (cached != null) return Future.value(cached);
    }
    final epoch = _epoch;
    final access = _accessLost[target] ?? 0;
    late final Future<CommunityWorkspace> result;
    var superseded = false;
    result = (() async {
      await Future<void>.value();
      try {
        final value = await port.readWorkspace(target, query, offset);
        if (epoch != _epoch) {
          throw const CommunityFailure('identityUnavailable');
        }
        // R2 P1: another read lost access to this organization while this
        // one was in flight; its result must not bring the count back.
        if ((_accessLost[target] ?? 0) != access) {
          superseded = true;
          throw const CommunityFailure('notAllowed');
        }
        if (value.targetRef != target ||
            value.query != query ||
            value.offset != offset) {
          throw const CommunityFailure('dataInvalid');
        }
        if (query.isEmpty && offset == 0) {
          _snapshots.remove(target);
          if (_snapshots.length >= 16) _snapshots.remove(_snapshots.keys.first);
          _snapshots[target] = (value: value, at: now());
        }
        sidebarPresence.observe(value);
        return value;
      } catch (error) {
        // A superseded result was already handled by the read that lost
        // access; it must not clear what newer reads wrote (R3 P2).
        if (epoch == _epoch && !superseded) {
          _snapshots.remove(target);
          // Lost access removes the count on any read, including a search or
          // a later page (R1 P1). Another failure of a complete read keeps the
          // last count as stale; a failed search or later page leaves it.
          if (error is CommunityFailure &&
              const {
                'notAllowed',
                'identityUnavailable',
              }.contains(error.code)) {
            _accessLost[target] = (_accessLost[target] ?? 0) + 1;
            sidebarPresence.forget(target);
          } else if (query.isEmpty && offset == 0) {
            sidebarPresence.markStale(target);
          }
        }
        rethrow;
      } finally {
        if (identical(_pending[key], result)) _pending.remove(key);
      }
    })();
    _pending[key] = result;
    return result;
  }

  /// Sidebar presence rounds (build112 feedback, 调度 11-24): the sidebar is on
  /// every page, so it reads joined organizations' first pages in the
  /// background, one at a time, at most [presenceRoundLimit] per round and one
  /// completed round per [presenceRoundInterval] for this account, shared by
  /// every sidebar. Counts come only from these authorized rosters (hidden
  /// members count as offline). A round stopped early may start over.
  /// 11-27: rounds follow the organization activity push. After a push the
  /// next round may start [presenceRoundHintInterval] after the last one;
  /// without a push the fallback is [presenceRoundInterval].
  static const presenceRoundInterval = Duration(minutes: 5);
  static const presenceRoundHintInterval = Duration(seconds: 60);
  static const presenceRoundLimit = 8;

  /// Hints may not raise the read ceiling above the old 2-minute rounds
  /// (R1 P1): at most this many rounds start in any trailing hour.
  static const presenceRoundsPerHour = 30;
  int? _presenceEpoch;
  DateTime? _presenceRoundAt;
  final _presenceRoundStarts = <DateTime>[];
  // Per organization, bumped whenever a read loses access (R2 P1).
  final _accessLost = <String, int>{};
  int _presenceCursor = 0;

  /// Returns whether a round started.
  Future<bool> presenceRound(
    CommunityWorkspacePort port,
    List<String> targets,
    bool Function() visible, {
    Duration minInterval = presenceRoundInterval,
  }) async {
    final epoch = _epoch;
    if (_presenceEpoch == epoch || targets.isEmpty) return false;
    // A count stays fresh until its organization's turn comes round again.
    sidebarPresence.rotationRounds =
        (targets.length + presenceRoundLimit - 1) ~/ presenceRoundLimit;
    final started = now(), last = _presenceRoundAt;
    final age = last == null ? null : started.difference(last);
    if (age != null && !age.isNegative && age < minInterval) return false;
    _presenceRoundStarts.removeWhere(
      (at) =>
          at.isAfter(started) ||
          started.difference(at) >= const Duration(hours: 1),
    );
    if (_presenceRoundStarts.length >= presenceRoundsPerHour) return false;
    _presenceRoundStarts.add(started);
    _presenceEpoch = epoch;
    _presenceRoundAt = started;
    // Rotate so organizations past the first [presenceRoundLimit] are read in
    // later rounds too (R1 P2).
    final skip = _presenceCursor % targets.length;
    final round = [
      ...targets.skip(skip),
      ...targets.take(skip),
    ].take(presenceRoundLimit).toList();
    _presenceCursor = skip;
    var issued = 0;
    try {
      for (final target in round) {
        if (epoch != _epoch) return true;
        if (!visible()) {
          // Stopped early: start this round over later. Only a round that
          // read nothing goes back to the hourly budget (R2 P1).
          _presenceRoundAt = null;
          if (issued == 0) _presenceRoundStarts.remove(started);
          _presenceCursor = skip;
          return true;
        }
        issued++;
        try {
          _presenceCursor++;
          await read(port, target, '', 0, reuseFresh: true);
        } catch (_) {
          // A failed read already dropped that organization's count.
        }
      }
    } finally {
      if (_presenceEpoch == epoch) _presenceEpoch = null;
    }
    return true;
  }

  void clear() {
    _epoch++;
    _presenceRoundAt = null;
    _owner = null;
    _pending.clear();
    _snapshots.clear();
    sidebarPresence.clear();
  }
}

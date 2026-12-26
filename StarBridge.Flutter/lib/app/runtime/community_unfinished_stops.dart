import 'dart:async';

import '../../features/settings/community_sharing.dart';
import '../../features/settings/local_privacy_controller.dart';
import 'community_join_pending_store.dart';

typedef _Lane = ((String, String), String);

/// Every five seconds; less and less often from the third time on, up to a
/// minute, until something is switched off.
final class RetryPace {
  RetryPace(this._run);
  final void Function() _run;
  Timer? _timer;
  static const _shortest = Duration(seconds: 5),
      _longest = Duration(minutes: 1);
  Duration wait = _shortest;
  int _missed = 0;
  void start() => _timer ??= Timer(wait, () {
    _timer = null;
    _run();
  });

  void stop() {
    _timer?.cancel();
    _timer = null;
    reset();
  }

  void slower() {
    if (++_missed > 2) wait = wait * 2 > _longest ? _longest : wait * 2;
  }

  void reset() {
    _missed = 0;
    wait = _shortest;
  }
}

/// What he switched off that is not off yet: whether it is known to be shared
/// still, and whether he has switched it on again since.
final class UnfinishedStops {
  final _failed = <_Lane>{};
  final _since = <_Lane, Object?>{};
  final _shared = <_Lane, bool>{};
  final _seen = <_Lane>{};

  /// He has chosen just now, so what was seen before does not count.
  void begin((String, String) membership, String lane) {
    _failed.remove((membership, lane));
    _since.remove((membership, lane));
    _shared.remove((membership, lane));
    _seen.remove((membership, lane));
  }

  /// Nothing could be read, so what was read earlier does not count.
  void nothingRead() => _shared.clear();

  /// Nor does it when this try has not read it.
  void failed((String, String) membership, String lane) {
    final key = (membership, lane);
    _failed.add(key);
    if (!_seen.remove(key)) _shared.remove(key);
  }

  void saw((String, String) membership, String lane, bool shared) {
    _shared[(membership, lane)] = shared;
    _seen.add((membership, lane));
  }

  /// Whether [now], which shares something, was chosen after he switched it
  /// off. The first [fresh] reading is what he switched off; when nothing in
  /// it is different, nobody knows, and switching off goes on.
  bool reopened(
    (String, String) membership,
    String lane,
    Object? now, {
    required bool shared,
    bool fresh = true,
  }) {
    final key = (membership, lane);
    saw(membership, lane, shared);
    if (!_since.containsKey(key)) {
      if (fresh) _since[key] = now;
      return false;
    }
    return shared && _since[key] != now;
  }

  void clear() {
    _failed.clear();
    _since.clear();
    _shared.clear();
    _seen.clear();
  }

  /// The names of the organizations where switching off has failed so far:
  /// still shared with, or not known.
  ({List<String> shared, List<String> unknown}) names(
    LocalPrivacyController privacy,
    PendingJoinChoices pending,
  ) {
    final shared = <String>[], unknown = <String>[];
    _failed.removeWhere((key) {
      final choice = pending[key.$1];
      return choice?.of(key.$2) == null || choice!.isPositive(key.$2);
    });
    for (final target
        in privacy.communityTargets?.communities ??
            const <CommunitySharingTarget>[]) {
      final key = (target.code.toLowerCase(), target.joinedAt);
      final states = [
        for (final lane in const ['scope', 'events', 'hangar'])
          if (_failed.contains((key, lane)))
            lane == 'scope'
                ? _sharesScope(privacy, target)
                : _shared[(key, lane)],
      ];
      if (states.contains(true)) {
        shared.add(target.name);
      } else if (states.contains(null)) {
        unknown.add(target.name);
      }
    }
    return (shared: shared, unknown: unknown);
  }

  bool _sharesScope(
    LocalPrivacyController privacy,
    CommunitySharingTarget target,
  ) {
    final settings = privacy.savedSettings;
    if (settings == null || !settings.publicationEnabled) return false;
    final rows = settings.communities;
    // Settings from before organizations had their own share with one.
    if (rows == null) {
      return target.code == privacy.communityTargets?.primaryFleetCode &&
          settings.fleetFields != 0;
    }
    return rows.any((row) => target.matches(row) && row.fields != 0);
  }
}

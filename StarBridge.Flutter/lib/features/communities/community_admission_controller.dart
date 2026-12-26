import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'communities_module.dart';
import 'community_invite_port.dart';

/// Owns one invitation from its code to the answer. Joining reads and writes no
/// sharing setting: he is asked about sharing once he is a member.
final class CommunityAdmissionController extends ChangeNotifier {
  CommunityAdmissionController(this.invites, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _subscriptions.add(invites.invalidations.listen((_) => invalidate()));
  }
  final CommunityInvitePort invites;
  final DateTime Function() _now;
  final _subscriptions = <StreamSubscription<void>>[];
  CommunityInvitePreview? preview;
  CommunityInviteOutcome? outcome;
  String? error;
  bool busy = false, invalidated = false;
  bool _disposed = false;
  int _epoch = 0;
  final _random = Random.secure();
  bool get expired =>
      (preview?.expiresAt != null && !preview!.expiresAt!.isAfter(_now())) ||
      preview?.remainingUses == 0;
  bool get canJoin =>
      !busy &&
      !invalidated &&
      preview != null &&
      !preview!.alreadyMember &&
      !preview!.membershipConflict &&
      !expired &&
      outcome == null;
  bool _current(int epoch) => !_disposed && !invalidated && epoch == _epoch;

  void clearPreview() {
    if (_disposed || busy || invalidated || outcome?.status == 'unknown') {
      return;
    }
    _epoch++;
    preview = null;
    outcome = null;
    error = null;
    notifyListeners();
  }

  void invalidate() {
    if (_disposed) return;
    _epoch++;
    invalidated = true;
    busy = false;
    preview = null;
    outcome = null;
    notifyListeners();
  }

  Future<void> verify(String code) async {
    if (busy || invalidated || _disposed || outcome?.status == 'unknown') {
      return;
    }
    final epoch = ++_epoch;
    preview = null;
    outcome = null;
    error = null;
    if (code.trim().isEmpty || code.length > 128) {
      error = 'enterCode';
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    try {
      final value = await invites.previewInvite(code.trim());
      if (_current(epoch)) preview = value;
    } catch (failure) {
      if (_current(epoch)) {
        error = failure is CommunityFailure ? failure.code : 'unavailable';
      }
    } finally {
      if (_current(epoch)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> join() async {
    if (!canJoin) return;
    final epoch = _epoch, selected = preview!;
    busy = true;
    error = null;
    notifyListeners();
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    try {
      final result = await invites.acceptInvite(id, selected.previewRef);
      if (_current(epoch)) {
        outcome = result;
        error = result.error;
      }
    } catch (_) {
      if (_current(epoch)) {
        outcome = const CommunityInviteOutcome(
          'unknown',
          error: 'outcomeUnknown',
        );
      }
    } finally {
      if (_current(epoch)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    preview = null;
    super.dispose();
  }
}

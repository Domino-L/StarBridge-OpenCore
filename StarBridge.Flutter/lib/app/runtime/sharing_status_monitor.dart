import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/settings/local_privacy_controller.dart';
import '../../features/settings/sharing_status_presentation.dart';
import '../presence/manual_presence.dart';

enum SharingIndicatorState { sharing, closed, stopping, unknown }

/// How long an issue must last before the shell strip shows it.
Duration serviceNoticeDelay(String? issue) => switch (issue) {
  'waiting' => const Duration(seconds: 15),
  'service' => const Duration(minutes: 5),
  _ => const Duration(seconds: 30),
};

/// App-level projection; polling never publishes. Retry requires a user action.
/// Shell chrome consumes only this read model, not settings implementation.
class SharingStatusMonitor extends ValueNotifier<String?> {
  static const _identityIssues = {'identity', 'identityPending'};
  SharingStatusMonitor({required this.controller, this.presence})
    : super(null) {
    controller.addListener(_changed);
    presence?.addListener(_changed);
    scheduleMicrotask(() {
      if (_disposed) return;
      _changed();
    });
  }
  final LocalPrivacyController controller;
  final ManualPresenceController? presence;
  VoidCallback? _release;
  Timer? _grace;
  // The delay the running grace timer was started with: switching to an issue
  // with a different delay starts it again instead of reusing the old one.
  Duration? _graceDelay;
  bool _overdue = false, _disposed = false;
  int? _epoch;
  bool _retryAvailable = false;
  List<String> _unconfirmedNames = const [];
  List<String> get unconfirmedNames => _unconfirmedNames;
  bool _offline = false;
  bool get isOffline => presence?.isOffline ?? false;
  SharingIndicatorState _indicator = SharingIndicatorState.unknown;
  SharingIndicatorState get indicator => _indicator;

  // A preference, presence mode or successful settings save is not a receipt.
  SharingIndicatorState _projectIndicator() {
    if (controller.status != LocalPrivacyStatus.ready ||
        !controller.hasSaved ||
        !controller.publicationObserved ||
        controller.publicationReadFailures > 0) {
      return SharingIndicatorState.unknown;
    }
    return switch (controller.publicationView.state) {
      'applied' => SharingIndicatorState.sharing,
      'withdrawn' => SharingIndicatorState.closed,
      'withdrawalPending' => SharingIndicatorState.stopping,
      _ => SharingIndicatorState.unknown,
    };
  }

  bool get canRetry =>
      !isOffline &&
      (controller.publicationReadFailures >= 2 ||
          controller.canRetryPublication) &&
      !controller.publicationBusy &&
      controller.status == LocalPrivacyStatus.ready &&
      presence?.snapshot.confirmedMode != PresenceVisibility.invisible;
  Future<void> retry() async {
    if (_disposed || !canRetry) return;
    if (controller.publicationReadFailures >= 2) {
      await controller.refreshPublication();
    } else {
      await controller.applyPublication();
    }
  }

  String? _project() {
    // Ships and activity are seen while he is offline as well.
    if (controller.status == LocalPrivacyStatus.ready) {
      if (controller.stillShared.isNotEmpty) return 'notStopped';
      if (controller.maybeShared.isNotEmpty) return 'maybeShared';
    }
    if (isOffline ||
        controller.status != LocalPrivacyStatus.ready ||
        (!controller.savedPublicationEnabled &&
            controller.publicationView.state != 'withdrawalPending') ||
        presence?.snapshot.confirmedMode == PresenceVisibility.invisible) {
      return null;
    }
    // A stale receipt must not hide a failed read or its read-only retry.
    if (controller.publicationReadFailures >= 2) return 'statusRead';
    if (controller.publicationView.state == 'withdrawalPending') {
      return 'withdrawal';
    }
    if (_unconfirmedNames.isNotEmpty) return 'organizationPending';
    if (!controller.publicationObserved) return null;
    return sharingStatusIssue(controller.publicationView, controller.revision);
  }

  void _clearGrace() {
    _grace?.cancel();
    _grace = null;
    _graceDelay = null;
    _overdue = false;
  }

  void _changed() {
    if (_disposed) return;
    // A deliberate offline choice is not a failed publication observation.
    // Release this chrome's read lease without changing the saved consent.
    if (isOffline) {
      _release?.call();
      _release = null;
    } else if (_release == null) {
      // refresh() may notify synchronously while acquiring the shared lease.
      _release = () {};
      _release = controller.monitorPublication();
    }
    if (_epoch != controller.scopeEpoch) {
      _epoch = controller.scopeEpoch;
      _clearGrace();
    }
    final names = controller.stillShared.isNotEmpty
        ? controller.stillShared
        : controller.maybeShared.isNotEmpty
        ? controller.maybeShared
        : controller.savedCommunityChoicesPending
        ? unconfirmedOrganizationNames(
            controller.savedSettings,
            controller.communityTargets,
          )
        : const <String>[];
    final namesChanged = !listEquals(names, _unconfirmedNames);
    _unconfirmedNames = names;
    final issue = _project();
    // A server that cannot be reached for a few minutes is not worth a banner:
    // 'service' waits five minutes before the strip appears.
    final delayed =
        issue == 'waiting' ||
        issue == 'service' ||
        recoveringSharingIssues.contains(issue);
    if (delayed) {
      final delay = serviceNoticeDelay(issue);
      if (_graceDelay != delay) _clearGrace();
      _graceDelay = delay;
      _grace ??= Timer(delay, () {
        if (_disposed) return;
        _overdue = true;
        _changed();
      });
    } else {
      _clearGrace();
    }
    // ValueNotifier emits only real changes: polling does not re-announce a strip.
    // The Host retries every few seconds while identity is unconfirmed. Each
    // attempt reads as publishing and must not hide the strip, or it blinks.
    final hold = issue == 'waiting' && _identityIssues.contains(value);
    final next = delayed && !_overdue ? (hold ? value : null) : issue;
    final indicator = _projectIndicator();
    final actionChanged =
        _retryAvailable != canRetry ||
        _indicator != indicator ||
        _offline != isOffline;
    _offline = isOffline;
    _indicator = indicator;
    _retryAvailable = canRetry;
    if (value == next) {
      if (actionChanged || namesChanged) notifyListeners();
    } else {
      value = next;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    controller.removeListener(_changed);
    presence?.removeListener(_changed);
    _release?.call();
    _clearGrace();
    super.dispose();
  }
}

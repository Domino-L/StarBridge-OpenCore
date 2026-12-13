import 'dart:async';

import '../../features/settings/community_sharing.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../features/settings/event_sharing_controller.dart';
import '../../features/settings/event_save_settlement.dart';
import 'community_join_pending_store.dart';
import 'community_sharing_recovery.dart';
import 'community_sharing_explicit_save.dart';

final _terminatedPending = Expando<Map<(String, String), PendingJoinChoice?>>();

/// The journal has no consent basis. Restoring it must capture unknown, not now.
void restorePendingEventChoices(
  PendingJoinChoices pending,
  Map<(String, String), EventSaveBasis?> bases,
  PendingJoinChoices stored,
) {
  for (final entry in stored.entries) {
    if (pending.containsKey(entry.key)) continue;
    pending[entry.key] = entry.value;
    if (entry.value.events != null) bases[entry.key] = null;
  }
}

bool Function() eventConflictCurrent(
  CommunitySharingRecovery recovery,
  String owner,
  CommunitySharingTarget target,
) {
  final epoch = recovery.privacy.scopeEpoch;
  final generation = recovery.sessionGeneration?.call();
  return () =>
      !recovery.isDisposed() &&
      recovery.currentOwner() == owner &&
      recovery.privacy.scopeEpoch == epoch &&
      recovery.sessionGeneration?.call() == generation &&
      recovery.hasMembership(target) &&
      recovery.pendingChoice(communityJoinMembership(target))?.events == null;
}

bool mayInvalidateEventPending(
  CommunitySharingRecovery recovery,
  CommunitySharingTarget target,
) {
  final versions = _terminatedPending[recovery];
  final key = communityJoinMembership(target);
  if (versions == null || !versions.containsKey(key)) return true;
  final expected = versions.remove(key);
  return identical(recovery.pendingChoice(key), expected);
}

/// Capture identities at dispatch; a later pending version must survive conflict.
void Function() captureEventTermination(
  CommunitySharingRecovery recovery,
  String owner,
  Iterable<CommunitySharingTarget> targets,
) {
  final pending = {
    for (final target in targets)
      target: recovery.pendingChoice(communityJoinMembership(target)),
  };
  return () {
    final versions = _terminatedPending[recovery] ??= {};
    for (final entry in pending.entries) {
      final key = communityJoinMembership(entry.key);
      versions[key] = entry.value;
      if (entry.value != null &&
          identical(
            recovery.pendingChoice(communityJoinMembership(entry.key)),
            entry.value,
          )) {
        recovery.rememberPending(
          owner,
          entry.key,
          entry.value!.without('events'),
        );
        versions[key] = recovery.pendingChoice(key);
      }
    }
  };
}

Future<EventSaveOutcome> saveEventsWithTermination(
  CommunitySharingRecovery recovery,
  CommunitySharingExplicitSave explicit,
  String ownerKey,
  Map<CommunitySharingTarget, EventSharingChoice?> choices,
  Future<EventSaveOutcome> Function(void Function(int), bool Function()) save,
) {
  final owner = recovery.accountKey == null
      ? ownerKey.substring(ownerKey.indexOf(':') + 1)
      : recovery.accountKey!() ?? recovery.currentOwner();
  if (owner != null) {
    eventConflictTermination[choices] = () => captureEventTermination(
      recovery,
      owner,
      choices.keys.where((target) => choices[target] != null),
    );
  }
  return explicit.saveEvents(ownerKey, choices, save);
}

void rememberPendingEventBasis(
  Map<(String, String), EventSaveBasis?> bases,
  (String, String) key,
  PendingJoinChoice pending,
  EventSaveBasis? basis, {
  bool captured = false,
}) {
  if (pending.events == null) {
    bases.remove(key);
  } else if (captured || basis != null) {
    bases[key] = basis;
  }
}

/// Capture once at admission, before retry refreshes can advance the baseline.
EventSaveBasis? pendingEventBasis(
  Map<(String, String), EventSaveBasis?> bases,
  EventSharingController? controller,
  CommunitySharingTarget target,
  EventSharingChoice choice,
) => bases.putIfAbsent(
  communityJoinMembership(target),
  () => choice.effectiveTypes == 0
      ? null
      : capturePendingEventBasis(controller, target, choice),
);

EventSaveBasis? capturePendingEventBasis(
  EventSharingController? controller,
  CommunitySharingTarget target,
  EventSharingChoice choice,
) {
  if (controller?.canEdit != true ||
      !controller!.targets!.communities.any(
        (row) => row.code == target.code && row.joinedAt == target.joinedAt,
      )) {
    return null;
  }
  return EventSaveBasis(
    revision: controller.snapshot!['revision'] as int,
    memberships: {
      for (final row in controller.targets!.communities) row.code: row.joinedAt,
    },
    choices: {target.code: controller.choice(target.code)},
    edits: {target.code: choice},
  );
}

/// Preserve only the intersected intent when transport fails after settlement.
void retainNarrowedEventRetry(
  CommunitySharingRecovery recovery,
  String owner,
  CommunitySharingTarget target,
  PendingJoinChoice? previous,
  EventSharingChoice? narrowed,
  int? revision,
) {
  if (previous == null || narrowed == null) return;
  recovery.rememberPending(
    owner,
    target,
    PendingJoinChoice(
      scopeFields: previous.scopeFields,
      events: narrowed,
      hangar: previous.hangar,
      eventRevision: revision,
      hangarVersion: previous.hangarVersion,
      automatic: previous.automatic,
      explicitEvents: true,
      explicitHangar: previous.explicitHangar,
    ),
  );
  unawaited(recovery.saveEvents(owner, target, narrowed, defer: true));
}

import 'dart:async';

import '../../features/communities/community_hangar_sharing_port.dart';
import '../../features/settings/community_sharing.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../features/settings/event_save_settlement.dart';
import '../../features/settings/event_sharing_controller.dart';
import '../../features/settings/local_privacy_controller.dart';

typedef CommunityExplicitSaveScope = (
  String owner,
  int? generation,
  String lane,
);

typedef SettleCommunityExplicitSave = void Function(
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
});

/// Owns the explicit write queue and the intents that can supersede a retry.
final class CommunitySharingExplicitSave {
  CommunitySharingExplicitSave({
    required this.privacy,
    required this.accountKey,
    required this.sessionGeneration,
    required this.readOwner,
    required this.acceptOwner,
    required this.currentOwner,
    required this.isDisposed,
    required this.retryFlights,
    required this.scheduleRetry,
    required this.hasMembership,
    required this.prunePending,
    required this.settleLane,
    required this.hangarSharing,
    required this.invalidateEvents,
  });

  final LocalPrivacyController privacy;
  final String? Function()? accountKey;
  final int? Function()? sessionGeneration;
  final Future<String?> Function() readOwner;
  final bool Function(String) acceptOwner;
  final String? Function() currentOwner;
  final bool Function() isDisposed;

  // 仅供 explicit_save 使用，由 recovery 提供在途重试和待办的结算入口。
  final Iterable<Future<bool>> Function(CommunityExplicitSaveScope)
  retryFlights;
  final void Function() scheduleRetry;
  final bool Function(CommunitySharingTarget) hasMembership;
  final void Function() prunePending;
  final SettleCommunityExplicitSave settleLane;
  final CommunityHangarSharingPort? hangarSharing;
  final void Function(String, Iterable<CommunitySharingTarget>)
  invalidateEvents;
  final _eventVersions = <(String, String?, String?), int>{};
  int eventVersion(String owner, CommunitySharingTarget? target) =>
      _eventVersions[(owner, target?.code.toLowerCase(), target?.joinedAt)] ??
      0;

  void invalidateEventScopes(
    String owner,
    Iterable<CommunitySharingTarget?> scopes,
  ) {
    final targets = scopes.toList();
    for (final target in targets) {
      _eventVersions[(owner, target?.code.toLowerCase(), target?.joinedAt)] =
          eventVersion(owner, target) + 1;
    }
    invalidateEvents(owner, targets.whereType<CommunitySharingTarget>());
  }

  final _explicitTails = <CommunityExplicitSaveScope, Future<void>>{};
  final _latestExplicit = <(CommunityExplicitSaveScope, int, String), Object>{};

  String? get _owner => currentOwner();
  bool get _disposed => isDisposed();

  bool isSaving(CommunityExplicitSaveScope scope) =>
      _explicitTails.containsKey(scope);

  bool hasIntent(String owner, String lane, String code) => _latestExplicit
      .containsKey((_scope(owner, lane), privacy.scopeEpoch, code));

  void clearIntents() => _latestExplicit.clear();

  CommunityExplicitSaveScope _scope(String owner, String lane) =>
      (owner, sessionGeneration?.call(), lane);

  bool _current(CommunityExplicitSaveScope scope) =>
      !_disposed &&
      (_owner == null || _owner == scope.$1) &&
      _scope(scope.$1, scope.$3) == scope;

  Future<T> _withExplicitSave<T>(
    CommunityExplicitSaveScope scope,
    Set<String> changedCodes, {
    required Set<String> displayedCodes,
    required int epoch,
    required T stale,
    required T failed,
    required Future<T> Function(bool Function()) save,
    required void Function(T?, Set<String>) settle,
  }) async {
    final previous = _explicitTails[scope];
    final done = Completer<void>();
    _explicitTails[scope] = done.future;
    final intent = Object();
    // Only a new edit supersedes a queued edit before the new save succeeds.
    for (final code in changedCodes) {
      _latestExplicit[(scope, epoch, code)] = intent;
    }
    bool current() => _current(scope) && epoch == privacy.scopeEpoch;
    Set<String> latest() => {
      for (final code in displayedCodes)
        if (identical(_latestExplicit[(scope, epoch, code)], intent) ||
            !changedCodes.contains(code) &&
                !_latestExplicit.containsKey((scope, epoch, code)))
          code,
    };
    try {
      if (previous != null) await previous;
      // Each editor writes a complete snapshot with one version per channel.
      await Future.wait(retryFlights(scope));
      if (!current()) return stale;
      final before = await readOwner();
      if (!current() || before != null && before != scope.$1) return stale;
      if (before == null) {
        if (_owner == scope.$1) settle(null, latest());
        return stale;
      }
      if (!acceptOwner(before) || !current()) return stale;
      T result;
      try {
        result = await save(current);
      } on Object {
        result = failed;
      }
      if (!current() || _owner != scope.$1) return stale;
      final after = await readOwner();
      if (!current() || _owner != scope.$1) return stale;
      // Retain the latest intent without accepting the outcome until the
      // original account is available again.
      if (after == null) {
        if (result == EventSaveOutcome.conflict) {
          settle(result, latest());
          return result;
        }
        settle(null, latest());
        return stale;
      }
      if (after != scope.$1) return stale;
      settle(result, latest());
      return result;
    } finally {
      for (final code in changedCodes) {
        final key = (scope, epoch, code);
        if (identical(_latestExplicit[key], intent)) {
          _latestExplicit.remove(key);
        }
      }
      if (identical(_explicitTails[scope], done.future)) {
        _explicitTails.remove(scope);
      }
      done.complete();
      scheduleRetry();
    }
  }

  Future<EventSaveOutcome> saveEvents(
    String ownerKey,
    Map<CommunitySharingTarget, EventSharingChoice?> choices,
    Future<EventSaveOutcome> Function(void Function(int), bool Function()) save,
  ) {
    final owner = accountKey == null
        ? ownerKey.substring(ownerKey.indexOf(':') + 1)
        : accountKey!() ?? _owner;
    if (owner == null) return Future.value(EventSaveOutcome.stale);
    final edited = [
      for (final entry in choices.entries)
        if (entry.value != null) entry.key,
    ];
    final versions = <CommunitySharingTarget?, int>{
      for (final target in edited) target: eventVersion(owner, target),
      if (eventExplicitBases[choices]?.edits.containsKey(null) == true)
        null: eventVersion(owner, null),
    };
    final invalid = eventInvalidScopes[choices] = <String?>{};
    bool versionCurrent() => versions.entries.every(
      (entry) =>
          invalid.contains(entry.key?.code) ||
          eventVersion(owner, entry.key) == entry.value,
    );
    int? revision;
    return _withExplicitSave(
      _scope(owner, 'events'),
      {
        for (final entry in choices.entries)
          if (entry.value != null) entry.key.code.toLowerCase(),
      },
      displayedCodes: choices.keys
          .map((target) => target.code.toLowerCase())
          .toSet(),
      epoch: privacy.scopeEpoch,
      stale: EventSaveOutcome.stale,
      failed: EventSaveOutcome.failed,
      save: (current) {
        invalid.addAll(
          versions.entries
              .where((entry) => eventVersion(owner, entry.key) != entry.value)
              .map((entry) => entry.key?.code),
        );
        return save(
          (value) => revision = value,
          () => current() && versionCurrent(),
        );
      },
      settle: (outcome, latest) {
        if (outcome == EventSaveOutcome.stale) return;
        final conflicts = eventConflictScopes[choices] ?? const <String?>{};
        if (outcome == EventSaveOutcome.conflict || conflicts.isNotEmpty) {
          invalidateEventScopes(
            owner,
            versions.keys.where(
              (target) =>
                  conflicts.contains(target?.code) &&
                  !invalid.contains(target?.code),
            ),
          );
        }
        final saved = outcome == EventSaveOutcome.saved;
        for (final entry in choices.entries) {
          if (invalid.contains(entry.key.code)) continue;
          if (outcome == EventSaveOutcome.conflict &&
              conflicts.contains(entry.key.code)) {
            continue;
          }
          if (!latest.contains(entry.key.code.toLowerCase())) continue;
          final confirmed = eventExplicitReadbacks[choices]?[entry.key];
          final displayed = eventExplicitDisplayedChoices[choices]?[entry.key];
          final refusal = entry.value == null && displayed?.effectiveTypes == 0
              ? displayed
              : null;
          if (!saved && entry.value == null && confirmed == null) {
            if (refusal == null) continue;
          }
          settleLane(
            owner,
            'events',
            saved ||
                outcome == EventSaveOutcome.conflict ||
                confirmed != null &&
                    (entry.value == null ||
                        entry.value!.effectiveTypes == 0 &&
                            confirmed.effectiveTypes == 0),
            target: entry.key,
            onlyIfPending: entry.value == null,
            events:
                eventSettledEdits[choices]?[entry.key.code] ??
                entry.value ??
                confirmed ??
                (saved ? null : refusal),
            eventRevision: revision,
            eventBasis: eventExplicitBases[choices],
          );
        }
      },
    );
  }

  Future<HangarExplicitSave> captureHangarSave() async {
    final epoch = privacy.scopeEpoch;
    final generation = sessionGeneration?.call();
    final owner = await readOwner();
    const stale = CommunityHangarSharingOutcome(
      'rejected',
      error: 'refreshRequired',
    );
    Future<CommunityHangarSharingOutcome> staleSave(
      Map<String, bool> _,
      Set<String> _,
      Future<CommunityHangarSharingOutcome> Function(
        void Function(String?),
        bool Function(),
        Future<bool> Function(Set<String>),
      )
      _,
    ) async => stale;

    if (owner == null ||
        _disposed ||
        epoch != privacy.scopeEpoch ||
        generation != sessionGeneration?.call() ||
        !acceptOwner(owner)) {
      return staleSave;
    }
    final scope = (owner, generation, 'hangar');
    final refreshed = await privacy.refreshCommunityTargets();
    // A cached membership can identify a pending choice during a directory
    // outage. Saving still requires a fresh membership check.
    final targets = privacy.communityTargets;
    if (!_current(scope) ||
        epoch != privacy.scopeEpoch ||
        (!refreshed && !privacy.communityTargetsFailed) ||
        targets == null) {
      return staleSave;
    }
    final memberships = {
      for (final target in targets.communities)
        target.code.toLowerCase(): target,
    };

    Future<CommunityHangarSharingOutcome> explicitSave(
      Map<String, bool> choices,
      Set<String> changedCodes,
      Future<CommunityHangarSharingOutcome> Function(
        void Function(String?),
        bool Function(),
        Future<bool> Function(Set<String>),
      )
      save,
    ) {
      final displayed = [for (final code in choices.keys) ?memberships[code]];
      String? version;
      bool? membershipsRefreshed;
      final confirmed = <String, bool>{};
      return _withExplicitSave(
        scope,
        changedCodes,
        displayedCodes: choices.keys.toSet(),
        epoch: epoch,
        stale: stale,
        failed: stale,
        save: (current) async {
          final result = await save((value) => version = value, current, (
            additions,
          ) async {
            membershipsRefreshed = await privacy.refreshCommunityTargets();
            if (membershipsRefreshed != true) {
              return false;
            }
            if (!current() || await readOwner() != owner || !current()) {
              return false;
            }
            prunePending();
            // CONSENT-STATE #26/#28: only new grants require the captured
            // membership. Unrelated expiry must never block a withdrawal.
            return additions.every(
              (code) =>
                  memberships[code] != null &&
                  hasMembership(memberships[code]!),
            );
          });
          if (result.error == 'membershipChanged') {
            if (!await privacy.refreshCommunityTargets() ||
                !current() ||
                await readOwner() != owner ||
                !current()) {
              return result;
            }
            prunePending();
          }
          if (result.status == 'accepted' ||
              const {
                'membershipChanged',
                'privacy_publication.consent_required',
                'privacy_local.sharing_paused',
                'privacy_local.invisible',
              }.contains(result.error)) {
            try {
              final snapshot = await hangarSharing?.readHangarSharing();
              if (snapshot?.usesExplicitTargets == true) {
                for (final row in snapshot!.options) {
                  if (row.communityCode != null) {
                    confirmed[row.communityCode!.toLowerCase()] = row.selected;
                  }
                }
              }
            } on Object {
              // No readback means no confirmation of a pending refusal.
            }
          }
          return result;
        },
        settle: (outcome, latest) {
          final saved = outcome?.status == 'accepted';
          for (final target in displayed) {
            // A skipped refresh (for example during a silent settings read)
            // cannot attach a new positive intent to the cached membership.
            if (membershipsRefreshed == false &&
                !privacy.communityTargetsFailed &&
                choices[target.code.toLowerCase()] == true) {
              continue;
            }
            if (outcome?.error == 'membershipChanged' &&
                !privacy.communityTargetsFailed &&
                !hasMembership(target)) {
              continue;
            }
            final code = target.code.toLowerCase();
            if (!latest.contains(code)) continue;
            final changed = changedCodes.contains(code);
            final actual = confirmed[code];
            // CONSENT-STATE #12: an unchanged displayed refusal can replace
            // a positive pending choice even when the directory is unavailable.
            if (!saved &&
                !changed &&
                actual == null &&
                choices[code] != false) {
              continue;
            }
            settleLane(
              owner,
              'hangar',
              changed
                  ? saved || choices[code] == false && actual == false
                  : saved || actual != null,
              target: target,
              onlyIfPending: !changed,
              hangar: changed
                  ? choices[code]
                  : actual ?? (saved ? null : choices[code]),
              hangarVersion: version,
            );
          }
        },
      );
    }

    return explicitSave;
  }
}

EventSaveBasis basisEditing(
  EventSaveBasis basis,
  Map<String?, EventSharingChoice> edits,
) => EventSaveBasis(
  revision: basis.revision,
  memberships: basis.memberships,
  choices: basis.choices,
  edits: edits,
  revisions: basis.revisions,
);

/// Null while the activity settings do not know this membership.
EventSharingChoice? activityChoice(
  EventSharingController? events,
  CommunitySharingTarget target,
) {
  if (events?.canEdit != true) return null;
  final known = events!.targets!.communities.any(
    (row) => row.code == target.code && row.joinedAt == target.joinedAt,
  );
  return known ? events.choice(target.code) : null;
}

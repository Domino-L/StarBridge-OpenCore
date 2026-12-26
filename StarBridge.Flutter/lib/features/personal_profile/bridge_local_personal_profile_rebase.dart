import 'personal_profile_edit_groups.dart';
import 'personal_profile_inherited_groups.dart';
import 'personal_profile_models.dart';
import 'personal_profile_owner_lock.dart';
import 'personal_profile_port.dart';
import 'personal_profile_presentation.dart';

const staleProfileEdit = PersonalProfileActionResult(
  PersonalProfileActionOutcome.rejected,
  requiresReload: true,
  failureKey: 'profile.error.refreshBeforeSave',
);

const _retryProfileEdit = PersonalProfileActionResult(
  PersonalProfileActionOutcome.rejected,
  failureKey: 'profile.error.retryCurrentDraft',
);

const confirmProfileEditConflict = PersonalProfileActionResult(
  PersonalProfileActionOutcome.rejected,
  failureKey: 'profile.error.confirmConflictingGroups',
);

/// The visible draft stays based on the page opened by the user. Only groups
/// for which we showed a conflict can use the newly observed comparison point
/// on the next explicit Save.
final class VersionedProfileEditBaseline {
  VersionedProfileEditBaseline(this._opened, [this._displayed])
    : _lastRevision = _opened.revision;

  static VersionedProfileEditBaseline? of(PersonalProfileSnapshot displayed) =>
      switch (displayed.presentation) {
        final page? => VersionedProfileEditBaseline(page, displayed),
        null => null,
      };

  final PersonalProfilePresentation _opened;
  final PersonalProfileSnapshot? _displayed;
  final _reviewed = <String, PersonalProfilePresentation>{};
  final _confirmed =
      <
        String,
        ({PersonalProfileSnapshot snapshot, Map<String, Object?> fields})
      >{};
  int _lastRevision;

  bool _renamed = false;

  bool get hasConfirmedGroups => _confirmed.isNotEmpty;

  /// Saving without changing anything confirms every group an automatic save
  /// left on this device. A name changed in this editor, even back again, is
  /// a change of its own: [rename].
  Map<String, Map<String, Object?>> pendingGroups(
    PersonalProfileEdit edit,
    Map<String, Map<String, Object?>> openedGroups, [
    bool rename = false,
  ]) {
    _renamed |= rename;
    final displayed = _displayed;
    final confirms =
        displayed != null &&
        !_renamed &&
        _confirmed.isEmpty &&
        openedGroups.isEmpty &&
        edit.callSign.trim() == displayed.callSign.trim() &&
        edit.visibility == displayed.visibility;
    final shown = displayed == null
        ? const <String, Map<String, Object?>>{}
        : shownInheritedGroups(displayed, edit, {
            ...openedGroups.keys,
            ..._confirmed.keys,
            if (confirms) ...?displayed.local?.heldGroups,
          });
    final pending = {...openedGroups, ...shown};
    for (final entry in _confirmed.entries) {
      final group = entry.key;
      final (:snapshot, :fields) = entry.value;
      if (shown[group] case final whole?) {
        // Already saved as shown: only a different draft is sent, again as a
        // whole. A field it no longer names was emptied since.
        final next = {
          for (final field in fields.entries)
            field.key: switch (field.value) {
              String() => '',
              Map() => const <String, Object?>{},
              _ => const <Object?>[],
            },
          ...whole,
        };
        if (next.entries.every(
          (field) => _sameField(group, field.value, fields[field.key]),
        )) {
          pending.remove(group);
        } else {
          pending[group] = next;
        }
        continue;
      }
      final changes = {...?openedGroups[group]};
      final sinceConfirmation = personalProfileEditGroups(
        snapshot,
        edit,
      )[group];
      for (final field in fields.entries) {
        if (!changes.containsKey(field.key)) {
          // The draft can be changed back to its opening value after a
          // partial save. Treat that as a new edit against the confirmed page.
          if (sinceConfirmation?.containsKey(field.key) == true) {
            changes[field.key] = sinceConfirmation![field.key];
          }
        } else if (_sameField(group, changes[field.key], field.value)) {
          changes.remove(field.key);
        }
      }
      if (changes.isEmpty) {
        pending.remove(group);
      } else {
        pending[group] = changes;
      }
    }
    return pending;
  }

  static bool _sameField(String group, Object? left, Object? right) =>
      group == 'playStyle'
      ? PersonalProfilePresentation.samePlayStyleField(left, right)
      : PersonalProfilePresentation.sameValue(left, right);

  Future<PersonalProfileActionResult> save({
    required PersonalProfileOwnerLock owner,
    required PersonalProfilePresentationWriter writer,
    required Future<PersonalProfileSnapshot> Function() readLatest,
    required bool Function() current,
    required bool Function() sameOwner,
    required Map<String, Map<String, Object?>> groups,
  }) async {
    ({PersonalProfilePresentation page, bool refreshRequested})? previousWrite;
    // R1: a second re-read request may come from a write check that already
    // saw another account; one more owner-checked read tells the two apart.
    var ownerCheckOnly = false;
    for (;;) {
      final latest = await readLatest();
      if (!current()) return staleProfileEdit;
      if (latest.availability == PersonalProfileAvailability.available &&
          !sameOwner()) {
        return staleProfileEdit;
      }
      if (ownerCheckOnly) return _retryProfileEdit;
      final fresh = latest.presentation;
      if (!latest.allowEditing ||
          fresh == null ||
          fresh.revision < _lastRevision ||
          owner.confirmationNewerThan(fresh) != null) {
        return _retryProfileEdit;
      }
      _lastRevision = fresh.revision;
      // The draft was made for another kind of page. Nothing is guessed: the
      // owner looks at the page as it is now.
      if (groups.keys.any(
        (group) => inheritedGroupOutdated(group, _opened, fresh),
      )) {
        return staleProfileEdit;
      }
      final conflicts = groups.keys
          .where(
            (group) => !(_reviewed[group] ?? _opened).sameGroup(group, fresh),
          )
          .toList();
      if (conflicts.isNotEmpty) {
        for (final group in conflicts) {
          _reviewed[group] = fresh;
        }
        return confirmProfileEditConflict;
      }
      if (previousWrite case (:final page, refreshRequested: false)
          when page.revision == fresh.revision &&
              page.sourceVersion == fresh.sourceVersion) {
        return _retryProfileEdit;
      }
      final written = completeInheritedGroups(groups, _opened, fresh);
      final result = await writer.savePresentation(fresh, written);
      if (!current()) return staleProfileEdit;
      if (result.outcome == PersonalProfileActionOutcome.completed) {
        if (result.confirmedProfile case final saved?) {
          owner.confirm(saved);
          for (final entry in written.entries) {
            _confirmed[entry.key] = (
              snapshot: saved,
              fields: {...?_confirmed[entry.key]?.fields, ...entry.value},
            );
            _reviewed[entry.key] = saved.presentation!;
          }
        }
        return result;
      }
      final refreshRequested = result.failureKey == staleProfileEdit.failureKey;
      if (refreshRequested ||
          result.failureKey == 'profile.error.writeConflict') {
        if (refreshRequested && !sameOwner()) return staleProfileEdit;
        if (previousWrite != null) {
          if (!refreshRequested) return _retryProfileEdit;
          ownerCheckOnly = true;
          continue;
        }
        // A fresh read can renew the write lease without changing the page.
        previousWrite = (page: fresh, refreshRequested: refreshRequested);
        continue;
      }
      // The next user-initiated attempt starts with a fresh, owner-checked
      // read even if this write's acknowledgement was lost.
      return PersonalProfileActionResult(
        result.outcome,
        failureKey: result.failureKey == 'profile.error.writeUnconfirmed'
            ? 'profile.error.draftSaveUnconfirmed'
            : result.failureKey,
      );
    }
  }
}

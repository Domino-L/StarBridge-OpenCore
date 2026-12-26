import 'dart:io';

import '../../features/settings/community_sharing.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../features/settings/event_sharing_controller.dart';
import 'community_join_pending_store.dart';
import 'community_sharing_explicit_save.dart' show basisEditing;
import 'community_sharing_recovery.dart' show communityJoinMembership;

/// His choices that are not carried out yet, and their file.
final class JoinPendingBook {
  JoinPendingBook(this._store, this._isOwner);
  final CommunityJoinPendingStore? _store;
  final bool Function(String owner) _isOwner;
  final PendingJoinChoices choices = {};
  final bases = <(String, String), EventSaveBasis?>{};

  /// The last change is not in the file yet, or the file could not be read.
  /// Each retry tries again.
  bool unwritten = false;

  /// Nothing is written over a file that has not been read.
  bool _read = false;

  /// What was decided before that. It counts, and not what the file says.
  final _decided = <((String, String), String)>{};

  /// Counts his choices made elsewhere in this program.
  final _chosen = <((String, String), String), int>{};
  int chosen((String, String) key, String lane) => _chosen[(key, lane)] ?? 0;
  void chose((String, String) key, String lane) {
    _chosen[(key, lane)] = chosen(key, lane) + 1;
    if (!_read) _decided.add((key, lane));
  }

  /// Takes in what the file says; false while it cannot be read.
  bool load(String owner, {bool removeDifferentOwner = true}) {
    if (_store == null) return true;
    final PendingJoinChoices stored;
    try {
      stored = answeredJoinChoices(
        _store.read(owner, removeDifferentOwner: removeDifferentOwner),
      );
    } on FileSystemException {
      unwritten = true;
      return false;
    }
    for (final MapEntry(:key, value: choice) in stored.entries) {
      if (_read && choices.containsKey(key)) continue;
      var kept = choice;
      for (final lane in const ['scope', 'events', 'hangar']) {
        if (_decided.contains((key, lane))) kept = kept.without(lane);
      }
      final now = choices[key];
      if (kept.events != null && now?.events == null) bases[key] = null;
      kept = now == null ? kept : now.over(kept);
      if (!kept.isEmpty) choices[key] = kept;
    }
    _read = true;
    _decided.clear();
    return true;
  }

  void forget() {
    choices.clear();
    bases.clear();
    _decided.clear();
    unwritten = _read = false;
  }

  /// Whether they are in their file now.
  bool persist(String owner) {
    if (!_isOwner(owner) || _store == null) return true;
    if (!_read && !load(owner)) return false;
    return !(unwritten = !_store.replace(owner, choices));
  }

  void replace((String, String) key, PendingJoinChoice? choice) {
    if (!_read) {
      for (final lane in const ['scope', 'events', 'hangar']) {
        if (choices[key]?.of(lane) != choice?.of(lane)) {
          _decided.add((key, lane));
        }
      }
    }
    if (choice?.events == null) bases.remove(key);
    choice == null || choice.isEmpty
        ? choices.remove(key)
        : choices[key] = choice;
  }

  /// What was read for a refusal. It survives unrelated writes: each try reads
  /// again and checks the membership before it switches off.
  bool read(
    String owner,
    (String, String) key, {
    int? eventRevision,
    String? hangarVersion,
  }) {
    final choice = choices[key];
    if (choice == null) return false;
    choices[key] = choice.copyWith(
      eventRevision: eventRevision,
      hangarVersion: hangarVersion,
    );
    persist(owner);
    return true;
  }

  /// What he refuses counts at once, whether or not anything can be read.
  void refuse(
    String owner,
    (String, String) key, {
    required bool scope,
    required bool hangar,
    required EventSharingChoice? events,
  }) {
    if (!_isOwner(owner)) return;
    if (events != null) bases[key] = null;
    replace(
      key,
      (choices[key] ?? const PendingJoinChoice()).copyWith(
        scopeFields: scope ? 0 : null,
        hangar: hangar ? false : null,
        events: events,
      ),
    );
    persist(owner);
  }

  /// What is to be shared now; false, and nothing changed, when it could not be
  /// written down.
  bool intend(
    String owner,
    CommunitySharingTarget target, {
    required int? fields,
    required bool hangar,
    required EventSharingChoice? events,
    required EventSaveBasis? basis,
  }) {
    if (!_isOwner(owner) || !_read && !load(owner)) return false;
    final key = communityJoinMembership(target);
    final before = choices[key], was = bases[key];
    replace(
      key,
      (before ?? const PendingJoinChoice()).copyWith(
        scopeFields: fields,
        hangar: hangar ? true : null,
        events: events,
      ),
    );
    if (events != null) {
      bases[key] = basis == null
          ? null
          : basisEditing(basis, {target.code: events});
    }
    if (persist(owner)) return true;
    replace(key, before);
    if (before?.events != null) bases[key] = was;
    return false;
  }
}

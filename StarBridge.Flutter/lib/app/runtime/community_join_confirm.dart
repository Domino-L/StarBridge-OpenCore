import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;

import '../../features/settings/community_join_answer.dart';
import '../../features/settings/community_join_hangar_choice.dart';
import '../../features/settings/community_join_offer.dart';
import '../../features/settings/community_sharing.dart';
import '../../features/settings/event_save_settlement.dart';
import '../../features/settings/event_scope_editor.dart';
import '../../features/settings/local_privacy_controller.dart';
import 'community_event_retry_settlement.dart';
import 'community_sharing_explicit_save.dart';
import 'community_sharing_recovery.dart';

/// What is saved for this membership.
CommunitySharingScope? savedScope(
  LocalPrivacyController privacy,
  CommunitySharingTarget target,
) => privacy.savedSettings?.communities?.where(target.matches).firstOrNull;

/// What the dialog shows and starts from: his row, or the one he would get.
JoinShown shownFor(
  LocalPrivacyController privacy,
  CommunitySharingTarget target, {
  bool locked = false,
  bool? hangar,
  EventSharingChoice? events,
}) => JoinShown(
  savedScope(privacy, target) ??
      privacy.joinOffer(target) ??
      target.choice(fields: 0),
  saved: savedScope(privacy, target) != null,
  locked: locked,
  hangar: hangar,
  events: events,
);

/// Why the four items are written or not. After [unread] they are off, or as
/// they were, and nothing else may be shared.
enum ScopeWrite { saved, changed, unread, failed }

/// Writes the four items for one membership and nothing else. Only sharing one
/// of them where nobody could see him changes who can, to those [shown] names.
/// What is shared is written over the row that was [shown] and no other;
/// switching off never waits for that.
Future<ScopeWrite> writeJoinedScope(
  LocalPrivacyController privacy,
  CommunitySharingTarget target, {
  required int fields,
  required bool sharing,
  required bool Function() current,
  required void Function() persist,
  JoinShown? shown,
}) async {
  final saved = savedScope(privacy, target);
  final before = shownFor(privacy, target).row;
  if (shown != null &&
      !(shown.same(before) && shown.saved == (saved != null))) {
    return ScopeWrite.changed;
  }
  final next = shown == null
      ? before.copyWith(fields: 0)
      : shown.answered(fields);
  final looked = saved == null || sharing || next.fields != 0
      ? await privacy.withCurrentLimits(next, sharing: sharing)
      : next;
  // Without its people nothing is shared, but a row he has can be switched off.
  if (looked == null && (saved == null || shown != null)) {
    return ScopeWrite.unread;
  }
  final row = looked ?? next;
  final done = looked == null ? ScopeWrite.unread : ScopeWrite.saved;
  if (!current() || !privacy.canEdit) return ScopeWrite.failed;
  if (jsonEncode(saved) == jsonEncode(row)) {
    persist();
    return done;
  }
  final wasDirty = privacy.dirty;
  if (privacy.draft?.communities == null) privacy.openCommunityChoices();
  if (!privacy.editCommunity(row)) return ScopeWrite.failed;
  final staged = privacy.draft;
  final result = await privacy
      .save(
        onlyCommunity: target.code,
        beforeWrite: current,
        onLocalCommitted: persist,
      )
      .onError<FormatException>((_, _) => false);
  if (!result && !wasDirty && identical(privacy.draft, staged)) {
    privacy.discard();
  }
  return result ? done : ScopeWrite.failed;
}

/// One press of the dialog, from beginning to end. It starts from what is so
/// now and remembers nothing of an earlier press:
///
/// 1. what is refused is written down before anything is read;
/// 2. account, organizations, his row, ships and activity are read;
/// 3. what is to be shared is written down;
/// 4. ships and activity are switched off, whatever becomes of the rest;
/// 5. the four items are saved, after looking up everybody he singled out;
/// 6. only then ships and activity are switched on.
final class JoinConfirm {
  JoinConfirm(
    this.recovery,
    this.owner,
    this.target, {
    required this.open,
    required this.offersHangar,
    required this.offersEvents,
    required bool? hangar,
    required EventSharingChoice? events,
  }) : _drawnHangar = hangar {
    // Not saved the last time, it still goes by what he was shown then.
    if (events != null) {
      _drawnEvents = recovery.eventBasisFor(_key);
      if (recovery.pendingChoice(_key)?.events == null) {
        _drawnEvents ??= _basis();
      }
    }
  }
  final CommunitySharingRecovery recovery;
  final String owner;
  final CommunitySharingTarget target;

  /// Whether the dialog is still there; what is refused does not need it.
  final bool Function() open;
  final bool offersHangar, offersEvents;

  /// What was shared when the dialog was last drawn, as far as it was read.
  bool? _drawnHangar;

  /// For activity with the revision it was read at. They change together, and
  /// only when he is shown what was read or it was saved here: nothing is
  /// shared by a revision he has not seen.
  EventSaveBasis? _drawnEvents;
  EventSharingChoice? _choice(EventSaveBasis? basis) =>
      basis?.choices[target.code];
  EventSaveBasis? _basis() =>
      capturePendingEventBasis(recovery.eventController, target, _off);

  /// Whether [answer] shares more than is shared [now], and he has not been
  /// shown that, or it was changed since.
  bool _unseen(
    EventSharingChoice now,
    EventSharingChoice answer,
    EventSaveBasis? drawn,
  ) {
    if (answer.effectiveTypes & ~now.effectiveTypes == 0) return false;
    final read = _basis();
    return drawn == null ||
        read == null ||
        _choice(drawn) != now ||
        drawn.basisRevision != read.basisRevision ||
        !mapEquals(drawn.memberships, read.memberships);
  }

  /// What was shared when he last pressed.
  bool? _pressedHangar;
  EventSharingChoice? _pressedEvents;

  /// What is still to be switched off is about to change, so not known. What
  /// he shares and is not so any more is shown as it is: the next press counts
  /// for what is read here, so he has to see it.
  Future<void> _look(
    JoinResult result,
    JoinAnswer answer,
    JoinShown shown,
  ) async {
    // Read by now, though nothing was compared with it: the organizations could
    // not be read after his settings were.
    if (!shown.locked &&
        answer.fields != 0 &&
        result.scope == false &&
        result.fields == null &&
        _privacy.savedSettings != null) {
      final now = draw(locked: false);
      if (!shown.same(now.row) || shown.saved != now.saved) {
        result.fields = now.saved ? now.row.fields : 0;
      }
    }
    if (offersHangar) {
      final now = await _ships();
      final before = result.hangar == true
          ? answer.hangar
          : _pressedHangar ?? _drawnHangar;
      if (result.hangarChanged ||
          answer.hangar && now == false && before == true) {
        result.hangarNow = now;
      }
      _drawnHangar = recovery.refuses(_key, 'hangar')
          ? null
          : now ?? (result.hangar == true ? answer.hangar : _drawnHangar);
    }
    if (offersEvents) {
      bool asAnswered(EventSaveBasis? basis) =>
          result.events == true &&
          _choice(basis)?.effectiveTypes == answer.events.effectiveTypes;
      if (_basis() case final saved when asAnswered(saved)) {
        _drawnEvents = saved;
      }
      final now = await _activity();
      final read = now == null ? null : _basis();
      final before = result.events == true
          ? answer.events
          : _pressedEvents ?? _choice(_drawnEvents);
      if (result.eventsChanged ||
          answer.events.effectiveTypes != 0 &&
              now != answer.events &&
              (before == null
                  ? now != null && _unseen(now, answer.events, null)
                  : now != before)) {
        result.eventsNow = now;
      }
      if (read != null && (result.eventsNow != null || asAnswered(read))) {
        _drawnEvents = read;
      }
    }
  }

  JoinShown draw({required bool locked}) => shownFor(
    _privacy,
    target,
    locked: locked,
    hangar: _drawnHangar,
    events: _choice(_drawnEvents),
  );

  LocalPrivacyController get _privacy => recovery.privacy;
  late final _key = communityJoinMembership(target);
  static const _off = EventSharingChoice(
    enabled: false,
    selectedTypes: EventSharingChoice.allTypes,
  );

  Future<JoinResult?> press(JoinAnswer answer, JoinShown shown) =>
      recovery.confirming(_key, () async {
        final result = await _press(answer, shown);
        if (result?.saved == false && open()) {
          await _look(result!, answer, shown);
        }
        return result;
      });

  Future<JoinResult?> _press(JoinAnswer answer, JoinShown shown) async {
    final none = answer.sharesNothing && !shown.locked;
    final sharesHangar = offersHangar && answer.hangar;
    final sharesEvents = offersEvents && answer.events.effectiveTypes != 0;
    final sharesScope = !shown.locked && answer.fields != 0;
    final hangarOff = offersHangar ? !answer.hangar : none;
    final eventsOff = offersEvents ? !sharesEvents : none;
    final chosen = {
      for (final lane in const ['scope', 'hangar', 'events'])
        lane: recovery.chosen(_key, lane),
    };
    bool chosenSince(String lane) =>
        recovery.chosen(_key, lane) != chosen[lane] ||
        recovery.isChoosing(owner, _key, lane);
    // Whether this press still counts, asked until the moment it is sent.
    bool stands(String lane) =>
        open() &&
        recovery.isOwner(owner) &&
        recovery.hasMembership(target) &&
        !chosenSince(lane);
    final result = JoinResult();
    // Unavailable altogether, it matters only where he asked for it before.
    final waiting = recovery.pendingChoice(_key);
    final stopsHangar =
        hangarOff && (recovery.hasHangar || waiting?.hangar != null);
    final stopsEvents =
        eventsOff && (recovery.hasEvents || waiting?.events != null);
    // 1
    recovery.book.refuse(
      owner,
      _key,
      scope: !shown.locked && answer.fields == 0,
      hangar: stopsHangar,
      events: !stopsEvents
          ? null
          : offersEvents
          ? answer.events
          : _off,
    );
    // 2
    await recovery.idle(_key);
    final read = await _reread();
    if (!recovery.isOwner(owner)) return null;
    final member = read && await recovery.check(owner, target);
    if (!recovery.isOwner(owner)) return null;
    final events = sharesEvents ? await _activity() : null;
    final ships = sharesHangar ? await _ships() : null;
    _pressedHangar = ships;
    _pressedEvents = events;
    final drawn = _drawnEvents;
    // Not as it was drawn, or chosen here since he pressed.
    bool since(String lane) =>
        chosenSince(lane) ||
        (lane == 'hangar'
            ? ships == false && shown.hangar == true
            : events != answer.events &&
                      shown.events != null &&
                      events != shown.events ||
                  events != null && _unseen(events, answer.events, drawn));
    // 3
    final may = member && open();
    var opensHangar = may && ships != null && !since('hangar');
    var opensEvents = may && events != null && !since('events');
    final written =
        may &&
        !(sharesScope && chosenSince('scope')) &&
        recovery.book.intend(
          owner,
          target,
          fields: sharesScope ? answer.fields : null,
          hangar: opensHangar,
          events: opensEvents ? answer.events : null,
          basis: drawn,
        );
    opensHangar &= written;
    opensEvents &= written;
    if (sharesScope && !written) {
      result.scope = false;
      if (chosenSince('scope')) {
        result.fields = savedScope(_privacy, target)?.fields;
      }
    }
    for (final (lane, on) in [
      ('scope', written && sharesScope),
      ('hangar', opensHangar),
      ('events', opensEvents),
    ]) {
      if (on) recovery.dropRetry(_key, lane);
    }
    // 4
    if (stopsEvents) {
      result.events = await _switchOffEvents(
        offersEvents ? answer.events : _off,
        result,
      );
    }
    if (stopsHangar) {
      result.hangar = await _switchOffHangar(result);
    }
    // 5
    var shares = written;
    if (!shown.locked && answer.fields == 0) {
      final refused = await recovery.refuseScope(owner, target);
      result.scope = refused.off;
      shares = shares && refused.written == ScopeWrite.saved;
    } else if (shares && (sharesScope || sharesHangar || sharesEvents)) {
      final scope = await _shareScope(
        answer.fields,
        shown,
        () => stands('scope'),
      );
      shares = scope == ScopeWrite.saved;
      if (!shown.locked) result.scope = shares;
      if (!shares && (scope == ScopeWrite.changed || chosenSince('scope'))) {
        result.fields = savedScope(_privacy, target)?.fields;
      }
    }
    // 6
    if (sharesEvents) {
      var changed = since('events');
      result.events =
          opensEvents &&
          shares &&
          await recovery.saveEvents(
            owner,
            target,
            answer.events,
            stands: () => stands('events'),
            opens: (now) {
              if (!open()) return false;
              if (since('events') ||
                  now != events ||
                  _unseen(now, answer.events, drawn)) {
                changed = true;
              }
              return !changed;
            },
          );
      if (opensEvents && shares && !result.events!) {
        // Or saved elsewhere at the last moment.
        final now = await _activity();
        changed |=
            now != null &&
            (now != events && now != answer.events ||
                _unseen(now, answer.events, drawn));
      }
      result.eventsChanged = !result.events! && (changed || since('events'));
    }
    if (sharesHangar) {
      var changed = since('hangar');
      result.hangar =
          opensHangar &&
          shares &&
          await recovery.saveHangar(
            owner,
            target,
            true,
            opens: (now) {
              if (!open()) return false;
              if (since('hangar') || now != ships) changed = true;
              return !changed;
            },
          );
      result.hangarChanged = !result.hangar! && (changed || since('hangar'));
    }
    return recovery.isOwner(owner) ? result : null;
  }

  /// His settings and the organizations, not from before he pressed. Settings
  /// he has edited and not saved cannot be read again.
  Future<bool> _reread() async {
    for (var i = 0; i < 100; i++) {
      if (await _privacy.refresh(silently: true)) return true;
      // Busy with another read or save: that ends first.
      if (_privacy.dirty ||
          _privacy.needsReload ||
          _privacy.communityTargetsFailed ||
          !recovery.isOwner(owner)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool?> _ships() => sharesHangarWith(recovery.hangarSharing, target);
  Future<EventSharingChoice?> _activity() async {
    final events = recovery.eventController!;
    if (events.busy) await events.refresh();
    await events.refresh();
    return activityChoice(events, target);
  }

  Future<ScopeWrite> _shareScope(
    int fields,
    JoinShown shown,
    bool Function() stands,
  ) async {
    for (var again = false; ; again = true) {
      final written = await writeJoinedScope(
        _privacy,
        target,
        fields: fields,
        sharing: true,
        shown: shown,
        current: () =>
            stands() &&
            (shown.locked ||
                recovery.pendingChoice(_key)?.scopeFields == fields),
        persist: () {},
      );
      if (written == ScopeWrite.saved && !shown.locked) {
        recovery.settle(owner, target, 'scope');
      }
      // Saved elsewhere meanwhile: read that, then once more.
      if (written != ScopeWrite.failed ||
          again ||
          !_privacy.needsReload ||
          !await _reread()) {
        return written;
      }
    }
  }

  Future<bool> _switchOffEvents(
    EventSharingChoice off,
    JoinResult result,
  ) async {
    if (recovery.eventController == null) return false;
    if (await recovery.saveEvents(owner, target, off)) return true;
    if (recovery.pendingChoice(_key)?.events != null) return false;
    final now = await _activity();
    if (now?.effectiveTypes == 0) return true;
    result.eventsChanged = true;
    return false;
  }

  Future<bool> _switchOffHangar(JoinResult result) async {
    if (recovery.hangarSharing?.hangarSharingAvailable != true) return false;
    if (await recovery.saveHangar(owner, target, false)) return true;
    if (recovery.pendingChoice(_key)?.hangar != null) return false;
    final now = await _ships();
    if (now == false) return true;
    result.hangarChanged = true;
    return false;
  }
}

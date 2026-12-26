import 'dart:convert';

import 'community_join_offer.dart';
import 'community_sharing.dart';
import 'event_scope_editor.dart';

/// What is ticked when he confirms.
final class JoinAnswer {
  const JoinAnswer({
    required this.fields,
    required this.hangar,
    required this.events,
  });
  final int fields;
  final bool hangar;
  final EventSharingChoice events;
  bool get sharesNothing =>
      fields == 0 && !hangar && events.effectiveTypes == 0;
}

/// What the dialog was drawn from: his row, and whom it names. An answer to it
/// counts for exactly that.
final class JoinShown {
  JoinShown(
    this.row, {
    this.saved = true,
    this.locked = false,
    this.hangar,
    this.events,
  });
  final CommunitySharingScope row;

  /// It was his own, and not only what he would get.
  final bool saved;

  /// The four items are saved and only the rest is asked.
  final bool locked;

  /// Whether ships, and which activity, were shared then. Null when unknown.
  final bool? hangar;
  final EventSharingChoice? events;

  /// Where nobody could see him, his status is shared with all members, or only
  /// with administrators where he had singled people out.
  late final String? opensTo = locked || !nobodySees(row)
      ? null
      : row.visibilityGroupIds.isEmpty && (row.memberOverrides?.isEmpty ?? true)
      ? 'members'
      : 'administrators';

  /// He had limited who can see him in an earlier membership.
  bool get limited =>
      opensTo == null &&
      (!row.allMembersCanView || row.memberOverrides?.isNotEmpty == true);

  bool same(CommunitySharingScope now) => jsonEncode(now) == jsonEncode(row);

  /// His row after he ticked [fields]. Only sharing one of the four items
  /// changes who can see them.
  CommunitySharingScope answered(int fields) => locked
      ? row
      : fields == 0 || opensTo == null
      ? row.copyWith(fields: fields)
      : row.copyWith(
          fields: fields,
          allMembersCanView: opensTo == 'members',
          administratorsCanView: opensTo == 'administrators',
          retireGroups: true,
        );
}

/// What became of one press; null for what it was not about. Where he has
/// chosen elsewhere since, [fields], [hangarNow] and [eventsNow] tell what is
/// so, and the dialog shows that.
final class JoinResult {
  bool? scope, events, hangar;
  bool hangarChanged = false, eventsChanged = false;
  int? fields;
  bool? hangarNow;
  EventSharingChoice? eventsNow;
  bool get saved => scope != false && events != false && hangar != false;

  // What he ticks again is a new choice; the last result was not about it.
  void clearScope() => scope = fields = null;
  void clearHangar() => hangar = hangarNow = null;
  void clearEvents() => events = eventsNow = null;
}

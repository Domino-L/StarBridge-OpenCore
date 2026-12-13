import 'package:flutter/widgets.dart';

import 'organization_activity_copy.dart';
import 'organization_activity_directory.dart';

/// The rows that fill free shelf space after the real items (D52, D204).
///
/// [reading] is false when the page has no reader: either the Host does not
/// offer the activity methods ([notOffered], rows say "coming soon" and a tap
/// shows a short note) or the page is blocked, unavailable or signed out
/// (rows say "temporarily unavailable" and promise nothing). Fillers never
/// displace real items and never send anything.
List<ActivityShelf> activityFillerShelves(
  BuildContext context, {
  required int free,
  required bool reading,
  required bool notOffered,
  required bool scheduleRow,
  required bool showEvents,
  required bool pollRow,
  required VoidCallback? createPoll,
}) {
  if (free <= 0) return const [];
  String t(String key) => activityText(context, key);
  final blocked = !reading && !notOffered;
  final text = t(blocked ? 'unavailableShort' : 'soon');
  return <ActivityShelf>[
    // User D52: without the schedule capability the first free row still
    // reads "日程 · 即将开放".
    if (scheduleRow)
      (
        id: 'schedule',
        label: t('schedule'),
        content: ActivityShelfPlaceholder(
          'schedule',
          showEvents ? t('noSchedule') : text,
          comingSoon: !showEvents && !blocked,
        ),
        open: null,
      ),
    if (pollRow)
      (
        id: 'poll',
        label: t('poll'),
        content: reading
            ? ActivityShelfPlaceholder('poll', t('noPoll'), action: createPoll)
            : ActivityShelfPlaceholder('poll', text, comingSoon: !blocked),
        open: reading ? createPoll : null,
      ),
    activityTeamsShelf(context, note: !blocked),
  ].take(free).toList();
}

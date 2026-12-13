import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/date_field.dart';
import 'organization_activity_strings.dart';
import 'organization_announcement_management_session.dart';
import 'organization_announcement_related_days.dart';

/// The optional "关联日期" under a main fleet announcement's text (D520):
/// pick one day or a run of up to 31 days and add a short note; the activity
/// calendar then shows "公告 · 说明" on those days. An edit leaves the days as
/// they were unless the publisher sets new ones or clears them.
class AnnouncementRelatedDaysField extends StatefulWidget {
  const AnnouncementRelatedDaysField({
    required this.session,
    required this.editing,
    required this.enabled,
    super.key,
  });

  final OrganizationAnnouncementManagementSession session;

  /// Editing an existing announcement (it may already have days).
  final bool editing;
  final bool enabled;

  @override
  State<AnnouncementRelatedDaysField> createState() => _RelatedDaysFieldState();
}

class _RelatedDaysFieldState extends State<AnnouncementRelatedDaysField> {
  final _label = TextEditingController();
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _label.text = widget.session.relatedDays?.label ?? '';
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _apply(DateTime start, DateTime? end) {
    try {
      widget.session.setRelatedDays(
        AnnouncementRelatedDays(
          startsOn: start,
          endsOn: end,
          label: _label.text,
        ),
      );
      setState(() => _invalid = false);
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final current = widget.session.relatedDays;
    // D546: the client's own date picker, not the system calendar.
    final range = await showStarBridgeDateRangePicker(
      context,
      first: today.subtract(const Duration(days: 31)),
      last: today.add(const Duration(days: 365)),
      maxDays: 31,
      initial: current == null
          ? null
          : DateTimeRange(
              start: current.startsOn,
              end: current.endsOn ?? current.startsOn,
            ),
      titleBuilder: (context) =>
          activityStringOf(context, 'activity.announcement.dates'),
    );
    if (!mounted || range == null) return;
    _apply(range.start, range.end == range.start ? null : range.end);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final colors = context.tokens.colors;
      final session = widget.session;
      final days = session.relatedDays;
      final enabled = widget.enabled;
      final small = TextStyle(fontSize: 12, color: colors.textSecondary);
      final state = days != null
          ? days.localizedSummary(Localizations.maybeLocaleOf(context))
          : session.clearRelatedDays
          ? activityStringOf(context, 'activity.announcement.clearNote')
          : widget.editing
          ? activityStringOf(context, 'activity.announcement.keep')
          : activityStringOf(context, 'activity.announcement.none');
      return Column(
        key: const Key('announcement-related-days'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                activityStringOf(context, 'activity.announcement.dates'),
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                activityStringOf(context, 'activity.announcement.calendarNote'),
                style: small,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                state,
                key: const Key('announcement-related-days-state'),
                style: TextStyle(color: colors.textPrimary),
              ),
              OutlinedButton(
                key: const Key('announcement-related-days-pick'),
                onPressed: enabled ? () => unawaited(_pick()) : null,
                child: Text(
                  days == null
                      ? activityStringOf(
                          context,
                          'activity.announcement.choose',
                        )
                      : activityStringOf(
                          context,
                          'activity.announcement.change',
                        ),
                ),
              ),
              if (days != null)
                TextButton(
                  key: const Key('announcement-related-days-remove'),
                  onPressed: enabled
                      ? () => session.setRelatedDays(null)
                      : null,
                  child: Text(
                    activityStringOf(context, 'activity.announcement.unlink'),
                  ),
                ),
              if (widget.editing && days == null && !session.clearRelatedDays)
                TextButton(
                  key: const Key('announcement-related-days-clear'),
                  onPressed: enabled
                      ? () => session.setRelatedDays(null, clear: true)
                      : null,
                  child: Text(
                    activityStringOf(context, 'activity.announcement.remove'),
                  ),
                ),
              if (session.clearRelatedDays)
                TextButton(
                  onPressed: enabled
                      ? () => session.setRelatedDays(null)
                      : null,
                  child: Text(
                    activityStringOf(context, 'activity.announcement.undo'),
                  ),
                ),
            ],
          ),
          if (days != null) ...[
            const SizedBox(height: 6),
            TextField(
              key: const Key('announcement-related-days-label'),
              controller: _label,
              enabled: enabled,
              maxLength: AnnouncementRelatedDays.labelLimit,
              decoration: InputDecoration(
                labelText: activityStringOf(
                  context,
                  'activity.announcement.label',
                ),
              ),
              onChanged: (_) => _apply(days.startsOn, days.endsOn),
              contextMenuBuilder: starBridgeTextContextMenu,
            ),
          ],
          if (_invalid)
            Text(
              activityStringOf(context, 'activity.announcement.limit'),
              style: small.copyWith(color: colors.danger),
            ),
        ],
      );
    },
  );
}

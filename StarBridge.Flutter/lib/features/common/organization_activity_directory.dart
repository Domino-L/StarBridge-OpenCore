import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_metrics.dart';

typedef ActivityShelf = ({
  String id,
  String label,
  Widget content,
  VoidCallback? open,
});

/// A free row never stays empty beside the diagonal: random teams is the next
/// planned feature (D204, in place of today's sign).
ActivityShelf activityTeamsShelf(BuildContext context, {bool note = true}) => (
  id: 'teams',
  label: activityText(context, 'randomTeams'),
  content: ActivityShelfPlaceholder(
    'randomTeams',
    activityText(context, 'soon'),
    comingSoon: note,
  ),
  open: null,
);

class ActivityShelfPlaceholder extends StatefulWidget {
  const ActivityShelfPlaceholder(
    this.title,
    this.detail, {
    this.open,
    this.action,
    this.comingSoon = false,
    super.key,
  });
  final String title, detail;
  final VoidCallback? open, action;

  /// A feature not offered yet: tapping only shows a short note in place and
  /// never opens anything or sends a request (D204).
  final bool comingSoon;

  @override
  State<ActivityShelfPlaceholder> createState() => _ShelfPlaceholderState();
}

class _ShelfPlaceholderState extends State<ActivityShelfPlaceholder> {
  static const _noteTime = Duration(seconds: 3);
  Timer? _note;

  @override
  void didUpdateWidget(ActivityShelfPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A row that stops being "coming soon" or turns into another row drops
    // any note still showing.
    if (!widget.comingSoon || widget.title != oldWidget.title) {
      _note?.cancel();
      _note = null;
    }
  }

  @override
  void dispose() {
    _note?.cancel();
    super.dispose();
  }

  void _showNote() => setState(() {
    _note?.cancel();
    _note = Timer(_noteTime, () {
      if (mounted) setState(() => _note = null);
    });
  });

  @override
  Widget build(BuildContext context) {
    final title = widget.title, detail = widget.detail;
    final action = widget.action;
    final open = widget.open ?? (widget.comingSoon ? _showNote : null);
    final colors = context.tokens.colors;
    final s = ActivityMetrics.of(context);
    final content = Column(
      key: ValueKey('activity-shelf-$title'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          activityText(context, title),
          style: TextStyle(
            fontSize: s(ActivityPx.shelfLabel),
            letterSpacing: s(ActivityPx.shelfTracking),
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: s(ActivityPx.small),
                  color: colors.textSecondary,
                ),
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: 12),
              TextButton(
                key: const Key('activity-shelf-create-poll'),
                onPressed: action,
                style: TextButton.styleFrom(
                  foregroundColor: colors.accent,
                  textStyle: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(fontSize: s(ActivityPx.small)),
                  minimumSize: const Size(0, 24),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text("${activityText(context, 'createPoll')} ›"),
              ),
            ],
          ],
        ),
        if (_note?.isActive ?? false) ...[
          const SizedBox(height: 5),
          Text(
            activityText(context, 'soonNote'),
            key: ValueKey('activity-shelf-note-$title'),
            style: TextStyle(
              fontSize: s(ActivityPx.small),
              color: colors.textSecondary,
            ),
          ),
        ],
      ],
    );
    if (open == null) return content;
    return InkWell(onTap: open, child: content);
  }
}

class ActivityDirectory extends StatelessWidget {
  const ActivityDirectory({
    required this.history,
    required this.ready,
    required this.createPoll,
    required this.pollHistory,
    this.allEvents,
    this.createEvent,
    this.preview = false,
    this.notOffered = false,
    required this.overflow,
    super.key,
  });
  final bool ready;

  /// The activity methods are not offered yet (D151): list the poll and
  /// schedule entries greyed out, marked "coming soon" (D204).
  final bool preview;

  /// The Host simply does not offer the activity methods yet (D151), as
  /// opposed to a blocked, unavailable or signed-out page.
  final bool notOffered;
  final VoidCallback? history, createPoll, pollHistory, allEvents, createEvent;
  final Iterable<ActivityShelf> overflow;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    String t(String key) => activityText(context, key);
    if (!ready && !preview && history == null && overflow.isEmpty) {
      return const SizedBox.shrink();
    }
    final s = ActivityMetrics.of(context);
    final style = TextButton.styleFrom(
      foregroundColor: colors.textPrimary,
      disabledForegroundColor: colors.textDisabled,
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: s(ActivityPx.shelfLabel),
        fontWeight: FontWeight.w600,
      ),
      padding: EdgeInsets.symmetric(horizontal: s(ActivityPx.footerItemInset)),
      // Preview: plain words, no frame, also when disabled.
      side: BorderSide.none,
      backgroundColor: Colors.transparent,
      disabledBackgroundColor: Colors.transparent,
      minimumSize: const Size(0, 36),
    );
    final divider = VerticalDivider(
      width: s(ActivityPx.rule),
      thickness: s(ActivityPx.rule),
      indent: s(ActivityPx.footerDividerInset),
      endIndent: s(ActivityPx.footerDividerInset),
      color: Colors.white38,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: s(ActivityPx.footerItemInset),
            ),
            child: Text(
              t('all'),
              style: TextStyle(
                fontSize: s(ActivityPx.footerLabel),
                letterSpacing: s(ActivityPx.footerTracking),
                color: colors.textSecondary,
              ),
            ),
          ),
          for (final (label, callback, key, tooltip, tag) in [
            for (final shelf in overflow)
              (
                shelf.label,
                shelf.open,
                'activity-directory-${shelf.id}',
                shelf.id == 'teams' || shelf.id == 'schedule' ? t('soon') : '',
                null,
              ),
            if (ready)
              (
                t('createPoll'),
                createPoll,
                'activity-create-poll',
                activityStringOf(context, 'activity.directory.voteOnly'),
                null,
              ),
            if (pollHistory != null)
              (
                '${t('allPolls')} ›',
                pollHistory,
                'activity-all-polls',
                '',
                null,
              ),
            if (allEvents != null) ...[
              (
                t('createEvent'),
                createEvent,
                'activity-create-event',
                activityStringOf(context, 'activity.directory.signupOnly'),
                null,
              ),
              (
                '${t('allSchedules')} ›',
                allEvents,
                'activity-all-events',
                '',
                null,
              ),
            ],
            // D204: "coming soon" only while the Host does not offer the
            // feature; blocked or signed-out pages say "unavailable".
            if (preview)
              for (final entry in [
                t('createPoll'),
                t('allPolls'),
                t('createEvent'),
                t('allSchedules'),
              ])
                (
                  entry,
                  null,
                  null,
                  notOffered ? t('soonNote') : '',
                  t(notOffered ? 'soon' : 'unavailableShort'),
                ),
            if (ready || history != null)
              (
                t('allAnnouncements'),
                history,
                'community-announcement-history-entry',
                t('soon'),
                null,
              ),
          ]) ...[
            divider,
            Tooltip(
              message: callback == null ? tooltip : '',
              child: TextButton(
                key: key == null ? null : Key(key),
                style: style,
                onPressed: callback,
                child: tag != null
                    ? Text.rich(
                        TextSpan(
                          text: label,
                          children: [
                            TextSpan(
                              text: ' $tag',
                              style: TextStyle(
                                fontSize: s(ActivityPx.small),
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w400),
                      )
                    : Text(
                        label,
                        style: callback == null
                            ? const TextStyle(fontWeight: FontWeight.w400)
                            : null,
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

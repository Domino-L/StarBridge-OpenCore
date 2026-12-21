import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_strings.dart';
import 'organization_event.dart';
import 'organization_event_reminder.dart' show eventErrorText;

class EventRoster extends StatelessWidget {
  const EventRoster({
    required this.event,
    required this.reader,
    this.compact = false,
    this.showAll = false,
    super.key,
  });
  final OrganizationEvent event;
  final OrganizationActivityReader reader;
  final bool compact, showAll;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final names = event.localizedRoster(locale).take(3).toList();
    final colors = context.tokens.colors;
    final more = StarBridgeActionButton(
      controlKey: const Key('activity-event-roster'),
      kind: StarBridgeActionKind.quiet,
      onActivate: (source) => unawaited(
        showStarBridgeDialog<void>(
          context,
          source: source,
          useRootNavigator: false,
          builder: (_) => EventRosterDialog(event: event, reader: reader),
        ),
      ),
      child: Text(
        event.going > names.length
            ? activityStringOf(context, 'activity.roster.seeCount', {
                'count': event.going,
              })
            : activityStringOf(context, 'activity.roster.all'),
      ),
    );
    if (compact && !showAll) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            activityStringOf(context, 'activity.roster.summary', {
              'going': event.going,
              'declined': event.declined,
            }),
          ),
          more,
        ],
      );
    }
    // Both columns share one shape: a small label over the same large count;
    // the going column then lists names and the full roster.
    final label = TextStyle(color: colors.textSecondary);
    final count = TextStyle(
      fontFamily: 'Rajdhani',
      fontSize: s(ActivityPx.eventPreviewClock),
      fontWeight: FontWeight.w700,
      height: 1.1,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: s(ActivityPx.eventRosterGap),
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                activityStringOf(context, 'activity.roster.going'),
                style: label,
              ),
              Text(
                activityStringOf(context, 'activity.event.people', {
                  'count': event.going,
                }),
                key: const Key('activity-event-going-count'),
                style: count,
              ),
              if (names.isNotEmpty)
                Text(
                  names.join(activityNameSeparator(locale)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (!event.namesComplete)
                Text(
                  activityStringOf(context, 'activity.common.loading'),
                  style: TextStyle(color: colors.textSecondary),
                ),
              if (event.going > 0) more,
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                activityStringOf(context, 'activity.event.decline'),
                style: label,
              ),
              Text(
                activityStringOf(context, 'activity.event.people', {
                  'count': event.declined,
                }),
                key: const Key('activity-event-declined-count'),
                style: count,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class EventRosterDialog extends StatefulWidget {
  const EventRosterDialog({
    required this.event,
    required this.reader,
    super.key,
  });
  final OrganizationEvent event;
  final OrganizationActivityReader reader;
  @override
  State<EventRosterDialog> createState() => _EventRosterDialogState();
}

class _EventRosterDialogState extends State<EventRosterDialog> {
  late final _stamp = widget.reader.stamp;
  final _pages = <OrganizationEvent>[];
  late String? _after = widget.event.nextGoingAfter;
  bool _busy = false;
  String? _error;

  Future<void> _next() async {
    final cursor = _after;
    if (_busy || cursor == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await widget.reader.eventGoingPage(widget.event.id, cursor);
      if (!mounted) return;
      setState(() {
        if (page == null) {
          _error = 'ACTIVITY_EVENT_NOT_FOUND';
        } else {
          _pages.add(page);
          _after = page.nextGoingAfter == cursor ? null : page.nextGoingAfter;
        }
      });
    } on Object catch (error) {
      if (activityError(error) == 'activities.readBudgetExceeded' && mounted) {
        widget.reader.retryPageAfterBudget(_stamp, () {
          if (mounted &&
              _stamp == widget.reader.stamp &&
              ModalRoute.of(context)?.isActive != false &&
              _after == cursor) {
            unawaited(_next());
          }
        });
      }
      if (mounted) setState(() => _error = activityError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.reader,
    builder: (context, _) {
      final locale = Localizations.maybeLocaleOf(context);
      final dismiss = StarBridgeDialogAction.close(
        label: activityStringOf(context, 'activity.common.dismiss'),
      );
      return !widget.reader.scheduleDialogAvailable(_stamp) ||
              _stamp != widget.reader.stamp
          ? StarBridgeAlertDialog(
              maxWidth: null,
              content: Text(
                activityStringOf(context, 'activity.common.unavailable'),
              ),
              actions: [dismiss],
            )
          : StarBridgeAlertDialog(
              maxWidth: null,
              title: activityStringOf(context, 'activity.roster.dialogTitle', {
                'count': widget.event.going,
              }),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        ...widget.event.localizedRoster(locale),
                        for (final page in _pages)
                          ...page.localizedGoingNames(locale),
                      ].join(activityNameSeparator(locale)),
                    ),
                    if (_error case final error?)
                      Text(eventErrorText(context, error)),
                    if (_after != null)
                      StarBridgeActionButton(
                        controlKey: const Key('activity-event-roster-next'),
                        kind: StarBridgeActionKind.secondary,
                        onActivate: _busy ? null : (_) => _next(),
                        child: Text(
                          _busy
                              ? activityStringOf(
                                  context,
                                  'activity.common.loading',
                                )
                              : activityStringOf(
                                  context,
                                  'activity.common.more',
                                ),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [dismiss],
            );
    },
  );
}

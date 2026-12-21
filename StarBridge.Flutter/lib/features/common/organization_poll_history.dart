import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_read_notice.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_poll.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_band_layout.dart' show pollMonthDay;
import 'organization_poll_view.dart';

class OrganizationPollHistory extends StatefulWidget {
  const OrganizationPollHistory({
    required this.reader,
    this.actions,
    this.scheduleConversion,
    super.key,
  });
  final OrganizationActivityReader reader;
  final PollActions? actions;
  final Widget? Function(BuildContext, OrganizationPoll, DateTime)?
  scheduleConversion;

  @override
  State<OrganizationPollHistory> createState() => _HistoryState();
}

class _HistoryState extends State<OrganizationPollHistory> {
  late final _epoch = widget.reader.epoch;
  final _other = <String, OrganizationPoll>{};
  Map<String, Object?>? _cursor;
  String? _selected, _error;
  bool _paged = false, _busy = false;

  Future<void> _more(Map<String, Object?> cursor) async {
    final opened = widget.reader.stamp;
    if (_busy || !mounted || _epoch != widget.reader.epoch) return;
    cursor = Map<String, Object?>.of(cursor);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final page = await widget.reader.history(cursor);
      if (!mounted || _epoch != widget.reader.epoch) return;
      setState(() {
        _paged = true;
        _cursor = page.cursor;
        for (final poll in page.polls) {
          _other[poll.id] = poll;
        }
      });
    } on Object catch (error) {
      if (activityError(error) == 'activities.readBudgetExceeded' && mounted) {
        widget.reader.retryPageAfterBudget(opened, () {
          if (mounted &&
              opened == widget.reader.stamp &&
              ModalRoute.of(context)?.isActive != false &&
              _epoch == widget.reader.epoch) {
            unawaited(_more(cursor));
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
      final reader = widget.reader;
      final page = reader.polls;
      final locale = Localizations.maybeLocaleOf(context);
      final wall = OrganizationActivityTime.of(context);
      final same =
          _epoch == reader.epoch &&
          reader.status == OrganizationActivityStatus.ready;
      final rows = {..._other, for (final poll in page.polls) poll.id: poll};
      final selected = rows[_selected];
      final cursor = _paged ? _cursor : page.cursor;
      return AlertDialog(
        title: Text(
          same
              ? selected?.title ??
                    activityStringOf(context, 'activity.poll.history')
              : activityStringOf(context, 'activity.common.unavailable'),
        ),
        scrollable: true,
        content: SizedBox(
          width: 620,
          child: !same
              ? null
              : selected != null
              ? SizedBox(
                  height: 460,
                  child: SingleChildScrollView(
                    child: OrganizationPollView(
                      key: ValueKey(selected.id),
                      inDialog: true,
                      poll: selected,
                      now: page.now,
                      actions: widget.actions,
                      scheduleConversion: widget.scheduleConversion?.call(
                        context,
                        selected,
                        page.now,
                      ),
                      onDeleted: () => setState(() {
                        _other.remove(selected.id);
                        _selected = null;
                      }),
                      readOnly: selected.closed(page.now),
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (rows.isEmpty)
                      ListTile(
                        title: Text(
                          activityStringOf(
                            context,
                            'activity.poll.emptyHistory',
                          ),
                        ),
                      ),
                    for (final poll in rows.values)
                      ListTile(
                        title: Text(poll.title),
                        subtitle: Text(
                          [
                            pollMonthDay(
                              wall(poll.endedAt ?? poll.closesAt),
                              locale,
                            ),
                            poll.closed(page.now)
                                ? pollResult(poll, locale)
                                : activityStringOf(
                                    context,
                                    'activity.poll.open',
                                  ),
                            activityString(locale, 'activity.poll.voters', {
                              'count': poll.voterCount,
                            }),
                          ].join(' · '),
                        ),
                        onTap: () => setState(() => _selected = poll.id),
                      ),
                    if (reader.retryAfterSeconds != null)
                      Text(activityReadWaitLabel(context, reader)!)
                    else if (_error != null &&
                        _error != 'activities.readBudgetExceeded')
                      ListTile(title: Text(pollErrorText(_error!, locale))),
                    if (cursor != null && reader.retryAfterSeconds != null)
                      const ActivityDisabledRetry(
                        Key('activity-poll-history-retry'),
                      )
                    else if (cursor != null)
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.secondary,
                        onActivate: _busy ? null : (_) => _more(cursor),
                        child: Text(
                          _busy
                              ? activityStringOf(
                                  context,
                                  'activity.poll.loadingHistory',
                                )
                              : activityStringOf(
                                  context,
                                  'activity.poll.loadMore',
                                ),
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          if (same && selected != null)
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => setState(() => _selected = null),
              child: Text(
                activityStringOf(context, 'activity.poll.backToList'),
              ),
            ),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: (_) => Navigator.pop(context),
            child: Text(activityStringOf(context, 'activity.common.dismiss')),
          ),
        ],
      );
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_poll_actions.dart';

class PollWriteNotice extends StatelessWidget {
  const PollWriteNotice({required this.actions, super.key});
  final PollActions actions;

  @override
  Widget build(BuildContext context) {
    final code = actions.error;
    if (code == null) return const SizedBox.shrink();
    final colors = context.tokens.colors;
    return Container(
      key: const Key('poll-write-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.warningSoft,
        border: Border.all(color: colors.warning.withValues(alpha: .45)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            code == 'conflict'
                ? activityStringOf(context, 'activity.poll.conflict')
                : pollErrorText(code, Localizations.maybeLocaleOf(context)),
            style: TextStyle(color: colors.warning, fontSize: 12),
          ),
          if (actions.uncertain)
            OutlinedButton(
              onPressed: actions.busy ? null : actions.refresh,
              child: Text(activityStringOf(context, 'activity.common.refresh')),
            ),
          if (actions.canRetry)
            OutlinedButton(
              onPressed: actions.retry,
              child: Text(activityStringOf(context, 'activity.poll.retryLast')),
            ),
        ],
      ),
    );
  }
}

class PollReminderSwitch extends StatefulWidget {
  const PollReminderSwitch({required this.reminder, super.key});
  final PollReminder Function() reminder;

  @override
  State<PollReminderSwitch> createState() => _PollReminderSwitchState();
}

class _PollReminderSwitchState extends State<PollReminderSwitch> {
  late final PollReminder _reminder = widget.reminder();

  @override
  void initState() {
    super.initState();
    unawaited(_reminder.read());
  }

  @override
  void dispose() {
    _reminder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _reminder,
    builder: (context, _) => !_reminder.available
        ? const SizedBox.shrink()
        : Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Switch(
                key: const Key('poll-reminder'),
                value: _reminder.enabled,
                onChanged: _reminder.busy ? null : _reminder.setEnabled,
              ),
              Text(activityStringOf(context, 'activity.poll.reminder')),
              Text(
                _reminder.errorText(Localizations.maybeLocaleOf(context)) ??
                    activityStringOf(context, 'activity.poll.reminderOffline'),
                style: TextStyle(
                  color: context.tokens.colors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
  );
}

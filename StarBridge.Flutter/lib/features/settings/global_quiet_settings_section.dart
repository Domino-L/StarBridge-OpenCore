import 'package:flutter/material.dart';

import '../../app/localization/global_quiet_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../app/global_quiet/global_quiet_custom_dialog.dart';
import '../../app/global_quiet/global_quiet_source.dart';
import '../../app/global_quiet/global_quiet_ui.dart';
import 'notification_settings_common.dart';
import '../../shared/time_picker_dialog.dart';

typedef _ScheduleTimeDraft = ({
  GlobalQuietSource owner,
  String id,
  bool start,
  String time,
});

class GlobalQuietSettingsSection extends StatefulWidget {
  const GlobalQuietSettingsSection({required this.source, super.key});

  final GlobalQuietSource source;

  @override
  State<GlobalQuietSettingsSection> createState() =>
      _GlobalQuietSettingsState();
}

class _GlobalQuietSettingsState extends State<GlobalQuietSettingsSection> {
  GlobalQuietSource get source => widget.source;
  bool _busy = false;
  bool _failed = false;
  _ScheduleTimeDraft? _timeDraft;
  String? _timeError;

  @override
  void didUpdateWidget(covariant GlobalQuietSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, source)) {
      _timeDraft = null;
      _timeError = null;
    }
  }

  Future<void> _run(Future<void> Function() command) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await command();
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _add() {
    final schedules = source.value.schedules;
    final used = schedules.map((item) => item.id).toSet();
    var serial = DateTime.now().microsecondsSinceEpoch;
    while (used.contains('schedule-$serial')) {
      serial++;
    }
    _run(
      () => saveGlobalQuiet(
        source,
        schedules: [
          ...schedules,
          GlobalQuietSchedule(
            id: 'schedule-$serial',
            start: '23:00',
            end: '08:00',
            days: const [1, 2, 3, 4, 5, 6, 7],
          ),
        ],
      ),
    );
  }

  void _edit(GlobalQuietSchedule schedule, {required Iterable<int> days}) {
    final schedules = source.value.schedules;
    if (!schedules.contains(schedule)) return;
    _run(
      () => saveGlobalQuiet(
        source,
        schedules: [
          for (final item in schedules)
            if (item != schedule)
              item
            else
              GlobalQuietSchedule(
                id: item.id,
                start: item.start,
                end: item.end,
                days: days,
              ),
        ],
      ),
    );
  }

  Future<void> _custom(GlobalQuietDuration? initial) async {
    final owner = source;
    await showGlobalQuietCustomDialog(
      context,
      initial: initial,
      defaultOnly: true,
      onSave: (selection) => _saveDraft(owner, duration: selection.duration),
    );
  }

  Future<void> _saveDraft(
    GlobalQuietSource owner, {
    GlobalQuietDuration? duration,
    Iterable<GlobalQuietSchedule>? schedules,
  }) async {
    if (!mounted || !identical(owner, source) || !owner.available) {
      throw StateError('Do not disturb settings are unavailable');
    }
    try {
      await saveGlobalQuiet(owner, duration: duration, schedules: schedules);
    } on Object catch (error) {
      if (globalQuietSaveErrorKey(error) == 'writeConflict') {
        await owner.refresh();
      }
      rethrow;
    }
  }

  Future<void> _pickTime(GlobalQuietSchedule schedule, bool start) async {
    final owner = source;
    final time = await showStarBridgeTimePicker(
      context,
      initial: quietTime(start ? schedule.start : schedule.end),
      // Quiet hours may start or end on any minute.
      minuteSteps: List.generate(60, (minute) => minute),
      titleBuilder: (context) =>
          GlobalQuietCopy.of(context)
              .text(start ? 'startTimeTitle' : 'endTimeTitle'),
    );
    if (!mounted || !identical(owner, source) || time == null) return;
    final draft = (
      owner: owner,
      id: schedule.id,
      start: start,
      time: quietClock(time.hour, time.minute),
    );
    setState(() => _timeDraft = draft);
    await _saveTime(draft);
  }

  Future<void> _saveTime(_ScheduleTimeDraft draft) => _run(() async {
    final schedules = source.value.schedules;
    if (!identical(source, draft.owner) ||
        !schedules.any((item) => item.id == draft.id)) {
      setState(() => _timeError = 'writeConflict');
      return;
    }
    try {
      await _saveDraft(
        draft.owner,
        schedules: [
          for (final item in schedules)
            if (item.id != draft.id)
              item
            else
              GlobalQuietSchedule(
                id: item.id,
                start: draft.start ? draft.time : item.start,
                end: draft.start ? item.end : draft.time,
                days: item.days,
              ),
        ],
      );
      if (mounted) {
        setState(() {
          _timeDraft = null;
          _timeError = null;
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _timeError = globalQuietSaveErrorKey(error));
    }
  });

  void _discardTimeDraft() {
    setState(() {
      _timeDraft = null;
      _timeError = null;
    });
  }

  String _customLabel(GlobalQuietCopy copy, GlobalQuietDuration duration) {
    if (duration.minutes case final minutes?) return copy.duration(minutes);
    return '${copy.text(duration.day!)} ${duration.time}';
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<GlobalQuietState>(
    valueListenable: source,
    builder: (context, state, _) {
      if (!source.available) return const SizedBox.shrink();
      final copy = GlobalQuietCopy.of(context);
      final enabled = !_busy && !state.awaitingInitialEvaluation;
      final custom = !globalQuietPresets.contains(state.defaultDuration.kind);
      final theme = Theme.of(context);
      final tokens = context.tokens;
      Widget heading(String title, [String? intro]) => Padding(
        padding: EdgeInsets.only(top: tokens.space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.labelLarge),
            if (intro != null) ...[
              SizedBox(height: tokens.space.xxs),
              Text(
                intro,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
            ],
            SizedBox(height: tokens.space.sm),
          ],
        ),
      );
      // Same anatomy as the other cards on this page (user 11-26).
      return Padding(
        padding: EdgeInsets.only(bottom: tokens.space.md),
        child: NotificationSettingsPanel(
          key: const Key('global-quiet-settings'),
          icon: StarBridgeIconSemantic.quiet,
          title: copy.text('title'),
          description: copy.text('intro'),
          accentColor: tokens.colors.info,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NotificationToggleRow(
                settingKey: const Key('quiet-toggle'),
                title: copy.text('now'),
                description: copy.text('nowIntro'),
                value: state.active,
                enabled: enabled,
                onChanged: (active) async {
                  _run(active ? () => source.turnOn() : source.turnOff);
                  return true;
                },
              ),
              heading(copy.text('default')),
              LayoutBuilder(
                builder: (context, constraints) {
                  const minimum = 520.0;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: constraints.maxWidth > minimum
                          ? constraints.maxWidth
                          : minimum,
                      child: StarBridgeSegmentedControl<String>(
                        controlKey: const Key('quiet-default'),
                        segments: [
                          for (final preset in globalQuietPresets)
                            StarBridgeSegment(
                              value: preset,
                              label: copy.text(preset),
                            ),
                          StarBridgeSegment(
                            value: 'custom',
                            label: copy.text('custom'),
                          ),
                        ],
                        value: custom ? 'custom' : state.defaultDuration.kind,
                        onChanged: enabled
                            ? (value) => _run(
                                () => value == 'custom'
                                    ? _custom(null)
                                    : saveGlobalQuiet(
                                        source,
                                        duration: GlobalQuietDuration.preset(
                                          value,
                                        ),
                                      ),
                              )
                            : null,
                      ),
                    ),
                  );
                },
              ),
              if (custom)
                Padding(
                  padding: EdgeInsets.only(top: tokens.space.xs),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _customLabel(copy, state.defaultDuration),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.colors.textSecondary,
                          ),
                        ),
                      ),
                      SizedBox(width: tokens.space.xs),
                      StarBridgeActionButton(
                        controlKey: const Key('quiet-custom-edit'),
                        kind: StarBridgeActionKind.quiet,
                        onActivate: enabled
                            ? (_) => _run(() => _custom(state.defaultDuration))
                            : null,
                        child: Text(copy.text('customEdit')),
                      ),
                    ],
                  ),
                ),
              heading(copy.text('schedules'), copy.text('scheduleIntro')),
              for (final schedule in state.schedules)
                _ScheduleRow(
                  key: ValueKey(schedule.id),
                  schedule: schedule,
                  enabled: enabled,
                  onTime: _timeDraft == null
                      ? (start) => _pickTime(schedule, start)
                      : null,
                  onDays: (days) => _edit(schedule, days: days),
                  onRemove: () => _run(
                    () => saveGlobalQuiet(
                      source,
                      schedules: source.value.schedules.where(
                        (item) => item.id != schedule.id,
                      ),
                    ),
                  ),
                ),
              if ((_timeDraft, _timeError) case (
                final draft?,
                final error?,
              )) ...[
                Text(
                  copy.text('unsavedTime', draft.time),
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  copy.text(error),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                Wrap(
                  spacing: tokens.space.xs,
                  children: [
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.quiet,
                      onActivate: enabled ? (_) => _saveTime(draft) : null,
                      child: Text(copy.text('retry')),
                    ),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.quiet,
                      onActivate: enabled ? (_) => _discardTimeDraft() : null,
                      child: Text(copy.text('cancel')),
                    ),
                  ],
                ),
              ],
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StarBridgeActionButton(
                  controlKey: const Key('quiet-add'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: enabled && state.schedules.length < 8
                      ? (_) => _add()
                      : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const StarBridgeIcon(
                        StarBridgeIconSemantic.add,
                        size: 16,
                      ),
                      SizedBox(width: tokens.space.xs),
                      Text(copy.text('add')),
                    ],
                  ),
                ),
              ),
              SizedBox(height: tokens.space.xs),
              NotificationToggleRow(
                settingKey: const Key('quiet-rally'),
                title: copy.text('rally'),
                description: copy.text('rallyIntro'),
                value: state.rallyException,
                enabled: enabled,
                showDivider: false,
                onChanged: (value) async {
                  _run(() => saveGlobalQuiet(source, rallyException: value));
                  return true;
                },
              ),
              if (_failed)
                Text(
                  copy.text('failed'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.schedule,
    required this.enabled,
    required this.onTime,
    required this.onDays,
    required this.onRemove,
    super.key,
  });

  final GlobalQuietSchedule schedule;
  final bool enabled;
  final ValueChanged<bool>? onTime;
  final ValueChanged<List<int>> onDays;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final copy = GlobalQuietCopy.of(context);
    final tokens = context.tokens;
    final weekdays = copy.text('weekdays').split(' ');
    return Container(
      padding: EdgeInsets.symmetric(vertical: tokens.space.sm),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: tokens.surfaces.panel.border,
            width: tokens.stroke.hairline,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: tokens.space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(copy.text('from')),
              StarBridgeActionButton(
                onActivate: enabled && onTime != null
                    ? (_) => onTime!(true)
                    : null,
                child: Text(schedule.start),
              ),
              Text(copy.text('to')),
              StarBridgeActionButton(
                onActivate: enabled && onTime != null
                    ? (_) => onTime!(false)
                    : null,
                child: Text(schedule.end),
              ),
              if (schedule.end.compareTo(schedule.start) <= 0)
                Text(
                  copy.text('overnight'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.colors.textSecondary),
                ),
              StarBridgeIconAction(
                controlKey: ValueKey('quiet-remove-${schedule.id}'),
                label: copy.text('remove'),
                onActivate: enabled ? (_) => onRemove() : null,
                icon: const StarBridgeIcon(
                  StarBridgeIconSemantic.remove,
                  size: 18,
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.space.xs),
          Wrap(
            spacing: tokens.space.xs,
            runSpacing: tokens.space.xs,
            children: [
              for (var day = 1; day <= 7; day++)
                StarBridgeChoiceChip.filter(
                  controlKey: ValueKey('quiet-${schedule.id}-day-$day'),
                  label: weekdays[day - 1],
                  selected: schedule.days.contains(day),
                  showCheckmark: false,
                  onSelected:
                      enabled &&
                          !(schedule.days.length == 1 &&
                              schedule.days.contains(day))
                      ? (selected) {
                          final days = schedule.days.toSet();
                          if (selected) {
                            days.add(day);
                          } else {
                            days.remove(day);
                          }
                          onDays(days.toList()..sort());
                        }
                      : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

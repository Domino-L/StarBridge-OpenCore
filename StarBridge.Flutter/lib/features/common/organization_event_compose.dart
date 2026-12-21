import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../shared/clock_field.dart';
import '../../shared/time_zone_label.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_compose_fields.dart';
import 'organization_event_compose_sections.dart';
import 'organization_event_form_fields.dart';
import 'organization_event_preview.dart';
import 'organization_event_view.dart' show EventWriteFeedback;
import 'organization_poll.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_compose_track.dart';

class OrganizationEventCompose extends StatefulWidget {
  const OrganizationEventCompose({
    required this.reader,
    required this.organizationName,
    required this.actions,
    this.original,
    this.poll,
    super.key,
  });

  final OrganizationActivityReader reader;
  final String organizationName;
  final PollActions actions;
  final OrganizationEvent? original;
  final OrganizationPoll? poll;

  @override
  State<OrganizationEventCompose> createState() => _EventComposeState();
}

class _EventComposeState extends State<OrganizationEventCompose> {
  void _updateFields([VoidCallback? change]) => setState(change ?? () {});

  OrganizationEvent? get _original => widget.original;
  PollActions get _actions => widget.actions;
  OrganizationActivityReader get _reader => widget.reader;
  DateTime get _now => _reader.polls.now.toUtc();
  late final _stamp = _reader.stamp;
  late final _title = TextEditingController(
    text: _original?.title ?? widget.poll?.title,
  );
  late final _place = TextEditingController(text: _original?.location);
  late final _notes = TextEditingController(text: _original?.notes);
  late final _capacity = TextEditingController(
    text: _original?.capacity?.toString(),
  );
  late final _length = TextEditingController(
    text: _original?.durationMinutes?.toString(),
  );
  late final _slots = widget.poll == null
      ? <PollOption>[]
      : convertibleEventSlots(widget.poll!, _now).toList();
  late final _organizationZone = _reader.organizationTimeZone;
  late final _fixedMinutes =
      _original?.zoneOffsetMinutes ?? _reader.organizationTimeZoneOffsetMinutes;
  late final _fixed = switch (_fixedMinutes) {
    final int minutes => Duration(minutes: minutes),
    _ => activityZoneOffset(_original?.timeZone ?? _organizationZone),
  };
  late DateTime _start =
      _original?.started ?? _slots.firstOrNull?.startsAt ?? _nextQuarter();
  late DateTime _custom = _original?.closes ?? _start;
  late int _duration = _durationPreset(
    _original?.durationMinutes ??
        (_slots.isEmpty ? null : _slotLength(_slots.first)),
  );
  late bool _limited = _original?.capacity != null;
  late EventComposeDeadline _deadline = _deadlinePreset();
  int _choice = 0;
  Map<String, Object?>? _submitted;
  bool _cancelling = false, _touched = false;
  bool get _started => _original != null && !_now.isBefore(_original!.started);
  int? get _minutes => _duration < 0
      ? int.tryParse(_length.text)
      : _duration == 0
      ? null
      : _duration;
  static const _titleMax = 200;
  static const _placeMax = 200;
  static const _notesMax = 1000;

  EventComposeDeadline _deadlinePreset() {
    final lead = _start.difference(_custom);
    if (lead == Duration.zero) return EventComposeDeadline.start;
    if (lead == const Duration(minutes: 30)) {
      return EventComposeDeadline.halfHour;
    }
    if (lead == const Duration(hours: 1)) return EventComposeDeadline.hour;
    return EventComposeDeadline.custom;
  }

  DateTime get _closes => switch (_deadline) {
    EventComposeDeadline.start => _start,
    EventComposeDeadline.halfHour => _start.subtract(
      const Duration(minutes: 30),
    ),
    EventComposeDeadline.hour => _start.subtract(const Duration(hours: 1)),
    EventComposeDeadline.custom => _custom,
  };

  int _durationPreset(int? value) => value == null
      ? (_slots.isEmpty ? 0 : -1)
      : const {60, 120, 180}.contains(value)
      ? value
      : -1;

  int? _slotLength(PollOption option) {
    final duration = option.endsAt!.difference(option.startsAt!);
    final minutes = duration.inMinutes;
    return minutes >= 1 &&
            minutes <= 4320 &&
            duration == Duration(minutes: minutes)
        ? minutes
        : null;
  }

  DateTime _wall(DateTime time) => activityFormWall(time, _fixed);

  DateTime _instant(DateTime day, int minutes) =>
      activityFormInstant(day, minutes, _fixed);

  DateTime _nextQuarter() {
    final wall = _wall(_now);
    final minutes = wall.hour * 60 + wall.minute;
    return _instant(wall, (minutes ~/ 15 + 1) * 15);
  }

  String get _zone =>
      _original?.timeZone ??
      _organizationZone ??
      pollOffset(_start.toLocal().timeZoneOffset);

  // Sent on creation: the zone above is the organization's when it has one.
  String get _zoneSource =>
      _organizationZone != null ? 'ORGANIZATION' : 'CREATOR';

  @override
  void initState() {
    super.initState();
    if (_slots.isNotEmpty && _duration == -1) {
      _length.text = _slotLength(_slots.first)?.toString() ?? '';
    }
  }

  void _select(int choice) => setState(() {
    _choice = choice;
    final slot = _slots[choice];
    _start = slot.startsAt!;
    final minutes = _slotLength(slot);
    _duration = _durationPreset(minutes);
    _length.text = minutes?.toString() ?? '';
  });

  Widget _timeField(
    BuildContext context,
    DateTime wall,
    bool start,
    bool blocked, {
    bool changed = false,
    bool invalid = false,
    Widget? detail,
  }) => eventFormTime(
    context,
    wall,
    today: _wall(_now),
    start: start,
    detail: detail,
    changed: changed,
    invalid: invalid,
    describe: start
        ? (minutes) {
            final candidate = _instant(wall, minutes);
            return (
              nextDay: false,
              note: null,
              enabled:
                  candidate.isAfter(_now) || candidate == _original?.started,
            );
          }
        : null,
    pickDate: blocked ? null : () => _date(start: start),
    changeTime: blocked
        ? null
        : (value) => _updateFields(() {
            final instant = _instant(wall, clockMinutes(value));
            if (start) {
              _start = instant;
            } else {
              _custom = instant;
            }
          }),
  );

  Locale? get _locale => Localizations.maybeLocaleOf(context);

  String? get _startError {
    if (_organizationZone != null && _fixed == null && _original == null) {
      return activityString(_locale, 'activity.compose.organizationZoneError');
    }
    if ((_original == null || _original!.started != _start) &&
        !_start.isAfter(_now)) {
      return activityString(_locale, 'activity.compose.startPast');
    }
    if (_start.isAfter(_now.add(const Duration(days: 90)))) {
      return activityString(_locale, 'activity.compose.startLimit');
    }
    return null;
  }

  String? get _lengthError =>
      _duration == -1 && (_minutes == null || _minutes! < 1 || _minutes! > 4320)
      ? activityString(_locale, 'activity.compose.durationLimit')
      : null;

  String? get _closeError {
    if (_closes.isAfter(_start)) {
      return activityString(_locale, 'activity.compose.deadlineAfterStart', {
        'time': activityClock(_wall(_start)),
      });
    }
    if (_started && _closes.isAfter(_original!.closes)) {
      return activityString(_locale, 'activity.compose.deadlineLocked');
    }
    if (_original?.closes != _closes && !_closes.isAfter(_now)) {
      return activityString(_locale, 'activity.compose.deadlinePast');
    }
    return null;
  }

  int? get _cap => _limited ? int.tryParse(_capacity.text) : null;

  String? get _capError {
    if (!_limited) return null;
    final cap = _cap, going = _original?.going ?? 0;
    if (cap == null || cap < 1 || cap > 500) {
      return activityString(_locale, 'activity.compose.capacityLimit');
    }
    if (cap < going) {
      return activityString(_locale, 'activity.compose.capacityTooLow', {
        'count': going,
      });
    }
    return null;
  }

  bool get _rescheduled =>
      _original != null &&
      (_original!.started != _start || _original!.durationMinutes != _minutes);

  int get _scheduled => _reader.events
      .where((row) => !row.cancelled && _now.isBefore(row.started))
      .length;

  String? _optional(TextEditingController controller) =>
      controller.text.trim().isEmpty ? null : controller.text.trim();

  Map<String, Object?> _command() {
    final original = _original;
    final title = _title.text.trim();
    final starts = _start.toUtc().toIso8601String();
    final closes = _closes.toUtc().toIso8601String();
    final data = {
      'title': title,
      'startsAt': starts,
      'durationMinutes': _minutes,
      'location': _optional(_place),
      'notes': _optional(_notes),
      'capacity': _cap,
      'signupClosesAt': closes,
    };
    if (widget.poll case final poll? when _slots.isNotEmpty) {
      final slot = _slots[_choice];
      final startChanged = _start != slot.startsAt;
      final minutes = _minutes;
      final overrides = {
        if (title != poll.title) 'title': title,
        if (startChanged) 'startsAt': starts,
        if (startChanged) 'signupClosesAt': closes,
        if (minutes != null && minutes != _slotLength(slot))
          'durationMinutes': minutes,
      };
      return {
        'fromPollId': poll.id,
        'fromOptionId': slot.id,
        'timeZone': _zone,
        'timeZoneSource': _zoneSource,
        'location': ?_optional(_place),
        'notes': ?_optional(_notes),
        'capacity': ?_cap,
        if (!startChanged && _closes != _start) 'signupClosesAt': closes,
        if (overrides.isNotEmpty) 'overrides': overrides,
      };
    }
    if (original == null) {
      return {
        'timeZone': _zone,
        'timeZoneSource': _zoneSource,
        ...(data..removeWhere((_, value) => value == null)),
      };
    }
    return {
      ...original.revisionCommand,
      if (title != original.title) 'title': title,
      if (_start != original.started) 'startsAt': starts,
      if (_minutes != original.durationMinutes) 'durationMinutes': _minutes,
      if (_optional(_place) != original.location) 'location': _optional(_place),
      if (_optional(_notes) != original.notes) 'notes': _optional(_notes),
      if (_cap != original.capacity) 'capacity': _cap,
      if (_closes != original.closes) 'signupClosesAt': closes,
    };
  }

  Future<void> _submit() async {
    setState(() => _touched = true);
    if (_title.text.trim().isEmpty ||
        _startError != null ||
        _closeError != null ||
        _lengthError != null ||
        _capError != null) {
      return;
    }
    final command = _command();
    if (_original != null && command.length == 2) {
      Navigator.of(context).pop();
      return;
    }
    _submitted = command;
    final saved = await _actions.submit(
      _original == null ? activityEventCreate : activityEventUpdate,
      command,
    );
    if (mounted && saved) Navigator.of(context).pop(_actions.savedEventId);
  }

  Future<void> _retry() async {
    final saved = await _actions.retry();
    if (mounted && saved) Navigator.of(context).pop(_actions.savedEventId);
  }

  Future<void> _cancel() async {
    // The dialog claims this write by identity, so an uncertain cancel can be
    // read back and retried here with its original operation id.
    final command = _submitted = _original!.revisionCommand;
    final saved = await _actions.submit(activityEventCancel, command);
    if (mounted && saved) Navigator.of(context).pop(_original!.id);
  }

  Future<void> _date({required bool start}) async {
    final original = _wall(start ? _start : _custom);
    final picked = await pickEventFormDate(
      context,
      wall: original,
      today: _wall(_now),
      eventStart: _wall(_start),
      start: start,
    );
    if (picked == null || !mounted) return;
    final value = _instant(picked, original.hour * 60 + original.minute);
    setState(() {
      if (start) {
        _start = value;
      } else {
        _custom = value;
      }
    });
  }

  @override
  void dispose() {
    for (final controller in [_title, _place, _notes, _capacity, _length]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_actions, _reader]),
    builder: (context, _) {
      final s = ActivityMetrics.of(context);
      final colors = context.tokens.colors;
      final original = _original;
      final poll = widget.poll;
      final current = _reader.events
          .where((row) => row.id == original?.id)
          .firstOrNull;
      final available = _reader.scheduleDialogAvailable(_stamp);
      final ready =
          available && _reader.status == OrganizationActivityStatus.ready;
      final recovering = ready && _actions.ownsUncertainWrite(_submitted);
      final valid =
          ready &&
          _stamp == _reader.stamp &&
          (original == null
              ? _reader.canCreateEvent
              : current?.canEdit == true &&
                    current?.revision == original.revision);
      final blocked = _actions.busy || _actions.uncertain || !valid;
      final limit = original == null && _scheduled >= 30;
      final cooldown = original == null && _actions.createRateLimited;
      final startTime = _wall(_start);
      final deadlineTime = _wall(_closes);
      final customTime = _wall(_custom);
      final organizationZone =
          _organizationZone != null || original?.zoneSource == 'ORGANIZATION';
      final offset = _fixed ?? _start.toLocal().timeZoneOffset;
      final zoneLabel = timeZoneLabel(
        context,
        _zone,
        fallback: activityOffsetLabel(offset, _locale),
      );
      final fields = valid
          ? [
              ...eventComposeSlotFields(
                slots: _slots,
                locale: _locale,
                choice: _choice,
                blocked: blocked,
                names: widget.poll?.names == true,
                wall: _wall,
                select: _select,
              ),
              if (original == null) ...[
                EventComposePreview(
                  title: _title.text.trim(),
                  clock: activityClock(startTime),
                  details: [
                    activityDay(startTime, _wall(_now), _locale),
                    if (_minutes case final minutes? when minutes > 0)
                      activityString(_locale, 'activity.compose.endsAt', {
                        'time': activityClock(
                          _wall(_start.add(Duration(minutes: minutes))),
                        ),
                      }),
                    ?_optional(_place),
                    if (_cap case final cap?)
                      activityString(_locale, 'activity.compose.maxPeople', {
                        'count': cap,
                      }),
                  ].join(' · '),
                ),
              ],
              eventComposeField(
                context,
                activityString(_locale, 'activity.compose.title'),
                'event-compose-title',
                _title,
                blocked,
                onChanged: (_) => _updateFields(),
                max: _titleMax,
                error: _touched && _title.text.trim().isEmpty
                    ? activityString(_locale, 'activity.compose.titleRequired')
                    : null,
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: s(ActivityPx.eventComposeLabelGap),
                children: [
                  eventFormLabel(
                    context,
                    activityString(_locale, 'activity.compose.startTime'),
                  ),
                  _timeField(
                    context,
                    startTime,
                    true,
                    blocked,
                    changed: original != null && _start != original.started,
                    detail: Text(
                      original == null
                          ? activityString(
                              _locale,
                              organizationZone
                                  ? 'activity.compose.recordOrgZone'
                                  : 'activity.compose.recordViewerZone',
                              {'zone': activityOffsetLabel(offset, _locale)},
                            )
                          : activityString(
                              _locale,
                              _start == original.started
                                  ? 'activity.compose.authorZone'
                                  : 'activity.compose.authorZoneChanged',
                              {
                                'zone': activityOffsetLabel(offset, _locale),
                                'time': activityClock(_wall(original.started)),
                              },
                            ),
                      style: eventFormHintStyle(context),
                    ),
                  ),
                  if (_startError case final error?)
                    Text(
                      error,
                      style: eventFormHintStyle(context, color: colors.danger),
                    ),
                  if (_fixed == null && _organizationZone != null)
                    Text(zoneLabel, style: eventFormHintStyle(context)),
                  if (_rescheduled)
                    Text(
                      activityString(_locale, 'activity.compose.notifyChange', {
                        'count': original!.going,
                      }),
                      style: eventFormHintStyle(context, color: colors.warning),
                    ),
                ],
              ),
              PollComposeTrack<int>(
                schedule: true,
                s: s,
                keyPrefix: 'event-duration',
                labelWidget: eventFormLabel(
                  context,
                  widget.poll == null
                      ? activityString(
                          _locale,
                          'activity.compose.durationOptional',
                        )
                      : activityString(_locale, 'activity.compose.duration'),
                ),
                options: {
                  if (widget.poll == null)
                    0: activityString(_locale, 'activity.compose.noDuration'),
                  60: activityString(_locale, 'activity.compose.hours', {
                    'count': 1,
                  }),
                  120: activityString(_locale, 'activity.compose.hours', {
                    'count': 2,
                  }),
                  180: activityString(_locale, 'activity.compose.hours', {
                    'count': 3,
                  }),
                  -1: activityString(_locale, 'activity.compose.custom'),
                },
                value: _duration,
                changed: blocked
                    ? null
                    : (value) => setState(() => _duration = value),
                detail: Text(
                  _minutes == null
                      ? activityString(
                          _locale,
                          'activity.compose.defaultDuration',
                        )
                      : activityString(_locale, 'activity.compose.endsAt', {
                          'time': activityClock(
                            _wall(_start.add(Duration(minutes: _minutes!))),
                          ),
                        }),
                  style: eventFormHintStyle(
                    context,
                    color:
                        original != null && original.durationMinutes != _minutes
                        ? colors.warning
                        : colors.textSecondary,
                  ),
                ),
              ),
              if (_duration == -1)
                eventComposeField(
                  context,
                  activityString(_locale, 'activity.compose.minutes'),
                  'event-compose-duration',
                  _length,
                  blocked,
                  onChanged: (_) => _updateFields(),
                  max: 4,
                  number: true,
                  error: _lengthError,
                ),
              eventComposeField(
                context,
                activityString(_locale, 'activity.compose.location'),
                'event-compose-location',
                _place,
                blocked,
                onChanged: (_) => _updateFields(),
                max: _placeMax,
              ),
              eventComposeField(
                context,
                activityString(_locale, 'activity.compose.notes'),
                'event-compose-notes',
                _notes,
                blocked,
                onChanged: (_) => _updateFields(),
                max: _notesMax,
                lines: 2,
              ),
              eventComposeCapacityDeadline(
                context,
                s: s,
                locale: _locale,
                blocked: blocked,
                limited: _limited,
                capacity: _capacity,
                capacityError: () => _capError,
                changeCapacity: (value) => setState(() => _limited = value),
                updateFields: _updateFields,
                deadline: _deadline,
                started: () => _started,
                deadlineTime: deadlineTime,
                changeDeadline: (value) => setState(() {
                  if (value == EventComposeDeadline.custom) {
                    _custom = _closes;
                  }
                  _deadline = value;
                }),
                deadlineError: () => _closeError,
                customDeadline: (context, blocked, invalid) => _timeField(
                  context,
                  customTime,
                  false,
                  blocked,
                  invalid: invalid,
                ),
              ),
              if (_cancelling && original != null) ...[
                Text(
                  activityString(_locale, 'activity.compose.notifyCancel', {
                    'count': original.going,
                  }),
                ),
                Wrap(
                  children: [
                    OutlinedButton(
                      onPressed: blocked ? null : _cancel,
                      child: Text(
                        activityString(
                          _locale,
                          'activity.compose.confirmCancel',
                        ),
                      ),
                    ),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: blocked
                          ? null
                          : (_) => setState(() => _cancelling = false),
                      child: Text(
                        activityString(_locale, 'activity.compose.keepEvent'),
                      ),
                    ),
                  ],
                ),
              ],
            ]
          : [
              Text(
                available
                    ? activityString(_locale, 'activity.compose.changedReopen')
                    : activityString(_locale, 'activity.common.unavailable'),
              ),
            ];
      return EventComposeDialog(
        editing: original != null,
        title: original != null
            ? activityString(_locale, 'activity.compose.edit')
            : widget.poll != null
            ? activityString(_locale, 'activity.compose.convert')
            : activityString(_locale, 'activity.compose.create'),
        destination: !available
            ? null
            : original != null
            ? activityString(_locale, 'activity.compose.responses', {
                'going': original.going,
                'declined': original.declined,
              })
            : poll != null
            ? activityString(_locale, 'activity.compose.fromPoll', {
                'title': poll.title,
              })
            : activityString(_locale, 'activity.compose.postTo', {
                'name': widget.organizationName,
              }),
        fields: [
          ...fields,
          if (_actions.error != null &&
              (recovering || valid && !_actions.uncertain))
            EventWriteFeedback(
              actions: _actions,
              onRetry: recovering ? _retry : null,
            ),
        ],
        destructiveAction: valid && original?.canCancel == true && !_cancelling
            ? OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: colors.danger),
                onPressed: blocked
                    ? null
                    : () => setState(() => _cancelling = true),
                child: Text(
                  activityString(_locale, 'activity.compose.cancelEvent'),
                ),
              )
            : null,
        footerNote: !valid
            ? null
            : limit
            ? activityString(_locale, 'activity.compose.eventLimit')
            : cooldown
            ? activityString(_locale, 'activity.compose.cooldown')
            : widget.poll != null
            ? activityString(_locale, 'activity.compose.conversionNote')
            : original == null
            ? activityString(_locale, 'activity.compose.createNote')
            : activityString(_locale, 'activity.compose.editNote'),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: (_) => Navigator.of(context).pop(),
            child: Text(
              !valid
                  ? activityString(_locale, 'activity.common.dismiss')
                  : original == null
                  ? activityString(_locale, 'activity.compose.cancel')
                  : activityString(_locale, 'activity.compose.discard'),
            ),
          ),
          if (valid)
            FilledButton(
              key: const Key('event-compose-submit'),
              style: eventComposePrimaryStyle(context),
              onPressed:
                  blocked ||
                      limit ||
                      cooldown ||
                      _cancelling ||
                      _startError != null ||
                      _closeError != null ||
                      _capError != null ||
                      _lengthError != null ||
                      (_touched && _title.text.trim().isEmpty) ||
                      (widget.poll != null && _slots.isEmpty)
                  ? null
                  : _submit,
              child: Text(
                _actions.busy
                    ? activityString(_locale, 'activity.common.submitting')
                    : original == null
                    ? activityString(_locale, 'activity.compose.create')
                    : _rescheduled
                    ? activityString(_locale, 'activity.compose.saveNotify', {
                        'count': original.going,
                      })
                    : activityString(_locale, 'activity.compose.save'),
              ),
            ),
        ],
      );
    },
  );
}

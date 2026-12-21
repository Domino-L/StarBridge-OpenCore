import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/styles/organization_activity_palette.dart';
import '../../platform/bridge/activity_protocol.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_reader.dart';
import 'organization_holo.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_compose_pickers.dart';
import 'organization_poll_compose_rows.dart';
import 'organization_poll_compose_track.dart';
import 'organization_poll_feedback.dart';
import 'organization_poll_band_layout.dart' show pollMonthDay;
import 'organization_poll_view.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

const _durations = [
  Duration(hours: 1),
  Duration(days: 1),
  Duration(days: 3),
  Duration(days: 7),
];
const _titleLimit = 40;

class OrganizationPollCompose extends StatefulWidget {
  const OrganizationPollCompose({
    required this.organization,
    required this.actions,
    super.key,
  });

  final String organization;
  final PollActions actions;

  @override
  State<OrganizationPollCompose> createState() => _ComposeState();
}

class _ComposeState extends State<OrganizationPollCompose> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _options = [PollComposeOptionDraft(), PollComposeOptionDraft()];
  final _removed = <PollComposeOptionDraft>[];
  final _now = DateTime.now;
  late Duration _offset = _now().timeZoneOffset;
  bool _schedule = false, _multiple = false, _names = false;
  bool _namesTouched = false, _selectionTouched = false;
  int _deadline = 1;
  DateTime? _custom;

  PollActions get _actions => widget.actions;

  @override
  void dispose() {
    _title.dispose();
    for (final option in [..._options, ..._removed]) {
      option.text.dispose();
    }
    super.dispose();
  }

  String _stamp(DateTime date, Locale? locale) => activityString(
    locale,
    'activity.poll.stamp',
    {'date': pollMonthDay(date, locale), 'time': pollClock(date)},
  );

  Map<String, Object?> _command() {
    final close = _deadline < _durations.length
        ? _actions.reader.polls.now.add(_durations[_deadline])
        : _custom!;
    return {
      'kind': _schedule ? 'SCHEDULE' : 'STANDARD',
      'title': _title.text.trim(),
      'selectionMode': _multiple ? 'MULTIPLE' : 'SINGLE',
      'visibility': _names ? 'NAMES' : 'COUNTS_ONLY',
      'closesAt': close.toUtc().toIso8601String(),
      'options': [
        for (final option in _options)
          if (_schedule)
            {
              'startsAt': option.start!.subtract(_offset).toIso8601String(),
              'endsAt': option.finish!.subtract(_offset).toIso8601String(),
              'timeZone': pollZoneId(_offset),
            }
          else
            {'label': option.text.text.trim()},
      ],
    };
  }

  Future<void> _submit() async {
    setState(() {});
    if (!_form.currentState!.validate()) return;
    final saved = await _actions.submit(activityPollCreate, _command());
    if (saved && mounted) dismissStarBridgeDialog(context);
  }

  Widget _segments<T>(
    double Function((double, double)) s,
    String label,
    String keyPrefix,
    Map<T, String> options,
    T value,
    ValueChanged<T>? changed, {
    Widget? detail,
  }) => PollComposeTrack<T>(
    s: s,
    keyPrefix: keyPrefix,
    labelWidget: _fieldLabel(s, label),
    options: options,
    value: value,
    changed: changed,
    detail: detail,
  );

  Widget _fieldLabel(double Function((double, double)) s, String label) {
    final colors = context.tokens.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: s(ActivityPx.composeLabelGap)),
      child: Text(
        label,
        style: TextStyle(
          fontSize: s(ActivityPx.composeLabel),
          color: colors.textSecondary,
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration(
    double Function((double, double)) s, {
    Widget? counter,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(s(ActivityPx.fieldRadius)),
      borderSide: const BorderSide(
        color: OrganizationActivityPalette.dialogBorder,
      ),
    );
    return InputDecoration(
      isDense: true,
      constraints: BoxConstraints(minHeight: s(ActivityPx.fieldHeight)),
      contentPadding: EdgeInsets.symmetric(
        horizontal: s(ActivityPx.fieldPad),
        vertical:
            (s(ActivityPx.fieldHeight) - s(ActivityPx.fieldText) * 1.3) / 2,
      ),
      filled: true,
      fillColor: OrganizationActivityPalette.fieldFill,
      counterText: '',
      suffixIconConstraints: const BoxConstraints(minHeight: 0),
      suffixIcon: counter,
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(
          color: context.tokens.colors.accent,
          width: s(ActivityPx.gridLead),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final routeMedia = MediaQuery.of(context);
    // A menu navigator can retain its minimum panel width beyond the view.
    return MediaQuery.fromView(
      view: View.of(context),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.min(
            box.maxWidth,
            MediaQuery.sizeOf(context).width,
          );
          return MediaQuery(
            data: routeMedia,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(width: width, child: _buildDialog(width)),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDialog(double routeWidth) => ListenableBuilder(
    listenable: _actions,
    builder: (context, _) {
      final locale = Localizations.maybeLocaleOf(context);
      String copy(String key, [Map<String, Object> args = const {}]) =>
          activityString(locale, 'activity.$key', args);
      final reader = _actions.reader;
      final colors = context.tokens.colors;
      final unavailable =
          reader.status != OrganizationActivityStatus.ready ||
          !reader.canCreatePoll;
      final limit =
          reader.polls.active.length >= 10 ||
          _actions.error == 'ACTIVITY_OPEN_POLL_LIMIT';
      final disabled =
          unavailable || limit || _actions.busy || _actions.uncertain;
      final warning = limit
          ? pollErrorText('ACTIVITY_OPEN_POLL_LIMIT', locale)
          : unavailable
          ? copy('common.unavailable')
          : _actions.createRateLimited
          ? pollErrorText('ACTIVITY_CREATE_RATE_LIMITED', locale)
          : _actions.error == null
          ? null
          : pollErrorText(_actions.error!, locale);
      const dialogInsets = EdgeInsets.symmetric(horizontal: 40, vertical: 24);
      final media = MediaQuery.of(context);
      final available = math.max(
        0.0,
        routeWidth -
            media.padding.horizontal -
            media.viewInsets.horizontal -
            dialogInsets.horizontal,
      );
      final s = ActivityMetrics.forWidth(routeWidth);
      final width = math.min(s(ActivityPx.composeWidth), available);
      final inset = s(ActivityPx.composePadX);
      final muted = TextStyle(
        fontSize: s(ActivityPx.composeSmall),
        color: colors.textSecondary,
      );
      final fieldStyle = TextStyle(fontSize: s(ActivityPx.fieldText));
      return AlertDialog(
        key: const Key('poll-compose'),
        insetPadding: dialogInsets,
        constraints: BoxConstraints.tightFor(width: width),
        scrollable: true,
        backgroundColor: OrganizationActivityPalette.dialogFill,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          side: const BorderSide(
            color: OrganizationActivityPalette.dialogBorder,
          ),
          borderRadius: BorderRadius.circular(s(ActivityPx.composeRadius)),
        ),
        titlePadding: EdgeInsets.fromLTRB(
          inset,
          s(ActivityPx.composePadTop),
          inset,
          s(ActivityPx.small),
        ),
        contentPadding: EdgeInsets.symmetric(horizontal: inset),
        titleTextStyle: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: colors.textPrimary,
          fontSize: s(ActivityPx.composeTitle),
          fontWeight: FontWeight.w700,
        ),
        title: Row(
          children: [
            Expanded(child: Text(copy('poll.create'))),
            Flexible(
              // Preview: "发到 {组织}" sits at the far right of the title row.
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  copy('compose.postTo', {'name': widget.organization}),
                  style: muted,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: math.max(0, width - 2 * inset),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (unavailable)
                  Text(warning!, style: muted)
                else ...[
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(
                      horizontal: s(ActivityPx.previewPadX),
                      vertical: s(ActivityPx.previewPadY),
                    ),
                    decoration: BoxDecoration(
                      color: OrganizationActivityPalette.fieldFill,
                      border: Border.all(
                        color: OrganizationActivityPalette.divider,
                      ),
                      borderRadius: BorderRadius.circular(
                        s(ActivityPx.previewRadius),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(copy('preview.label'), style: muted),
                        if (_title.text.trim().isNotEmpty)
                          Text(
                            _schedule
                                ? copy('poll.previewSchedule', {
                                    'title': _title.text,
                                  })
                                : _title.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: s(ActivityPx.previewTitle),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        Text(
                          [
                            for (final option in _options)
                              if (_schedule && option.start != null)
                                '${_stamp(option.start!, locale)}–${option.end?.format(context) ?? ''}'
                              else if (!_schedule &&
                                  option.text.text.isNotEmpty)
                                option.text.text,
                            _names
                                ? copy('poll.showNames')
                                : copy('poll.countsOnly'),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _fieldLabel(s, copy('compose.title')),
                  TextFormField(
                    key: const Key('poll-compose-title'),
                    controller: _title,
                    enabled: !disabled,
                    maxLength: _titleLimit,
                    style: fieldStyle,
                    decoration: _fieldDecoration(
                      s,
                      counter: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: s(ActivityPx.fieldPad),
                        ),
                        child: Text(
                          '${_title.text.characters.length}/$_titleLimit',
                          style: muted,
                        ),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'compose.titleRequired'
                        : null,
                    errorBuilder: (context, error) =>
                        Text(copy(error), overflow: TextOverflow.ellipsis),
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
                  SizedBox(height: s(ActivityPx.composeBarPadding)),
                  Wrap(
                    spacing: 24,
                    runSpacing: 12,
                    children: [
                      _segments<bool>(
                        s,
                        copy('poll.type'),
                        '类型',
                        {
                          false: copy('poll.standardType'),
                          true: copy('poll.scheduleType'),
                        },
                        _schedule,
                        disabled
                            ? null
                            : (value) => setState(() {
                                _schedule = value;
                                if (!_namesTouched) _names = value;
                                if (!_selectionTouched) _multiple = value;
                              }),
                      ),
                      _segments<bool>(
                        s,
                        copy('poll.selection'),
                        '怎么选',
                        {
                          false: copy('poll.single'),
                          true: copy('poll.multiple'),
                        },
                        _multiple,
                        disabled
                            ? null
                            : (value) => setState(() {
                                _multiple = value;
                                _selectionTouched = true;
                              }),
                      ),
                      _segments<bool>(
                        s,
                        copy('poll.resultsVisibility'),
                        '结果显示',
                        {
                          false: copy('poll.countsOnly'),
                          true: copy('poll.showNames'),
                        },
                        _names,
                        disabled
                            ? null
                            : (value) => setState(() {
                                _names = value;
                                _namesTouched = true;
                              }),
                      ),
                    ],
                  ),
                  SizedBox(height: s(ActivityPx.composeBarPadding)),
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _fieldLabel(s, copy('poll.optionLimit')),
                      if (_schedule)
                        DropdownButton<Duration>(
                          key: const Key('poll-compose-zone'),
                          value: _offset,
                          onChanged: disabled
                              ? null
                              : (value) => setState(() => _offset = value!),
                          items: [
                            for (final offset in {
                              for (var hour = -12; hour <= 14; hour++)
                                Duration(hours: hour),
                              ...pollFixedZones.keys.map(
                                (minute) => Duration(minutes: minute),
                              ),
                              _offset,
                            })
                              DropdownMenuItem(
                                value: offset,
                                child: Text(
                                  copy('poll.composeZone', {
                                    'offset': pollOffset(offset),
                                  }),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                  for (final option in _options)
                    buildPollComposeOptionRow(
                      context,
                      option,
                      copy: copy,
                      s: s,
                      fieldStyle: fieldStyle,
                      fieldDecoration: _fieldDecoration(s),
                      disabled: disabled,
                      schedule: _schedule,
                      now: _now,
                      stamp: (date) => _stamp(date, locale),
                      isMounted: () => mounted,
                      update: setState,
                      remove: _options.length <= 2 || disabled
                          ? null
                          : () => setState(() {
                              _options.remove(option);
                              _removed.add(option);
                            }),
                    ),
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate: _options.length == 6 || disabled
                        ? null
                        : (_) => setState(
                            () => _options.add(PollComposeOptionDraft()),
                          ),
                    child: Text(
                      _options.length == 6
                          ? copy('poll.maxOptions')
                          : copy('poll.addOption'),
                    ),
                  ),
                  FormField<DateTime>(
                    validator: (_) => _deadline != 4
                        ? null
                        : _custom == null || !_custom!.isAfter(reader.polls.now)
                        ? 'poll.deadlineRequired'
                        : _custom!.difference(reader.polls.now) >
                              _durations.last
                        ? 'poll.maxDuration'
                        : null,
                    builder: (state) {
                      final overLimit =
                          _deadline == 4 &&
                          _custom != null &&
                          _custom!.difference(reader.polls.now) >
                              _durations.last;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _segments<int>(
                            s,
                            copy('poll.closes'),
                            '截止',
                            {
                              0: copy('poll.durationHour'),
                              1: copy('poll.durationDay'),
                              2: copy('poll.durationThreeDays'),
                              3: copy('poll.durationWeek'),
                              4: copy('compose.custom'),
                            },
                            _deadline,
                            disabled
                                ? null
                                : (value) => setState(() => _deadline = value),
                            detail: Text(
                              copy('poll.maxDuration'),
                              key: overLimit
                                  ? const Key('poll-deadline-error')
                                  : null,
                              style: muted,
                              semanticsLabel: overLimit
                                  ? copy('poll.deadlineTooLate')
                                  : null,
                            ),
                          ),
                          if (_deadline == 4)
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                StarBridgeActionButton(
                                  kind: StarBridgeActionKind.secondary,
                                  onActivate: disabled
                                      ? null
                                      : (_) async {
                                          final now = _now();
                                          final value = await pollPickDateTime(
                                            context,
                                            first: now,
                                            last: now.add(_durations.last),
                                          );
                                          if (mounted && value != null) {
                                            setState(() => _custom = value);
                                          }
                                        },
                                  child: Text(
                                    _custom == null
                                        ? copy('poll.chooseDateTime')
                                        : _stamp(_custom!, locale),
                                  ),
                                ),
                                if (state.errorText case final error?
                                    when !overLimit &&
                                        error != 'poll.maxDuration')
                                  Text(copy(error), style: muted),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        actionsPadding: EdgeInsets.fromLTRB(
          inset,
          s(ActivityPx.composeBarMargin),
          inset,
          s(ActivityPx.composePadBottom),
        ),
        buttonPadding: EdgeInsets.zero,
        actions: [
          SizedBox(
            width: math.max(0, width - 2 * inset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(
                  height: s(ActivityPx.rule),
                  thickness: s(ActivityPx.rule),
                  color: OrganizationActivityPalette.divider,
                ),
                SizedBox(height: s(ActivityPx.composeBarPadding)),
                Row(
                  children: [
                    Expanded(
                      child: _actions.uncertain && !unavailable
                          ? PollWriteNotice(actions: _actions)
                          : Text(
                              warning ?? copy('poll.createReminder'),
                              style: warning == null
                                  ? muted
                                  : muted.copyWith(color: colors.danger),
                            ),
                    ),
                    const SizedBox(width: 10),
                    OrganizationHoloFace(
                      outsideSurface: true,
                      child: StarBridgeActionButton(
                        kind: StarBridgeActionKind.secondary,
                        minHeight: s(ActivityPx.buttonHeight),
                        nativeStyle: OutlinedButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                          minimumSize: Size(0, s(ActivityPx.buttonHeight)),
                          padding: EdgeInsets.symmetric(
                            horizontal: s(ActivityPx.buttonInset),
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: OrganizationHoloBorder(
                            cut: s(ActivityPx.buttonCut),
                          ),
                        ),
                        onActivate: _actions.busy
                            ? null
                            : (source) => dismissStarBridgeDialog(
                                context,
                                source: source,
                              ),
                        child: Text(
                          copy('compose.cancel'),
                          style: TextStyle(
                            fontSize: s(ActivityPx.buttonText),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OrganizationHoloFace(
                      outsideSurface: true,
                      child: StarBridgeActionButton(
                        controlKey: const Key('poll-compose-submit'),
                        kind: StarBridgeActionKind.primary,
                        minHeight: s(ActivityPx.buttonHeight),
                        nativeStyle: FilledButton.styleFrom(
                          backgroundColor: colors.accent,
                          foregroundColor: OrganizationActivityPalette.onAccent,
                          disabledBackgroundColor:
                              OrganizationActivityPalette.disabledButtonFill,
                          disabledForegroundColor: colors.textDisabled,
                          minimumSize: Size(0, s(ActivityPx.buttonHeight)),
                          padding: EdgeInsets.symmetric(
                            horizontal: s(ActivityPx.buttonInset),
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: OrganizationHoloBorder(
                            cut: s(ActivityPx.buttonCut),
                          ),
                        ),
                        onActivate: disabled || _actions.createRateLimited
                            ? null
                            : (_) => _submit(),
                        child: Text(
                          _actions.busy
                              ? copy('common.submitting')
                              : copy('poll.create'),
                          style: TextStyle(
                            fontSize: s(ActivityPx.buttonText),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

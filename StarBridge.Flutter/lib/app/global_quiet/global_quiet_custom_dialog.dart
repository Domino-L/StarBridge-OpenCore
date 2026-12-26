import 'package:flutter/material.dart';

import '../localization/global_quiet_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/clock_field.dart';
import '../../shared/duration_field.dart';
import 'global_quiet_source.dart';
import 'global_quiet_ui.dart';

Future<GlobalQuietSelection?> showGlobalQuietCustomDialog(
  BuildContext context, {
  GlobalQuietDuration? initial,
  bool defaultOnly = false,
  Future<void> Function(GlobalQuietSelection)? onSave,
}) => showDialog<GlobalQuietSelection>(
  context: context,
  builder: (context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: GlobalQuietCustomForm(
        initial: initial,
        defaultOnly: defaultOnly,
        onSave: onSave,
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: (selection) => Navigator.of(context).pop(selection),
      ),
    ),
  ),
);

/// Shared by the main window dialog and the height-measured tray surface.
class GlobalQuietCustomForm extends StatefulWidget {
  const GlobalQuietCustomForm({
    required this.onCancel,
    required this.onConfirm,
    this.initial,
    this.defaultOnly = false,
    this.onSave,
    this.now = DateTime.now,
    super.key,
  });

  final VoidCallback onCancel;
  final ValueChanged<GlobalQuietSelection> onConfirm;
  final Future<void> Function(GlobalQuietSelection)? onSave;
  final GlobalQuietDuration? initial;
  final bool defaultOnly;
  final DateTime Function() now;

  @override
  State<GlobalQuietCustomForm> createState() => _GlobalQuietCustomFormState();
}

class _GlobalQuietCustomFormState extends State<GlobalQuietCustomForm> {
  late int _duration;
  late final TextEditingController _deadline;
  late bool _byDeadline, _tomorrow;

  bool _remember = false;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final start = widget.initial;
    _duration = start?.minutes ?? 180;
    _byDeadline = !widget.defaultOnly && start?.kind == 'until';
    _tomorrow = start?.day == 'tomorrow';
    final nextHour = widget.now().add(const Duration(hours: 1));
    _deadline = TextEditingController(
      text: start?.time ?? quietClock(nextHour.hour, nextHour.minute),
    );
  }

  @override
  void dispose() {
    _deadline.dispose();
    super.dispose();
  }

  GlobalQuietSelection? _selection(DateTime now) {
    final total = _duration;
    if (!_byDeadline && (total < 1 || total > 1440)) {
      return null;
    }
    if (_byDeadline &&
        !RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$')
            .hasMatch(_deadline.text)) {
      return null;
    }
    final selection = GlobalQuietSelection(
      _byDeadline
          ? GlobalQuietDuration.until(
              time: _deadline.text,
              day: _tomorrow ? 'tomorrow' : 'today',
            )
          : GlobalQuietDuration.minutes(total),
      remember: !_byDeadline && !widget.defaultOnly && _remember,
    );
    return selection.deadline(now)!.isAfter(now) ? selection : null;
  }

  Future<void> _confirm() async {
    if (_saving) return;
    final selection = _selection(widget.now().toLocal());
    if (selection == null) return;
    final save = widget.onSave;
    if (save != null) {
      setState(() {
        _saving = true;
        _saveError = null;
      });
      try {
        await save(selection);
      } on Object catch (error) {
        if (mounted) {
          setState(() {
            _saving = false;
            _saveError = globalQuietSaveErrorKey(error);
          });
        }
        return;
      }
    }
    if (mounted) widget.onConfirm(selection);
  }

  Widget _modeSelector(GlobalQuietCopy copy) {
    final segments = [
      StarBridgeSegment(value: false, label: copy.text('byDuration')),
      StarBridgeSegment(value: true, label: copy.text('byDeadline')),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => StarBridgeSegmentedControl<bool>(
        segments: segments,
        adaptiveDirection: _modeWidth(context, segments) > constraints.maxWidth
            ? Axis.vertical
            : Axis.horizontal,
        value: _byDeadline,
        onChanged: (next) => setState(() {
          _byDeadline = next;
          if (_byDeadline) _remember = false;
        }),
      ),
    );
  }

  double _modeWidth(
    BuildContext context,
    List<StarBridgeSegment<bool>> segments,
  ) {
    final theme = Theme.of(context);
    double width(String label, TextStyle? style) => TextPainter.computeWidth(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    ).ceilToDouble();

    var nativeWidth = 0.0;
    if (resolveStarBridgeInteraction(context).suite ==
        InteractionSuite.standard) {
      // Native segments are equal-width TextButtons with a shared outline.
      final style = SegmentedButtonTheme.of(context).style;
      final labelStyle =
          style?.textStyle?.resolve({}) ?? theme.textTheme.labelLarge;
      final padding =
          style?.padding?.resolve({}) ??
          ButtonStyleButton.scaledPadding(
            EdgeInsets.symmetric(horizontal: theme.useMaterial3 ? 12 : 8),
            const EdgeInsets.symmetric(horizontal: 8),
            const EdgeInsets.symmetric(horizontal: 4),
            MediaQuery.textScalerOf(context)
                    .scale(theme.textTheme.labelLarge?.fontSize ?? 14) /
                14,
          );
      final widest = segments
          .map((s) => width(s.label, labelStyle))
          .reduce((a, b) => a > b ? a : b);
      nativeWidth = (widest + padding.horizontal) * segments.length;
      // Native padding shrinks as text grows. For enlarged labels, stack
      // at least as early as the other suites using the same localized copy.
      final fontSize = labelStyle?.fontSize ?? 14;
      if (MediaQuery.textScalerOf(context).scale(fontSize) <= fontSize) {
        return nativeWidth;
      }
    }
    // SuiteSteadyLabel reserves the wider face even when unselected.
    var total = 2.0 * (1 + 2); // Track border and inset on both sides.
    for (final segment in segments) {
      final style = theme.textTheme.bodySmall ?? const TextStyle();
      final regular = width(
        segment.label,
        style.copyWith(fontWeight: FontWeight.w400),
      );
      final bold = width(
        segment.label,
        style.copyWith(fontWeight: FontWeight.w600),
      );
      total += 2 * 12 + (regular > bold ? regular : bold);
    }
    return nativeWidth > total ? nativeWidth : total;
  }

  @override
  Widget build(BuildContext context) {
    final copy = GlobalQuietCopy.of(context);
    final now = widget.now().toLocal();
    final selection = _selection(now);
    final deadline = selection?.deadline(now);
    final sameDay = deadline != null && DateUtils.isSameDay(now, deadline);
    final form = SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const StarBridgeIcon(StarBridgeIconSemantic.quiet, size: 16),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    copy.text('dialog'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            if (!widget.defaultOnly) _modeSelector(copy),
            const SizedBox(height: 10),
            if (!_byDeadline) ...[
              StarBridgeDurationPresets(
                fillLoneLastRow: true,
                value: Duration(minutes: _duration),
                options: [
                  for (final minutes in [30, 60, 180, 240, 480])
                    (
                      key: ValueKey('quiet-preset-$minutes'),
                      value: Duration(minutes: minutes),
                      label: copy.duration(minutes),
                    ),
                ],
                onChanged: (v) => setState(() => _duration = v.inMinutes),
              ),
              const SizedBox(height: 12),
              StarBridgeDurationField(
                keyPrefix: 'quiet',
                value: _duration,
                hoursLabel: copy.text('hours'),
                minutesLabel: copy.text('minutes'),
                onChanged: (v) => setState(() => _duration = v),
              ),
            ] else ...[
              Wrap(
                spacing: 6,
                children: [
                  for (final tomorrow in [false, true])
                    StarBridgeChoiceChip(
                      label: copy.text(tomorrow ? 'tomorrow' : 'today'),
                      selected: _tomorrow == tomorrow,
                      onSelected: (_) => setState(() => _tomorrow = tomorrow),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              // The shared hour and minute lists (D955), any minute like the
              // quiet hours in settings; the line below shows the result.
              StarBridgeClockField(
                key: const Key('quiet-deadline'),
                keyPrefix: 'quiet-deadline',
                value: _deadline.text,
                minuteSteps: List.generate(60, (minute) => minute),
                onChanged: (value) => setState(() => _deadline.text = value),
              ),
            ],
            const SizedBox(height: 10),
            DecoratedBox(
              decoration: BoxDecoration(
                color: context.tokens.surfaces.chrome.fill,
                borderRadius: context.tokens.shape.small,
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  deadline == null
                      ? copy.text(
                          _byDeadline
                              ? 'invalid'
                              : _duration > 1440
                              ? 'durationLimit'
                              : 'durationRange',
                        )
                      : [
                          copy.text(
                            'ends',
                            '${copy.text(sameDay ? 'today' : 'tomorrow')} ${quietClock(deadline.hour, deadline.minute)}',
                          ),
                          if (_byDeadline)
                            copy.duration(
                              (deadline.difference(now).inSeconds + 59) ~/ 60,
                            ),
                        ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            if (_byDeadline)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  copy.text('rememberDurationOnly'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (!widget.defaultOnly)
              StarBridgeSwitch.tile(
                controlKey: const Key('quiet-remember'),
                label: copy.text('remember'),
                value: _remember,
                onChanged: (value) => setState(() => _remember = value),
              ),
            if (_saveError case final error?)
              Text(
                copy.text(error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: _saving ? null : (_) => widget.onCancel(),
                  child: Text(copy.text('cancel')),
                ),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.primary,
                  controlKey: const Key('quiet-confirm'),
                  onActivate: selection == null || _saving
                      ? null
                      : (_) => _confirm(),
                  child: Text(copy.text(widget.defaultOnly ? 'save' : 'start')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: !_saving,
      child: AbsorbPointer(absorbing: _saving, child: form),
    );
  }
}

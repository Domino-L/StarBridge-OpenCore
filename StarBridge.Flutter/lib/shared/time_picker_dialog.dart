import 'package:flutter/material.dart';

import '../design_system/interaction/starbridge_action_button.dart';
import '../design_system/interaction/starbridge_alert_dialog.dart';
import '../design_system/interaction/starbridge_dialog.dart';
import 'clock_field.dart';

String _text(BuildContext context, {required bool confirm}) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode != 'zh') return confirm ? 'OK' : 'Back';
  final traditional =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return confirm ? (traditional ? '確定' : '确定') : '返回';
}

/// Shared hour/minute picker. Cancellation returns null; the initial minute
/// stays unchanged until the user selects another value, including off-grid times.
Future<TimeOfDay?> showStarBridgeTimePicker(
  BuildContext context, {
  required TimeOfDay initial,
  required String Function(BuildContext) titleBuilder,
  String keyPrefix = 'time-picker',
  List<int> minuteSteps = clockMinuteSteps,
  String Function(BuildContext)? confirmBuilder,
}) => showStarBridgeDialog<TimeOfDay>(
  context,
  useRootNavigator: false,
  builder: (context) => _TimeDialog(
    initial: initial,
    titleBuilder: titleBuilder,
    keyPrefix: keyPrefix,
    minuteSteps: minuteSteps,
    confirmBuilder: confirmBuilder,
  ),
);

class _TimeDialog extends StatefulWidget {
  const _TimeDialog({
    required this.initial,
    required this.titleBuilder,
    required this.keyPrefix,
    required this.minuteSteps,
    required this.confirmBuilder,
  });

  final TimeOfDay initial;
  final String Function(BuildContext) titleBuilder;
  final String keyPrefix;
  final List<int> minuteSteps;
  final String Function(BuildContext)? confirmBuilder;

  @override
  State<_TimeDialog> createState() => _TimeDialogState();
}

class _TimeDialogState extends State<_TimeDialog> {
  late String _value = clockText(
    widget.initial.hour * 60 + widget.initial.minute,
  );

  @override
  Widget build(BuildContext context) {
    final minutes = clockMinutes(_value);
    return StarBridgeAlertDialog(
      title: widget.titleBuilder(context),
      content: StarBridgeClockField(
        key: ValueKey('${widget.keyPrefix}-dialog'),
        value: _value,
        keyPrefix: widget.keyPrefix,
        minuteSteps: widget.minuteSteps,
        onChanged: (value) => setState(() => _value = value),
      ),
      actions: [
        StarBridgeDialogAction.close(label: _text(context, confirm: false)),
        StarBridgeDialogAction(
          controlKey: ValueKey('${widget.keyPrefix}-confirm'),
          label:
              widget.confirmBuilder?.call(context) ??
              _text(context, confirm: true),
          kind: StarBridgeActionKind.secondary,
          onActivate: minutes < 0
              ? null
              : (_) => Navigator.of(context)
                    .pop(TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60)),
        ),
      ],
    );
  }
}

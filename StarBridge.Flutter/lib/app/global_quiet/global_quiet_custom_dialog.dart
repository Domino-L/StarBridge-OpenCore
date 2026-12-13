import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/global_quiet_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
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
  late final TextEditingController _hours, _minutes, _deadline;
  late bool _byDeadline, _tomorrow;

  bool _remember = false;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final start = widget.initial;
    final minutes = start?.minutes ?? 180;
    _hours = TextEditingController(text: '${minutes ~/ 60}');
    _minutes = TextEditingController(text: '${minutes % 60}'.padLeft(2, '0'));
    _byDeadline = !widget.defaultOnly && start?.kind == 'until';
    _tomorrow = start?.day == 'tomorrow';
    final nextHour = widget.now().add(const Duration(hours: 1));
    _deadline = TextEditingController(
      text: start?.time ?? quietClock(nextHour.hour, nextHour.minute),
    );
  }

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    _deadline.dispose();
    super.dispose();
  }

  GlobalQuietSelection? _selection(DateTime now) {
    final hours = int.tryParse(_hours.text) ?? 0;
    final minutes = int.tryParse(_minutes.text) ?? 0;
    final total = hours * 60 + minutes;
    if (!_byDeadline && (minutes >= 60 || total < 1 || total > 1440)) {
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

  Widget _number(String key, String label, TextEditingController controller) =>
      SizedBox(
        width: 66,
        child: TextField(
          key: Key(key),
          controller: controller,
          contextMenuBuilder: starBridgeTextContextMenu,
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final copy = GlobalQuietCopy.of(context);
    final now = widget.now().toLocal();
    final selection = _selection(now);
    final deadline = selection?.deadline(now);
    final total =
        (int.tryParse(_hours.text) ?? 0) * 60 +
        (int.tryParse(_minutes.text) ?? 0);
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
                Text(
                  copy.text('dialog'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ],
            ),
            const Divider(height: 20),
            if (!widget.defaultOnly)
              StarBridgeSegmentedControl<bool>(
                segments: [
                  StarBridgeSegment(
                    value: false,
                    label: copy.text('byDuration'),
                  ),
                  StarBridgeSegment(
                    value: true,
                    label: copy.text('byDeadline'),
                  ),
                ],
                value: _byDeadline,
                onChanged: (next) => setState(() {
                  _byDeadline = next;
                  if (_byDeadline) _remember = false;
                }),
              ),
            const SizedBox(height: 10),
            if (!_byDeadline) ...[
              Wrap(
                spacing: 5,
                children: [
                  for (final minutes in [30, 60, 180, 240, 480])
                    StarBridgeChoiceChip(
                      label: copy.duration(minutes),
                      selected: total == minutes,
                      onSelected: (_) => setState(() {
                        _hours.text = '${minutes ~/ 60}';
                        _minutes.text = '${minutes % 60}'.padLeft(2, '0');
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  _number('quiet-hours', copy.text('hours'), _hours),
                  _number('quiet-minutes', copy.text('minutes'), _minutes),
                ],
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
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: 108,
                  child: TextField(
                    key: const Key('quiet-deadline'),
                    controller: _deadline,
                    contextMenuBuilder: starBridgeTextContextMenu,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: copy.text('time'),
                      hintText: 'HH:mm',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')),
                      LengthLimitingTextInputFormatter(5),
                    ],
                  ),
                ),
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
                      ? copy.text('invalid')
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

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../common/organization_settings_surface.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'notification_organization_options.dart';
import 'notification_organization_preset.dart';
import 'notification_settings_models.dart';
import 'notification_settings_common.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// Ready-made choices for one organization. 自定义 only reports that the
/// switches below match neither of the other two; choosing it changes nothing.
class NotificationOrganizationPresetSelector extends StatelessWidget {
  const NotificationOrganizationPresetSelector({
    required this.sourceRef,
    required this.fleet,
    required this.choice,
    required this.onChanged,
    super.key,
  });
  final String sourceRef;
  final bool fleet;
  final OrganizationChoice choice;
  final ValueChanged<OrganizationChoice>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return StarBridgeSegmentedControl<OrganizationPreset>(
      controlKey: Key('notification-source-preset-$sourceRef'),
      segments: [
        for (final preset in OrganizationPreset.values)
          StarBridgeSegment(
            value: preset,
            label: strings.text('settings.notification.preset.${preset.name}'),
          ),
      ],
      value: organizationPreset(choice, fleet: fleet),
      onChanged: onChanged == null
          ? null
          : (preset) {
              if (preset == OrganizationPreset.custom) return;
              onChanged!(applyOrganizationPreset(choice, preset, fleet: fleet));
            },
    );
  }
}

/// Always expanded. The parent owns the draft and persistence transaction.
class NotificationOrganizationControls extends StatefulWidget {
  const NotificationOrganizationControls({
    required this.sourceRef,
    required this.official,
    required this.mode,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.mainFleet = false,
    super.key,
  });
  final String sourceRef;
  final bool official, enabled, mainFleet;
  final NotificationSourceMode mode;
  final NotificationOrganizationOptions value;
  final ValueChanged<OrganizationChoice> onChanged;
  @override
  State<NotificationOrganizationControls> createState() => _State();
}

class _State extends State<NotificationOrganizationControls> {
  late final _start = TextEditingController(
    text: _format(widget.value.startMinute),
  );
  late final _end = TextEditingController(
    text: _format(widget.value.endMinute),
  );
  String _format(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
  int _parse(String value) {
    if (!RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(value)) {
      return -1;
    }
    final pieces = value.split(':');
    return int.parse(pieces[0]) * 60 + int.parse(pieces[1]);
  }

  @override
  void didUpdateWidget(NotificationOrganizationControls old) {
    super.didUpdateWidget(old);
    if (old.sourceRef != widget.sourceRef || old.value != widget.value) {
      if (_parse(_start.text) != widget.value.startMinute) {
        _start.text = _format(widget.value.startMinute);
      }
      if (_parse(_end.text) != widget.value.endMinute) {
        _end.text = _format(widget.value.endMinute);
      }
    }
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  OrganizationChoice get _choice => (mode: widget.mode, options: widget.value);

  void _setOptions(NotificationOrganizationOptions options) =>
      widget.onChanged((mode: widget.mode, options: options));

  Widget _switch({
    required String id,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    String? hint,
  }) => StarBridgeSwitch.tile(
    controlKey: ValueKey('organization-$id-${widget.sourceRef}'),
    label: label,
    subtitle: hint,
    value: value,
    rowBuilder: widget.mainFleet
        ? (control) => OrganizationSettingsSurface(
            child: OrganizationSettingsFieldRow(
              title: label,
              description: hint ?? '',
              control: control,
            ),
          )
        : null,
    onChanged: widget.enabled ? onChanged : null,
  );

  Widget _time(String id, TextEditingController controller, bool start) =>
      SizedBox(
        width: 130,
        child: TextField(
          key: ValueKey('organization-quiet-$id-${widget.sourceRef}'),
          controller: controller,
          enabled: widget.enabled,
          decoration: InputDecoration(
            labelText: AppStrings.of(context)
                .text('settings.notification.organization.$id'),
            hintText: start ? '22:00' : '08:00',
          ),
          onChanged: (text) => _setOptions(
            start
                ? widget.value.copyWith(startMinute: _parse(text))
                : widget.value.copyWith(endMinute: _parse(text)),
          ),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) =>
        strings.text('settings.notification.organization.$key');
    String ft(String key) => t(widget.mainFleet ? 'fleet.$key' : key);
    final fleet = widget.official;
    final shown = organizationSwitches(_choice, fleet: fleet);
    final silent =
        organizationPreset(_choice, fleet: fleet) == OrganizationPreset.off;
    Widget item(OrganizationItem which, bool value) => _switch(
      id: which.name,
      label: t(which.name),
      value: value,
      onChanged: (on) => widget.onChanged(
        setOrganizationItem(_choice, which, on, fleet: fleet),
      ),
    );
    return Column(
      key: ValueKey('organization-options-${widget.sourceRef}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        item(OrganizationItem.chat, shown.chat),
        item(OrganizationItem.announcement, shown.announcement),
        if (!fleet) item(OrganizationItem.tasks, shown.tasks),
        // A silent source has nothing left for a schedule to quiet.
        if (!silent) ...[
          _switch(
            id: 'quiet',
            label: t('quiet'),
            value: widget.value.quietEnabled,
            onChanged: (on) =>
                _setOptions(widget.value.copyWith(quietEnabled: on)),
          ),
          if (widget.value.quietEnabled) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _time('start', _start, true),
                _time('end', _end, false),
                Text(ft('quietHint')),
              ],
            ),
          ],
          if (!widget.value.valid)
            Text(
              t('invalidTime'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
        if (widget.official) ...[
          const SizedBox(height: 8),
          // D7: the pair a rally answers to now (saved, backup on a clash,
          // or none), not the saved pair.
          Text(switch (RallyHotkeyScope.inUse(context)) {
            (state: 'unavailable', accept: _, decline: _, conflict: _) => ft(
              'rallyNoHotkey',
            ),
            final inUse? => formatRallyHotkeys(ft('rallyIndependent'), (
              accept: inUse.accept,
              decline: inUse.decline,
            )),
            null => formatRallyHotkeys(
              ft('rallyIndependent'),
              RallyHotkeyScope.of(context),
            ),
          }),
        ],
      ],
    );
  }
}

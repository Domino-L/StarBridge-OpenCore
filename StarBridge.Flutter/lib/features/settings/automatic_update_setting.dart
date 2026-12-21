import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'automatic_update_port.dart';
import 'v2/settings_layout.dart';

/// Replaceable presentation; persistence stays in the Host.
class AutomaticUpdateSetting extends StatefulWidget {
  const AutomaticUpdateSetting({required this.port, super.key});
  final AutomaticUpdatePort? port;
  @override
  State<AutomaticUpdateSetting> createState() => _AutomaticUpdateSettingState();
}

class _AutomaticUpdateSettingState extends State<AutomaticUpdateSetting> {
  bool _enabled = true, _busy = true, _failed = false, _loaded = false;
  int _revision = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AutomaticUpdateSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port) _load();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _failed = false;
      _loaded = false;
    });
    try {
      final value = await widget.port!.readEnabled();
      if (mounted && revision == _revision) {
        setState(() {
          _enabled = value;
          _loaded = true;
        });
      }
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _failed = true);
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  Future<void> _save(bool value) async {
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final saved = await widget.port!.setEnabled(value);
      if (mounted && revision == _revision) setState(() => _enabled = saved);
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _failed = true);
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final title = strings.text('updates.auto.title');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: title,
          hint: strings.text('updates.auto.description'),
          trailing: StarBridgeSwitch(
            controlKey: const Key('automatic-update-setting'),
            label: title,
            value: _enabled,
            onChanged: _busy || !_loaded ? null : _save,
          ),
        ),
        if (_failed)
          SettingsGroupNote(
            child: Row(
              children: [
                StarBridgeIcon(
                  StarBridgeIconSemantic.warning,
                  size: 16,
                  color: tokens.colors.warning,
                ),
                SizedBox(width: tokens.space.xs),
                Expanded(
                  child: Text(
                    strings.text('updates.auto.failed'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: _busy ? null : (_) => _load(),
                  child: Text(strings.text('updates.auto.retry')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../settings/v2/settings_layout.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'local_records_port.dart';

final class LocalRecordsSettingsControl extends StatefulWidget {
  const LocalRecordsSettingsControl({
    required this.port,
    required this.gameplayEnabled,
    super.key,
  });

  final LocalRecordsPort port;
  final bool? gameplayEnabled;

  @override
  State<LocalRecordsSettingsControl> createState() =>
      _LocalRecordsSettingsControlState();
}

class _LocalRecordsSettingsControlState
    extends State<LocalRecordsSettingsControl> {
  StreamSubscription<void>? _ownerChanges;
  LocalRecordsSettings? _settings;
  int _epoch = 0;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(LocalRecordsSettingsControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port) _bind();
  }

  void _bind() {
    unawaited(_ownerChanges?.cancel());
    _ownerChanges = widget.port.ownerChanges.listen((_) => _reload());
    _reload();
  }

  void _reload() {
    _epoch++;
    _settings = null;
    _run();
  }

  Future<void> _run([bool? enabled]) async {
    final port = widget.port;
    final generation = port.generation;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _failed = false;
    });
    LocalRecordsSettings? confirmed;
    try {
      confirmed = enabled == null
          ? await port.settings()
          : await port.setEnabled(enabled);
      if (enabled != null &&
          (confirmed.enabled != enabled || confirmed.confirmationRequired)) {
        confirmed = null;
      }
    } on Object {
      confirmed = null;
    }
    if (!mounted || _epoch != epoch || port.generation != generation) return;
    setState(() {
      _busy = false;
      _failed = confirmed == null;
      _settings = confirmed;
    });
  }

  @override
  void dispose() {
    unawaited(_ownerChanges?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String text(String key) => strings.text('localRecords.$key');
    final space = context.tokens.space;
    final settings = _settings;
    final theme = Theme.of(context);
    final colors = context.tokens.colors;
    // A v2 row of the 游戏时长 group: switch on the right, notices under it.
    final notices = <Widget>[
      if (settings?.confirmationRequired == true) ...[
        SizedBox(height: space.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                text('confirmationRequired'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.warning,
                ),
              ),
            ),
            SizedBox(width: space.sm),
            StarBridgeActionButton(
              controlKey: const Key('local-records-confirm-off'),
              kind: StarBridgeActionKind.secondary,
              onActivate: _busy ? null : (_) => _run(false),
              child: Text(text('confirmOff')),
            ),
          ],
        ),
      ],
      if ((widget.gameplayEnabled ?? settings?.gameplayConsent) == false) ...[
        SizedBox(height: space.xs),
        Text(text('dailyOff'), style: theme.textTheme.bodySmall),
      ],
      if (_failed) ...[
        SizedBox(height: space.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                text('saveError'),
                key: const Key('local-records-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.warning,
                ),
              ),
            ),
            SizedBox(width: space.sm),
            StarBridgeActionButton(
              controlKey: const Key('local-records-retry'),
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => _run(),
              child: Text(text('retry')),
            ),
          ],
        ),
      ],
    ];
    return SettingsRow(
      id: 'local-records-switch',
      title: text('switch'),
      hint: text('hint'),
      trailing: StarBridgeSwitch(
        controlKey: const Key('local-records-switch'),
        label: text('switch'),
        value: settings?.enabled ?? false,
        onChanged: settings == null || _busy ? null : _run,
      ),
      below: notices.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: notices,
            ),
    );
  }
}

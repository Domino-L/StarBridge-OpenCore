import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';

import 'flutter_installation_text.dart';
import 'help_support_waiting.dart';
import 'v2/settings_layout.dart';

class FlutterInstallationPanel extends StatefulWidget {
  const FlutterInstallationPanel({this.session, super.key});
  final BridgeClientSession? session;

  @override
  State<FlutterInstallationPanel> createState() =>
      _FlutterInstallationPanelState();
}

class _FlutterInstallationPanelState extends State<FlutterInstallationPanel> {
  Map<String, dynamic>? _plan;
  bool _busy = false;
  bool _confirming = false;
  String? _message;
  InteractionSource _waitSource = InteractionSource.programmatic;
  int _waitPhase = 0;
  String _waitLabel = 'checking';

  Future<void> _scan() async {
    if (_busy) return;
    setState(() {
      _waitSource = captureStarBridgeActivationSource()();
      _waitPhase++;
      _waitLabel = 'checking';
      _busy = true;
      _plan = null;
      _message = null;
    });
    try {
      final session = widget.session!;
      final response = await session.request(
        'diagnostics.flutterInstallation',
        payload: {'schemaVersion': 1},
      );
      final p = response.payload;
      if (p['schemaVersion'] != 1 ||
          p['ticket'] is! String ||
          p['directory'] is! String ||
          p['canUninstall'] is! bool ||
          p['canClean'] is! bool ||
          ![
            'portable',
            'installed',
            'other',
            'orphaned',
            'damaged',
            'unverified',
          ].contains(p['mode'])) {
        throw StateError('Invalid installation response');
      }
      if (mounted && session == widget.session) {
        setState(() => _plan = Map<String, dynamic>.from(p));
      }
    } on Object {
      if (mounted) setState(() => _message = 'failed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _execute(
    String action,
  ) => runStarBridgeActivation<void>(captureStarBridgeActivationSource()(), () async {
    if (_busy || _plan == null) return;
    final plan = _plan!;
    final session = widget.session;
    setState(() {
      _busy = true;
      _confirming = true;
    });
    try {
      final confirmed = await showStarBridgeDialog<bool>(
        context,
        builder: (context) => StarBridgeAlertDialog(
          title: flutterInstallationText(context, action),
          message:
              '${flutterInstallationText(context, '${action}Confirm')}\n\n${plan['directory']}',
          actions: [
            StarBridgeDialogAction.close(
              label: flutterInstallationText(context, 'cancel'),
              result: false,
              kind: StarBridgeActionKind.secondary,
              controlKey: const Key('installation-confirm-cancel'),
            ),
            StarBridgeDialogAction(
              label: flutterInstallationText(context, action),
              kind: StarBridgeActionKind.danger,
              controlKey: const Key('installation-confirm-execute'),
              onActivate: (source) => dismissStarBridgeDialog<bool>(
                context,
                source: source,
                result: true,
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || session != widget.session) return;
      setState(() {
        _waitSource = captureStarBridgeActivationSource()();
        _waitPhase++;
        _waitLabel = action == 'clean' ? 'cleaning' : 'uninstalling';
        _confirming = false;
        _plan = null;
        _message = null;
      });
      final response = await session!.request(
        'diagnostics.flutterInstallationExecute',
        payload: {
          'schemaVersion': 1,
          'ticket': plan['ticket'],
          'action': action,
        },
      );
      if (response.payload['schemaVersion'] != 1 ||
          response.payload['completed'] != true) {
        throw StateError('Unconfirmed');
      }
      if (mounted) {
        setState(() => _message = action == 'clean' ? 'cleaned' : 'started');
      }
    } on Object {
      if (mounted) {
        setState(() {
          _plan = null;
          _message = 'failed';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _confirming = false;
        });
      }
    }
  });

  @override
  void didUpdateWidget(FlutterInstallationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _plan = null;
      _message = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => flutterInstallationText(context, key);
    final tokens = context.tokens;
    final available =
        widget.session?.hostCapabilities.contains(
          'diagnostics.flutterInstallation',
        ) ??
        false;
    final strings = AppStrings.of(context);
    final plan = _plan;
    final enabled = available && !_busy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy && !_confirming)
          SettingsGroupNote(
            child: HelpSupportWaiting(
              key: ValueKey(('installation', _waitPhase)),
              label: t(_waitLabel),
              source: _waitSource,
            ),
          ),
        SettingsRow(
          id: 'flutter-installation-scan',
          title: strings.text('settings.v2.diagnostics.installation'),
          enabled: enabled,
          hint: !available
              ? t('unavailable')
              : _message != null
              ? t(_message!)
              : plan != null
              ? t(plan['mode'] as String)
              : t('scope'),
          hintColor: !available || _message == null
              ? null
              : _message == 'failed'
              ? tokens.colors.warning
              : tokens.colors.success,
          trailing: StarBridgeActionButton(
            controlKey: const Key('flutter-installation-scan'),
            semanticLabel: t('scan'),
            onActivate: enabled ? (_) => _scan() : null,
            child: Text(strings.text('settings.v2.diagnostics.scan')),
          ),
          below: !available || plan == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((plan['directory'] as String).isNotEmpty)
                      SelectableText(
                        plan['directory'] as String,
                        contextMenuBuilder: starBridgeTextContextMenu,
                      ),
                    if (plan['mode'] == 'portable') ...[
                      SizedBox(height: tokens.space.xs),
                      Text(
                        t('noRemnants'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (plan['canUninstall'] == true ||
                        plan['canClean'] == true)
                      Wrap(
                        spacing: tokens.space.sm,
                        runSpacing: tokens.space.sm,
                        children: [
                          if (_plan?['canUninstall'] == true)
                            StarBridgeActionButton(
                              kind: StarBridgeActionKind.secondary,
                              controlKey: const Key(
                                'flutter-installation-uninstall',
                              ),
                              onActivate:
                                  !_busy && _plan?['canUninstall'] == true
                                  ? (_) => _execute('uninstall')
                                  : null,
                              child: Text(t('uninstall')),
                            ),
                          if (_plan?['canClean'] == true)
                            StarBridgeActionButton(
                              kind: StarBridgeActionKind.secondary,
                              controlKey: const Key(
                                'flutter-installation-clean',
                              ),
                              onActivate: !_busy && _plan?['canClean'] == true
                                  ? (_) => _execute('clean')
                                  : null,
                              child: Text(t('clean')),
                            ),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

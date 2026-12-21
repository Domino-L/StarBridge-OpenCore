import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';

import 'application_support_models.dart';
import 'application_support_module.dart';
import 'diagnostics_maintenance_text.dart';
import 'flutter_installation_panel.dart';
import 'help_support_waiting.dart';
import 'image_cache_maintenance_controller.dart';
import 'v2/settings_layout.dart';

class DiagnosticsMaintenancePanel extends StatefulWidget {
  const DiagnosticsMaintenancePanel({
    required this.support,
    this.session,
    this.imageMaintenance,
    super.key,
  });
  final ApplicationSupportModule support;
  final BridgeClientSession? session;
  final ImageCacheMaintenanceController? imageMaintenance;
  @override
  State<DiagnosticsMaintenancePanel> createState() =>
      _DiagnosticsMaintenancePanelState();
}

class _DiagnosticsMaintenancePanelState
    extends State<DiagnosticsMaintenancePanel> {
  bool _busy = false;
  String? _result;
  bool _resultForFolder = false;
  bool _confirming = false;
  InteractionSource _waitSource = InteractionSource.programmatic;
  int _waitPhase = 0;
  String _waitLabel = 'clearing';
  bool get _operationBusy => _busy || widget.imageMaintenance?.busy == true;

  void _readCacheResult() {
    _resultForFolder = false;
    _result = widget.imageMaintenance?.result;
  }

  void _maintenanceChanged() {
    if (!mounted) return;
    setState(() {
      _waitLabel = 'clearing';
      // A pending controller clears its current receipt. Keep the previous
      // display result on its original row until a new receipt arrives.
      if (widget.imageMaintenance?.busy != true) _readCacheResult();
    });
  }

  @override
  void initState() {
    super.initState();
    widget.imageMaintenance?.addListener(_maintenanceChanged);
    _readCacheResult();
  }

  @override
  void didUpdateWidget(covariant DiagnosticsMaintenancePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageMaintenance != widget.imageMaintenance) {
      oldWidget.imageMaintenance?.removeListener(_maintenanceChanged);
      widget.imageMaintenance?.addListener(_maintenanceChanged);
      _waitLabel = 'clearing';
      _readCacheResult();
    }
  }

  @override
  void dispose() {
    widget.imageMaintenance?.removeListener(_maintenanceChanged);
    super.dispose();
  }

  Future<void> _run(String action) => runStarBridgeActivation<void>(
    captureStarBridgeActivationSource()(),
    () async {
      if (_operationBusy) return;
      setState(() {
        _busy = true;
        _confirming = action == 'clearImageCache';
        _waitSource = captureStarBridgeActivationSource()();
        _waitPhase++;
        if (!_confirming) _waitLabel = 'opening';
      });
      try {
        if (action == 'clearImageCache') {
          final confirmed = await showStarBridgeDialog<bool>(
            context,
            builder: (context) => StarBridgeAlertDialog(
              title: maintenanceText(context, 'clear'),
              message: maintenanceText(context, 'confirm'),
              actions: [
                StarBridgeDialogAction.close(
                  label: maintenanceText(context, 'cancel'),
                  result: false,
                  controlKey: const Key('maintenance-confirm-cancel'),
                ),
                StarBridgeDialogAction(
                  label: maintenanceText(context, 'clear'),
                  kind: StarBridgeActionKind.danger,
                  controlKey: const Key('maintenance-confirm-execute'),
                  onActivate: (source) => dismissStarBridgeDialog<bool>(
                    context,
                    source: source,
                    result: true,
                  ),
                ),
              ],
            ),
          );
          if (confirmed != true || !mounted) return;
          setState(() {
            _confirming = false;
            _waitSource = captureStarBridgeActivationSource()();
            _waitPhase++;
            _waitLabel = 'clearing';
          });
        }
        if (action == 'openDataDirectory') {
          if (await widget.support.openDataDirectory() !=
              ApplicationSupportActionResult.completed) {
            throw StateError('unavailable');
          }
        } else if (action == 'clearImageCache' &&
            widget.imageMaintenance != null) {
          await widget.imageMaintenance!.clear();
        } else {
          final response = await widget.session!.request(
            'diagnostics.$action',
            payload: {'schemaVersion': 1},
          );
          final p = response.payload;
          if (p.length != 2 ||
              p['schemaVersion'] != 1 ||
              (action == 'clearImageCache'
                  ? p['count'] is! int || (p['count'] as int) < 0
                  : p['opened'] != true)) {
            throw StateError('invalid');
          }
        }
        if (mounted) {
          setState(() {
            _result = action == 'clearImageCache' ? 'cleared' : 'opened';
            _resultForFolder = action == 'openDataDirectory';
          });
        }
      } on Object {
        if (mounted) {
          setState(() {
            _result = 'failed';
            _resultForFolder = action == 'openDataDirectory';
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
    },
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('settings.v2.diagnostics.$key');
    String copy(String key) => maintenanceText(context, key);
    final capabilities = widget.session?.hostCapabilities;
    final folder =
        capabilities?.contains('diagnostics.openDataDirectory') ?? false;
    final cache =
        capabilities?.contains('diagnostics.clearImageCache') ?? false;
    Widget row({required bool isFolder}) {
      final available = isFolder ? folder : cache;
      final id = isFolder
          ? 'maintenance-open-folder'
          : 'maintenance-clear-cache';
      final current = isFolder == (_waitLabel == 'opening');
      final result = isFolder == _resultForFolder ? _result : null;
      final waiting = current && _operationBusy && !_confirming;
      final enabled = available && !_operationBusy;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (waiting)
            SettingsGroupNote(
              child: HelpSupportWaiting(
                key: ValueKey(('maintenance', _waitPhase)),
                label: copy(_waitLabel),
                source: _waitSource,
              ),
            ),
          SettingsRow(
            id: id,
            title: t(isFolder ? 'folder' : 'cache'),
            enabled: enabled,
            hint: !available
                ? copy('unavailable')
                : result == null
                ? t(isFolder ? 'folderHint' : 'cacheHint')
                : waiting
                ? '${copy('previous')} · ${copy(result)}'
                : copy(result),
            hintKey: !available && (isFolder || folder)
                ? const Key('maintenance-unavailable-reason')
                : null,
            hintColor: !available || result == null || waiting
                ? null
                : result == 'failed'
                ? tokens.colors.warning
                : tokens.colors.success,
            trailing: StarBridgeActionButton(
              controlKey: Key(id),
              semanticLabel: copy(isFolder ? 'folder' : 'clear'),
              onActivate: enabled
                  ? (_) =>
                        _run(isFolder ? 'openDataDirectory' : 'clearImageCache')
                  : null,
              child: Text(t(isFolder ? 'open' : 'clear')),
            ),
          ),
        ],
      );
    }

    return SettingsGroup(
      title: t('maintenance'),
      footnote: '${copy('title')} · ${copy('scope')}',
      rows: [
        row(isFolder: true),
        row(isFolder: false),
        FlutterInstallationPanel(session: widget.session),
      ],
    );
  }
}

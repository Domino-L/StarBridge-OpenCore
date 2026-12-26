import 'package:flutter/material.dart';

import '../../app/diagnostics/frame_pace_recorder.dart';
import '../../app/localization/app_strings.dart';
import '../../app/presence/account_presence_scope.dart';
import '../../app/presence/manual_presence.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../game_log/contract_history_details.dart';
import '../game_log/contract_records.dart';

import 'application_support_module.dart';
import 'bridge_local_event_history.dart';
import 'diagnostics_check_row.dart';
import 'diagnostics_maintenance_panel.dart';
import 'frame_pace_panel.dart';
import 'image_cache_maintenance_controller.dart';
import 'local_event_clear.dart';
import 'local_event_export.dart';
import 'local_event_history.dart';
import 'local_event_history_dialog.dart';
import 'runtime_status_controller.dart';
import 'runtime_status_dialog.dart';
import 'settings_capability_catalog.dart';
import 'settings_entry_dialog.dart';
import 'v2/settings_layout.dart';

/// Owns the page's history reader, but borrows the application's Bridge session.
class DiagnosticsSettingsPage extends StatefulWidget {
  const DiagnosticsSettingsPage({
    required this.support,
    this.createRuntime,
    this.historyPort,
    this.session,
    this.imageMaintenance,
    this.contractRecordsPort,
    this.exportPort,
    this.clearPort,
    this.manualPresence,
    this.openScmRoute,
    super.key,
  });
  final ManualPresenceController? manualPresence;
  final VoidCallback? openScmRoute;
  final ApplicationSupportModule support;
  final RuntimeStatusController Function()? createRuntime;
  final LocalHistoryPort? historyPort;
  final BridgeClientSession? session;
  final ImageCacheMaintenanceController? imageMaintenance;
  final ContractRecordsPort? contractRecordsPort;

  /// Overrides for previews/tests; the Bridge ports are used when null.
  final LocalEventExportPort? exportPort;
  final LocalEventClearPort? clearPort;

  @override
  State<DiagnosticsSettingsPage> createState() =>
      _DiagnosticsSettingsPageState();
}

class _DiagnosticsSettingsPageState extends State<DiagnosticsSettingsPage> {
  late LocalHistoryController _history;
  LocalEventExportPort? _export;
  LocalEventClearPort? _clear;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  void _connect() {
    final session = widget.session;
    final available =
        session?.hostCapabilities.contains('diagnostics.localEvents') ?? false;
    _history = LocalHistoryController(
      widget.historyPort ??
          (session != null && available
              ? BridgeLocalEventHistory(session)
              : const LocalHistoryUnavailable()),
    );
    _export =
        widget.exportPort ??
        (session != null &&
                available &&
                session.hostCapabilities.contains(
                  'diagnostics.localEventsExport',
                )
            ? BridgeLocalEventExport(session)
            : null);
    _clear =
        widget.clearPort ??
        (session != null &&
                available &&
                session.hostCapabilities.contains(
                  'diagnostics.localEventsClear',
                )
            ? BridgeLocalEventClear(session)
            : null);
  }

  void _disconnect() {
    _history.dispose();
    _export?.cancel();
    _clear?.cancel();
  }

  @override
  void didUpdateWidget(DiagnosticsSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _disconnect();
      _connect();
    }
  }

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }

  Future<void> _showRuntime() async {
    final runtime = widget.createRuntime?.call();
    if (runtime == null) {
      return showSettingsCapabilityEntry(
        context,
        SettingsCapabilityCatalog.planned.singleWhere(
          (item) => item.id == 'runtime-status',
        ),
      );
    }
    try {
      await showRuntimeStatusDialog(context, runtime);
    } finally {
      runtime.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final manual = widget.manualPresence ??
        AccountPresenceScope.maybeOf(context)?.connection?.source.controller;
    if (manual == null) return _page(context, false);
    return ListenableBuilder(
      listenable: manual,
      builder: (context, _) => _page(context, manual.snapshot.networkTakeover),
    );
  }

  Widget _page(BuildContext context, bool networkTakeover) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('settings.v2.diagnostics.$key');
    return SettingsPageLayout(
      key: const Key('diagnostics-settings-page'),
      title: strings.text('settings.diagnostics'),
      description: t('description'),
      children: [
        SettingsGroup(
          title: t('runtime'),
          rows: [
            DiagnosticsCheckRow(module: widget.support),
            if (networkTakeover)
              SettingsRow(
                id: 'diagnostics-network-takeover',
                controlKey: const Key('diagnostics-network-takeover'),
                title: strings.text('networkTakeover.title'),
                hint: strings.text('networkTakeover.hint'),
                hintColor: context.tokens.colors.warning,
                trailing: widget.openScmRoute == null
                    ? null
                    : const SettingsChevron(),
                onActivate: widget.openScmRoute == null
                    ? null
                    : (_) => widget.openScmRoute!(),
              ),
            SettingsRow(
              id: 'settings-capability-runtime-status',
              controlKey: const Key('settings-capability-runtime-status'),
              title: t('details'),
              hint: t('detailsHint'),
              trailing: const SettingsChevron(),
              onActivate: (_) => _showRuntime(),
            ),
          ],
        ),
        SettingsGroupCard(
          key: const Key('diagnostics-log-recognition'),
          title: strings.text('help.topic.log'),
          child: ContractHistoryDetails(
            session: widget.session,
            port: widget.contractRecordsPort,
            builder: (records) => LocalEventHistoryDialog(
              contractRecords: records,
              key: ObjectKey(_history),
              controller: _history,
              exportPort: _export,
              clearPort: _clear,
              embedded: true,
              inGroup: true,
            ),
          ),
        ),
        DiagnosticsMaintenancePanel(
          support: widget.support,
          session: widget.session,
          imageMaintenance: widget.imageMaintenance,
        ),
        if (FramePaceScope.maybeOf(context) case final framePace?)
          SettingsGroupCard(
            title: t('performance'),
            child: FramePacePanel(recorder: framePace),
          ),
      ],
    );
  }
}

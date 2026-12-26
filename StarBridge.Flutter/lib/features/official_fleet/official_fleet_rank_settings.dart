import '../settings/organization_notification_leave_guard.dart';
import '../common/organization_member_management_shell.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_action_button.dart';

import 'package:flutter/material.dart';

import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_writer.dart';

class OfficialFleetRankSettings extends StatefulWidget {
  const OfficialFleetRankSettings({
    required this.port,
    required this.source,
    required this.initial,
    required this.onAuthorityRead,
    this.onWritePending,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final GovernanceRow initial;
  final Future<void> Function() onAuthorityRead;
  final ValueChanged<bool>? onWritePending;
  @override
  State<OfficialFleetRankSettings> createState() => _RankState();
}

class _RankState extends State<OfficialFleetRankSettings> {
  late GovernanceRow _page = widget.initial;
  late List<GovernanceRow> _draft = _rows();
  bool _readFailed = false;
  bool _dirty = false;
  late final VoidCallback _removeLeaveGuard;
  Future<bool> _confirmLeave() async {
    if (_writer.busy) return false;
    if (_writer.pending != null) return true;
    if (!_dirty) return true;
    if (!await confirmPermissionDiscard(context) || !mounted) return false;
    setState(() {
      _draft = _rows();
      _dirty = false;
    });
    return true;
  }

  @override
  void initState() {
    super.initState();
    _removeLeaveGuard = registerOrganizationNotificationLeaveGuard(
      _confirmLeave,
    );
    _writer.addListener(_reportPending);
  }

  void _reportPending() => widget.onWritePending?.call(_writer.pending != null);

  @override
  void didUpdateWidget(covariant OfficialFleetRankSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.initial, widget.initial) ||
        _writer.busy ||
        _writer.pending != null) {
      return;
    }
    // An unsaved edit waits for its save, unless saving has since been closed.
    if (!_dirty || !governanceAllowed(widget.initial['write'])) {
      _page = widget.initial;
      _draft = _rows();
      _dirty = false;
      _readFailed = false;
    }
  }

  late final FleetGovernanceWriter _writer = FleetGovernanceWriter(
    widget.port,
    widget.source,
    _reload,
  );
  Future<void> _reload() async {
    try {
      final page = await widget.port.read('readRankPolicy', widget.source);
      if (mounted) {
        setState(() {
          _page = page;
          _draft = _rows();
          _dirty = false;
          _readFailed = false;
        });
      }
    } on Object {
      if (mounted) setState(() => _readFailed = true);
    } finally {
      await widget.onAuthorityRead();
    }
  }

  List<GovernanceRow> _rows() => [
    for (final row in governanceRows(_page['rows'])) {...row},
  ]..sort((a, b) => (a['rankValue'] as int).compareTo(b['rankValue'] as int));
  @override
  void dispose() {
    _removeLeaveGuard();
    _writer.removeListener(_reportPending);
    widget.onWritePending?.call(false);
    _writer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _writer,
      fleetGovernanceActivityGate(widget.port),
    ]),
    builder: (context, _) {
      String t(String key) => fleetGovernanceText(context, key);
      final editable =
          governanceAllowed(_page['write']) &&
          widget.port.supports('writeRankPolicy') &&
          !_writer.busy &&
          _writer.pending == null &&
          !_writer.retired;
      final writable = editable && !_readFailed;
      final activities =
          _draft.length == 5 &&
          (fleetGovernanceActivityGate(widget.port)?.visible ?? true);
      final permissions = activities
          ? allEditableGovernancePermissions
          : governancePermissions;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((_page['write'] as Map)['reason'] == 'rankPolicyWritesDisabled')
            Text(t('closed')),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: [
                DataColumn(label: Text(t('rankColumn'))),
                for (final key in permissions) DataColumn(label: Text(t(key))),
              ],
              rows: [
                if (!activities)
                  DataRow(
                    key: const ValueKey('governance-rank-1'),
                    cells: [
                      const DataCell(Text('5★')),
                      DataCell(Text(t('fixed'))),
                      const DataCell(SizedBox.shrink()),
                      const DataCell(SizedBox.shrink()),
                    ],
                  ),
                for (final row in _draft.where(
                  (row) => activities || row['rankValue'] != 1,
                ))
                  DataRow(
                    cells: [
                      DataCell(Text('${6 - (row['rankValue'] as int)}★')),
                      for (final key in [
                        'announcements',
                        'rally',
                        'audit',
                        if (activities) ...['polls', 'events'],
                      ])
                        if (row['rankValue'] == 1 &&
                            key != 'polls' &&
                            key != 'events')
                          const DataCell(SizedBox.shrink())
                        else
                          DataCell(
                            StarBridgeCheckboxTile(
                              label:
                                  '${6 - (row['rankValue'] as int)}★ · ${t(key)}',
                              rowBuilder: (control) => control,
                              controlKey: ValueKey(
                                'rank-${row['rankValue']}-$key',
                              ),
                              value: row[key] as bool,
                              onChanged: writable
                                  ? (v) => setState(() {
                                      _dirty = true;
                                      row[key] = v;
                                    })
                                  : null,
                            ),
                          ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_writer.busy) const LinearProgressIndicator(),
          if (_writer.result case final result?) Text(t(result)),
          if (_readFailed) ...[
            Text(t('unavailable')),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.quiet,
              onActivate: _writer.busy ? null : (_) => _reload(),
              child: Text(t('refresh')),
            ),
          ],
          Wrap(
            spacing: 8,
            children: [
              StarBridgeActionButton(
                kind: StarBridgeActionKind.primary,
                controlKey: const Key('rank-save'),
                // D11: nothing changed, nothing to write (no empty policy
                // revision, no empty audit row); a pending retry still can.
                onActivate:
                    writable && _dirty ||
                        _writer.pending != null && !_writer.busy
                    ? (_) => _writer.submit('writeRankPolicy', {
                        'expectedPolicyRevision': _page['policyRevision'],
                        'rows': activities
                            ? _draft
                            : [
                                for (final row in _draft)
                                  if (row['rankValue'] != 1)
                                    {
                                      for (final field in [
                                        'rankValue',
                                        'announcements',
                                        'rally',
                                        'audit',
                                      ])
                                        field: row[field],
                                    },
                              ],
                      })
                    : null,
                child: Text(t(_writer.pending == null ? 'save' : 'retry')),
              ),
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: const Key('rank-discard'),
                onActivate: writable && _dirty
                    ? (_) => setState(() {
                        _dirty = false;
                        _draft = _rows();
                      })
                    : null,
                child: Text(t('discard')),
              ),
            ],
          ),
        ],
      );
    },
  );
}

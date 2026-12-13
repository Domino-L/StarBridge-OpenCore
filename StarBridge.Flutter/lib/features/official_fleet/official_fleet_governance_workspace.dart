import '../../design_system/interaction/starbridge_action_button.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../communities/communities_module.dart';
import '../communities/community_activity_permissions_editor.dart';
import '../common/organization_governance_port.dart';
import '../common/organization_governance_settings.dart';
import '../common/organization_settings_surface.dart';
import 'official_fleet_activity_section.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_rank_settings.dart';
import 'official_fleet_role_settings.dart';
import 'official_fleet_audit_settings.dart';

class OfficialFleetGovernanceWorkspace extends StatefulWidget {
  const OfficialFleetGovernanceWorkspace({
    required this.port,
    required this.source,
    required this.onAuthorityRead,
    required this.builder,
    super.key,
  });
  final OrganizationGovernancePort port;
  final String source;
  final ValueChanged<OrganizationGovernanceContext> onAuthorityRead;
  final Widget Function(
    List<OrganizationGovernancePane>,
    ValueChanged<OrganizationGovernanceContext>,
    ValueChanged<String>,
  )
  builder;
  @override
  State<OfficialFleetGovernanceWorkspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<OfficialFleetGovernanceWorkspace> {
  OrganizationGovernanceContext? _authority;
  GovernanceRow? _ranks;
  StreamSubscription<void>? _subscription;
  int _epoch = 0;

  /// A section holds an uncertain write: only its unmounting would lose it.
  bool _rankWritePending = false, _roleWritePending = false;
  bool get _writePending => _rankWritePending || _roleWritePending;

  /// What is on screen outlived a failed read, and has not been read since.
  bool _authorityStale = false;

  /// One more read once a held write settles. It may fail too: the sections
  /// stay, and the relay still refuses whatever is no longer allowed.
  void _writeSettled() {
    if (_writePending || !_authorityStale) return;
    _authorityStale = false;
    // Not from inside a section's own notification or disposal.
    scheduleMicrotask(() {
      if (mounted) unawaited(_refreshAuthority());
    });
  }

  OfficialFleetGovernanceManagementPort? get _port =>
      widget.port is OfficialFleetGovernanceManagementProvider
      ? (widget.port as OfficialFleetGovernanceManagementProvider).management
      : null;
  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _subscription = widget.port.invalidations.listen((_) {
      ++_epoch;
      if (mounted) {
        setState(() {
          _authority = null;
          _ranks = null;
          _ranksFailed = false;
        });
      }
    });
  }

  /// D4: the last rank read failed for a reason other than lost rights. A
  /// leader then keeps the section with the reason and a retry, instead of
  /// the section silently disappearing.
  bool _ranksFailed = false;

  @override
  void didUpdateWidget(covariant OfficialFleetGovernanceWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port || oldWidget.source != widget.source) {
      ++_epoch;
      unawaited(_subscription?.cancel());
      _authority = null;
      _ranks = null;
      _ranksFailed = false;
      _bind();
    }
  }

  void _accept(OrganizationGovernanceContext authority) {
    widget.onAuthorityRead(authority);
    setState(() => _authority = authority);
    unawaited(_readRanks());
  }

  Future<void> _readRanks() async {
    final port = _port;
    final epoch = ++_epoch;
    if (port == null || !port.supports('readRankPolicy')) return;
    if (_ranksFailed && mounted) setState(() => _ranksFailed = false);
    try {
      final page = await port.read('readRankPolicy', widget.source);
      if (mounted && epoch == _epoch) setState(() => _ranks = page);
    } on Object catch (error) {
      if (mounted && epoch == _epoch) {
        setState(() {
          if (_denied(error)) _ranks = null;
          _ranksFailed = _retryable(error) && _ranks == null;
        });
      }
    }
  }

  /// D4: only a read that may succeed later offers a retry. Lost rights, an
  /// old relay without the route (upgradeRequired) and programming errors
  /// keep the old behaviour: the section is hidden.
  bool _retryable(Object error) =>
      error is! Error &&
      !_denied(error) &&
      !(error is CommunityFailure && error.code == 'upgradeRequired');

  bool _denied(Object error) =>
      error is CommunityFailure && _deniedCode(error.code);

  static bool _deniedCode(String code) =>
      const {'notAllowed', 'identityUnavailable'}.contains(code);

  /// A confirmed loss of rights hides the sections. A failed read says nothing
  /// about them, so what was last read stays until a read answers: a section
  /// holds unsaved edits and unconfirmed writes that unmounting would lose.
  Future<void> _refreshAuthority() async {
    final epoch = _epoch;
    try {
      final authority = await widget.port.read(widget.source);
      if (mounted && epoch == _epoch) {
        _authorityStale = false;
        _accept(authority);
      }
    } on Object catch (error) {
      if (!mounted || epoch != _epoch) return;
      if (!_denied(error)) {
        _authorityStale = true;
        return;
      }
      setState(() {
        _authority = null;
        _ranks = null;
      });
    }
  }

  @override
  void dispose() {
    ++_epoch;
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _unavailable(String code) {
    ++_epoch;
    if (!_deniedCode(code)) {
      _authorityStale = true;
      return;
    }
    setState(() {
      _authority = null;
      _ranks = null;
    });
  }

  Widget _section(String id, Widget content) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OrganizationSettingsHeading(
        fleetGovernanceText(context, id),
        fleetGovernanceText(context, '${id}Help'),
      ),
      content,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final port = _port, authority = _authority, ranks = _ranks;
    final delegate =
        authority?.rootControls.any(
          (d) =>
              d.key == 'delegate' &&
              d.state == OrganizationDecisionState.allowed,
        ) ==
        true;
    final audit =
        authority?.capabilities.any(
          (d) =>
              d.key == 'audit.view' &&
              d.state == OrganizationDecisionState.allowed,
        ) ==
        true;
    final rankVisible =
        ranks != null &&
        (governanceAllowed(ranks['write']) ||
            (ranks['write'] as Map)['reason'] == 'rankPolicyWritesDisabled');
    // A new Host can be connected to an older relay. A successful ranks read
    // or the negotiated fourth capability confirms the management protocol.
    final relayConfirmed =
        ranks != null ||
        authority?.capabilities.any((d) => d.key == 'rally.manage') == true;
    final rolesVisible =
        relayConfirmed &&
        delegate &&
        (port?.supports('readMemberRoles') ?? false);
    final activity = port == null ? null : fleetGovernanceActivityGate(port);
    Widget buildPanes({required bool activityVisible}) => widget.builder(
      [
        if (port != null && rolesVisible)
          OrganizationGovernancePane(
            id: 'roles',
            retainState: true,
            group: 'teamGroup',
            icon: StandardIconSemantic.adminPanelSettings,
            builder: (_) => _section(
              'roles',
              OfficialFleetRoleSettings(
                key: ValueKey((port, widget.source, 'roles')),
                port: port,
                source: widget.source,
                viewerIsLeader: true,
                onAuthorityRead: _refreshAuthority,
                onWritePending: (pending) {
                  _roleWritePending = pending;
                  _writeSettled();
                },
              ),
            ),
          ),
        if (rolesVisible &&
            activity != null &&
            activityVisible &&
            activity.session.hostCapabilities.contains(
              activityPermissionRead,
            ) &&
            activity.session.hostCapabilities.contains(
              activityFleetPermissionsCapability,
            ))
          OrganizationGovernancePane(
            id: 'activityPermissions',
            group: 'teamGroup',
            icon: StandardIconSemantic.adminPanelSettings,
            builder: (_) {
              final target = officialFleetActivityTarget(widget.source);
              return _section(
                'activityPermissions',
                CommunityActivityPermissionsEditor(
                  key: ValueKey((activity.session, target)),
                  session: activity.session,
                  code: target.id,
                  scopeType: target.type,
                  canManage: true,
                ),
              );
            },
          ),
        if (port != null &&
            port.supports('readRankPolicy') &&
            !rankVisible &&
            _ranksFailed &&
            delegate)
          OrganizationGovernancePane(
            id: 'ranks',
            group: 'teamGroup',
            icon: StandardIconSemantic.adminPanelSettings,
            builder: (_) => _section(
              'ranks',
              Column(
                key: const Key('rank-read-failed'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(fleetGovernanceText(context, 'ranksUnavailable')),
                  const SizedBox(height: 8),
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.quiet,
                    controlKey: const Key('rank-reload'),
                    onActivate: (_) => unawaited(_readRanks()),
                    child: Text(fleetGovernanceText(context, 'reload')),
                  ),
                ],
              ),
            ),
          ),
        if (port != null && port.supports('readRankPolicy') && rankVisible)
          OrganizationGovernancePane(
            id: 'ranks',
            retainState: true,
            group: 'teamGroup',
            icon: StandardIconSemantic.adminPanelSettings,
            builder: (_) => _section(
              'ranks',
              OfficialFleetRankSettings(
                key: ValueKey((port, widget.source, 'ranks')),
                port: port,
                source: widget.source,
                initial: ranks,
                onAuthorityRead: _refreshAuthority,
                onWritePending: (pending) {
                  _rankWritePending = pending;
                  _writeSettled();
                },
              ),
            ),
          ),
        if (port != null &&
            relayConfirmed &&
            audit &&
            port.supports('readGovernanceAudit'))
          OrganizationGovernancePane(
            id: 'audit',
            retainState: true,
            group: 'teamGroup',
            icon: StandardIconSemantic.history,
            builder: (_) => _section(
              'audit',
              OfficialFleetAuditSettings(
                key: ValueKey((port, widget.source, 'audit')),
                port: port,
                source: widget.source,
                onAuthorityRead: _refreshAuthority,
              ),
            ),
          ),
      ],
      _accept,
      _unavailable,
    );
    if (activity == null) return buildPanes(activityVisible: false);
    return ListenableBuilder(
      listenable: activity,
      builder: (_, _) => buildPanes(activityVisible: activity.visible),
    );
  }
}

import '../common/organization_role_assign_dialog.dart';
import '../common/management_member_copy.dart';
import '../../design_system/styles/member_role_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_writer.dart';
import 'official_fleet_role_editor.dart';

bool fleetRoleGrantNeedsConfirmation(GovernanceRow grant, GovernanceRow role) =>
    grant['permissionVersion'] != role['permissionVersion'];

class OfficialFleetMemberRoleDialog extends StatefulWidget {
  const OfficialFleetMemberRoleDialog({
    required this.port,
    required this.source,
    required this.member,
    required this.roles,
    required this.onChanged,
    required this.onAuthorityRead,
    this.onReadFailed,
    this.onRoleRead,
    this.writer,
    this.revokeOnly = false,
    this.readBinding,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final GovernanceRow member;
  final List<GovernanceRow> roles;
  final Future<void> Function(GovernanceRow) onChanged;
  final Future<void> Function() onAuthorityRead;
  final VoidCallback? onReadFailed;

  /// A role reread after a conflict; null when it no longer exists.
  final void Function(Object? roleKey, GovernanceRow? role)? onRoleRead;

  final bool revokeOnly;
  final Future<GovernanceRow> Function(String)? readBinding;

  /// Outlives this dialog when given, with any unconfirmed write it holds.
  final FleetGovernanceWriter? writer;
  @override
  State<OfficialFleetMemberRoleDialog> createState() => _MemberState();
}

class _MemberState extends State<OfficialFleetMemberRoleDialog> {
  GovernanceRow? _page;
  String? _selected, _error;
  final _add = <String>{};
  final _drop = <(Object?, Object?, Object?)>{};
  (Object?, Object?, Object?) _grant(GovernanceRow g) =>
      (g['roleKey'], g['grantId'], g['version']);
  Set<String> get _selectedRoles => {
    ..._add,
    for (final g in _active)
      if (!_drop.contains(_grant(g))) g['roleKey'] as String,
  };

  void _choose(Set<String> next) {
    final previous = _selectedRoles;
    _add
      ..clear()
      ..addAll(next.difference(_current));
    for (final g in _active) {
      final key = g['roleKey'];
      if (previous.contains(key) == next.contains(key)) continue;
      if (next.contains(key)) {
        _drop.remove(_grant(g));
      } else {
        _drop.add(_grant(g));
      }
    }
  }

  // A replacement grant, even for the same role, requires a new uncheck.
  void _rebase() {
    _add.removeAll(_current);
    _drop.retainAll(_active.map(_grant));
  }

  bool _saving = false;
  List<GovernanceRow> get _active => _page == null
      ? []
      : governanceRows(_page!['grants'])
            .where((g) => g['revoked'] == false && !_deleted(g))
            .toList();
  Set<String> get _current => {for (final g in _active) g['roleKey'] as String};
  bool _loading = true;
  late final List<GovernanceRow> _roles = [...widget.roles];
  late final FleetGovernanceWriter _writer =
      widget.writer ??
      FleetGovernanceWriter(widget.port, widget.source, _afterWrite);

  Future<void> _afterWrite() async {
    try {
      await _reload();
      if (_writer.result == 'conflict') await _rereadSelectedRole();
    } finally {
      await widget.onAuthorityRead();
    }
  }

  @override
  void initState() {
    super.initState();
    _writer.onChanged = _afterWrite;
    _reload();
  }

  Future<void> _reload() async {
    try {
      final ref = widget.member['memberRef'] as String;
      final page =
          await (widget.readBinding?.call(ref) ??
              widget.port.read('readMemberRoles', widget.source, {
                'targetRef': ref,
              }));
      if (page['targetRef'] != widget.member['memberRef']) {
        throw const FormatException();
      }
      if (mounted) {
        setState(() {
          if (_page != null &&
              _page!['membershipEpoch'] != page['membershipEpoch']) {
            _add.clear();
            _drop.clear();
          }
          _page = page;
          _rebase();
          _error = null;
        });
      }
      await widget.onChanged(page);
    } on Object {
      widget.onReadFailed?.call();
      if (mounted) {
        setState(() {
          _page = null;
          _error = 'unavailable';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The role list was read when the page opened; a conflict can mean it moved.
  Future<void> _rereadSelectedRole() async {
    final key = _selected;
    if (key == null) return;
    GovernanceRow? fresh;
    try {
      final page = await readFleetRoleTemplatePage(
        widget.port,
        widget.source,
        key,
      );
      fresh = governanceRows(page['roles'])
          .where((r) => r['roleKey'] == key)
          .firstOrNull;
    } on FormatException {
      fresh = null;
    } on Object {
      return; // Nothing learned. The next try is refused again, never misapplied.
    }
    if (!mounted) return;
    setState(() {
      final at = _roles.indexWhere((r) => r['roleKey'] == key);
      if (at >= 0) {
        if (fresh == null) {
          _roles.removeAt(at);
        } else {
          _roles[at] = fresh;
        }
      }
      if (fresh == null || fresh['enabled'] != true) _selected = null;
    });
    widget.onRoleRead?.call(key, fresh);
  }

  Future<void> _assign() async {
    final page = _page;
    final role = _roles.where((r) => r['roleKey'] == _selected).firstOrNull;
    if (page == null || role == null) return;
    final fields = fleetAssignmentFields(
      page,
      role,
      widget.member['memberRef'] as String,
    );
    if (fields != null) await _submit('assignRole', fields);
  }

  @override
  void dispose() {
    if (widget.writer == null) _writer.dispose();
    super.dispose();
  }

  Future<void> _submit(String command, GovernanceRow fields) async {
    await _writer.submit(command, fields);
    if (mounted && _writer.pending != null) {
      await _reload();
      await widget.onAuthorityRead();
    }
  }

  Future<void> _save({bool retry = false}) async {
    if (_saving || _writer.busy || _writer.retired) return;
    setState(() => _saving = true);
    try {
      if (retry) {
        await _submit('', {});
        return;
      }
      if (_page == null) return;
      final epoch = _page!['membershipEpoch'];
      final additions = {..._add};
      final removals = _active.where((g) => _drop.contains(_grant(g))).toList();
      bool valid() =>
          mounted &&
          !_writer.retired &&
          _page != null &&
          _page!['membershipEpoch'] == epoch;
      bool ok() =>
          valid() && const {'accepted', 'duplicate'}.contains(_writer.result);
      for (final key in additions) {
        if (!valid() || !widget.port.supports('assignRole')) return;
        if (!_add.contains(key) || _current.contains(key)) continue;
        _selected = key;
        await _assign();
        if (!ok()) return;
      }
      for (final original in removals) {
        if (!valid() || !widget.port.supports('revokeRole')) return;
        final grant = _active
            .where(
              (g) =>
                  _drop.contains(_grant(g)) &&
                  _grant(g) == _grant(original) &&
                  g['roleKey'] == original['roleKey'],
            )
            .firstOrNull;
        if (grant == null) continue;
        _selected = grant['roleKey'] as String;
        await _submit('revokeRole', fleetRevocationFields(_page!, grant));
        if (!ok()) return;
      }
      _add.clear();
      _drop.clear();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _writer,
    builder: (context, _) {
      String t(String k) => fleetGovernanceText(context, k);
      String copy(String k) => managementText(context, k);
      final busy = _saving || _writer.busy;
      final locked =
          busy || _loading || _writer.pending != null || _writer.retired;
      final initial = _current;
      final options = <OrganizationRoleOption>[];
      for (final key in {
        ...initial,
        if (!widget.revokeOnly)
          for (final role in _roles)
            if (role['enabled'] == true) role['roleKey'] as String,
      }) {
        final role = _roles.where((r) => r['roleKey'] == key).firstOrNull;
        final active = initial.contains(key);
        final grants = _active.where((g) => g['roleKey'] == key);
        final dropping = grants.where((g) => _drop.contains(_grant(g))).length;
        final stale = _active.any((g) => g['roleKey'] == key && _stale(g));
        options.add(
          OrganizationRoleOption(
            key,
            _roleName(key),
            role == null
                ? null
                : memberRoleColor(
                    fleetRoleColorValue(role) ?? '',
                    fallback: context.tokens.colors.textSecondary,
                  ),
            partialDrop: dropping > 0 && dropping < grants.length
                ? '$dropping/${grants.length}'
                : null,
            note: stale ? t('roleNeedsConfirmation') : null,
            reason: !widget.port.supports(active ? 'revokeRole' : 'assignRole')
                ? copy('denied')
                : !active &&
                      (role == null || fleetAssignablePermissions(role).isEmpty)
                ? copy('noPermission')
                : null,
          ),
        );
      }
      final selected = _selectedRoles;
      final changed = options.any(
        (o) =>
            o.reason == null &&
            (o.partialDrop != null ||
                selected.contains(o.id) != initial.contains(o.id)),
      );
      return PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: Text(widget.member['callsign'] as String? ?? t('member')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  if (!_writer.retired) ...[
                    Text(t('additive')),
                    if (_loading || busy) const LinearProgressIndicator(),
                    if (_error != null) Text(t(_error!)),
                    if (_error != null)
                      StarBridgeActionButton(
                        onActivate: locked ? null : (_) => _reload(),
                        child: Text(t('reload')),
                      ),
                    if (_page != null)
                      OrganizationRoleAssignDialog(
                        multiple: true,
                        revokeOnly: widget.revokeOnly,
                        options: options,
                        initial: initial,
                        selected: selected,
                        onChanged: locked
                            ? null
                            : (v) => setState(() => _choose(v)),
                      ),
                    if (_writer.pending != null) Text(copy('pending')),
                    if (changed &&
                        !busy &&
                        _writer.result != null &&
                        _writer.pending == null)
                      Text(
                        copy(
                          _writer.result == 'conflict'
                              ? 'replayed'
                              : 'incomplete',
                        ),
                      ),
                  ],
                  if (_writer.result case final result?) Text(t(result)),
                ],
              ),
            ),
          ),
          actions: [
            StarBridgeActionButton(
              onActivate: busy ? null : (_) => Navigator.of(context).pop(),
              child: Text(t('discard')),
            ),
            if (_writer.pending != null)
              StarBridgeActionButton(
                onActivate: busy || _loading ? null : (_) => _save(retry: true),
                child: Text(t('retry')),
              )
            else if (!_writer.retired)
              StarBridgeActionButton(
                controlKey: const Key('member-role-assign'),
                onActivate: !locked && changed ? (_) => _save() : null,
                child: Text(t('save')),
              ),
          ],
        ),
      );
    },
  );

  /// A grant bound to a deleted role already gives nothing, so it isn't shown.
  bool _deleted(GovernanceRow grant) => _roles.any(
    (r) => r['roleKey'] == grant['roleKey'] && r['enabled'] != true,
  );

  bool _stale(GovernanceRow grant) => _roles.any(
    (role) =>
        role['roleKey'] == grant['roleKey'] &&
        fleetRoleGrantNeedsConfirmation(grant, role),
  );

  String _roleName(Object? key) {
    final role = _roles.where((r) => r['roleKey'] == key).firstOrNull;
    return role == null
        ? fleetGovernanceText(context, 'unnamed')
        : fleetRoleName(context, role);
  }
}

GovernanceRow? fleetAssignmentFields(
  GovernanceRow page,
  GovernanceRow role,
  String ref,
) {
  final permissions = fleetAssignablePermissions(role)
      .map(
        (p) => {
          'capability': p['capability'],
          'canUse': true,
          'canDelegate': false,
        },
      )
      .toList();
  if (permissions.isEmpty) return null;
  return {
    'expectedPolicyRevision': page['policyRevision'],
    'targetRef': ref,
    'expectedTargetMembershipEpoch': page['membershipEpoch'],
    'roleKey': role['roleKey'],
    'expectedRolePermissionVersion': role['permissionVersion'],
    'parts': [
      {
        'grantId': governanceOperationId(),
        'ceiling': permissions,
        'rootActivationId': page['rootActivationId'],
        'expectedRootVersion': page['rootActivationVersion'],
      },
    ],
  };
}

Iterable<GovernanceRow> fleetAssignablePermissions(GovernanceRow role) =>
    governanceRows(role['permissions']).where(
      (p) =>
          p['canUse'] == true &&
          allEditableGovernancePermissions.contains(p['capability']),
    );

GovernanceRow fleetRevocationFields(GovernanceRow page, GovernanceRow grant) =>
    {
      'expectedPolicyRevision': page['policyRevision'],
      'grantId': grant['grantId'],
      'expectedGrantVersion': grant['version'],
    };

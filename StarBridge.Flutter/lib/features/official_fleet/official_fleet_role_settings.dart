import '../../design_system/interaction/starbridge_action_button.dart';

import '../../design_system/components/starbridge_avatar.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/embedded_avatar.dart';
import '../../shared/remote_image.dart';

import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_writer.dart';
import 'official_fleet_role_editor.dart';
import 'official_fleet_member_role_dialog.dart';
import '../../design_system/interaction/panel_dialog_scope.dart';

class OfficialFleetRoleSettings extends StatefulWidget {
  const OfficialFleetRoleSettings({
    required this.port,
    required this.source,
    required this.viewerIsLeader,
    required this.onAuthorityRead,
    this.onWritePending,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final bool viewerIsLeader;
  final Future<void> Function() onAuthorityRead;
  final ValueChanged<bool>? onWritePending;
  @override
  State<OfficialFleetRoleSettings> createState() => _RolesState();
}

class _RolesState extends State<OfficialFleetRoleSettings> {
  GovernanceRow? _templates, _directory;
  final _roles = <GovernanceRow>[], _members = <GovernanceRow>[];
  final _observed = <Object?, GovernanceRow>{};
  final _reading = <Object?>{};
  bool _loading = false;
  String? _error;
  int _memberPage = 1, _templatePage = 0;
  Object? _selectedKey;
  bool _editing = false;
  var _editorKey = GlobalKey<OfficialFleetRoleEditorState>();

  /// One per thing being edited, kept past its dialog: closing on an unconfirmed
  /// write must not forget it, or the same edit would go out as a new operation.
  final _writers = <Object, FleetGovernanceWriter>{};

  FleetGovernanceWriter _writerFor(Object key) {
    final existing = _writers[key];
    if (existing != null && !existing.retired) return existing;
    existing?.dispose();
    return _writers[key] = FleetGovernanceWriter(
      widget.port,
      widget.source,
      widget.onAuthorityRead,
    )..addListener(_reportPending);
  }

  void _reportPending() => widget.onWritePending?.call(
    _writers.values.any((writer) => writer.pending != null),
  );

  /// Only an unconfirmed write has a reason to outlive its dialog.
  void _release(Object key) {
    if (_writers[key]?.pending != null) return;
    _writers.remove(key)?.dispose();
  }

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    widget.onWritePending?.call(false);
    for (final writer in _writers.values) {
      writer.dispose();
    }
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Exactly two reads, no roles/member fan-out on entry.
      await _readTemplates();
      await _readMembers();
    } on Object {
      _readFailed();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// A refused read can mean rights were revoked: the section decides again.
  void _readFailed() {
    if (!mounted) {
      return;
    }
    setState(() => _error = 'unavailable');
    unawaited(widget.onAuthorityRead());
  }

  Future<void> _readTemplates({bool next = false}) async {
    final page = await widget.port.read('readRoleTemplates', widget.source, {
      'include': ['policyV2'],
      if (next) 'pageRef': _templates!['nextPageRef'],
    });
    if (mounted) {
      setState(() {
        final pendingRoles = _roles.where(_hasPendingRole).toList();
        if (!next) _roles.clear();
        for (final role in governanceRows(page['roles'])) {
          final index = _roles.indexWhere(
            (row) => row['roleKey'] == role['roleKey'],
          );
          if (index < 0) {
            _roles.add(role);
          } else {
            _roles[index] = role;
          }
        }
        for (final role in pendingRoles) {
          if (!_roles.any((r) => r['roleKey'] == role['roleKey'])) {
            _roles.add(role);
          }
        }
        _templates = page;
        _templatePage = next ? _templatePage + 1 : 1;
      });
    }
  }

  Future<void> _refreshShownTemplates() async {
    final pages = _templatePage;
    await _readTemplates();
    for (
      var page = 1;
      mounted && page < pages && _templates?['nextPageRef'] != null;
      page++
    ) {
      await _readTemplates(next: true);
    }
  }

  bool _hasPendingRole(GovernanceRow role) =>
      _writers[('role', role['roleKey'])]?.pending != null;

  /// A member appeared on two directory pages: some other member may have been
  /// skipped, so counts stay "confirmed so far" until a fresh first-page read.
  bool _directoryShifted = false;

  Future<void> _readMembers({bool next = false}) async {
    final number = next ? _memberPage + 1 : 1;
    final page = await widget.port.read('getMembers', widget.source, {
      'search': '',
      'filter': 'all',
      'pageNumber': number,
      'pageSize': 25,
    });
    if (mounted) {
      setState(() {
        if (!next) {
          _members.clear();
          _observed.clear();
          _directoryShifted = false;
        }
        // Pages carry no snapshot id: if the directory moved between reads a
        // member can show up twice (and another can be skipped). Merge by
        // memberRef and stop calling the listing complete (review P4 R1 P1).
        final seen = {for (final m in _members) m['memberRef']};
        for (final member in governanceRows(page['members'])) {
          if (seen.add(member['memberRef'])) {
            _members.add(member);
          } else {
            _directoryShifted = true;
          }
        }
        _directory = page;
        _memberPage = number;
      });
    }
  }

  Future<void> _more(Future<void> Function() read) async {
    setState(() => _loading = true);
    try {
      await read();
    } on Object {
      _readFailed();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _fixed(GovernanceRow member) =>
      member['officialRankValue'] == 1 ||
      widget.viewerIsLeader && member['isSelf'] == true;
  Future<void> _observe(
    GovernanceRow member, {
    bool reportFailure = true,
  }) async {
    final ref = member['memberRef'];
    if (_reading.length >= 3 || _reading.contains(ref)) return;
    setState(() => _reading.add(ref));
    try {
      final page = await widget.port.read('readMemberRoles', widget.source, {
        'targetRef': ref,
      });
      if (page['targetRef'] != ref) throw const FormatException();
      if (mounted) setState(() => _observed[ref] = page);
    } on Object {
      if (mounted) setState(() => _observed.remove(ref));
      if (reportFailure) {
        _readFailed();
      } else if (mounted) {
        setState(() => _error = 'unavailable');
      }
    } finally {
      if (mounted) setState(() => _reading.remove(ref));
    }
  }

  Future<void> _edit(GovernanceRow? role) async {
    if (_loading || _reading.isNotEmpty) return;
    if (!await (_editorKey.currentState?.confirmLeave() ??
            Future.value(true)) ||
        !mounted) {
      return;
    }
    _release(('role', _selectedKey));
    setState(() {
      _selectedKey = role?['roleKey'];
      _editing = true;
      _editorKey = GlobalKey<OfficialFleetRoleEditorState>();
    });
  }

  void _closeEditor(bool changed) {
    final key = ('role', _selectedKey);
    _release(key);
    setState(() => _editing = false);
    if ((changed || _templates?['nextPageRef'] != null) && !_loading) {
      // Opening the editor rereads templates and retires the list cursor.
      unawaited(_more(_refreshShownTemplates));
    }
  }

  Future<void> _selectRole(GovernanceRow role) async {
    if (role['roleKey'] == _selectedKey && !_editing) return;
    if (!await (_editorKey.currentState?.confirmLeave() ??
            Future.value(true)) ||
        !mounted) {
      return;
    }
    if (_editing) _closeEditor(false);
    setState(() => _selectedKey = role['roleKey']);
  }

  Future<void> _memberEditor(GovernanceRow member) async {
    if (member['officialFleetRoleEditable'] == false) return;
    final key = ('member', member['memberRef']);
    await showDialog<void>(
      context: context,
      useRootNavigator: PanelDialogScope.allowsRoot(context),
      barrierDismissible: false,
      builder: (_) => OfficialFleetMemberRoleDialog(
        port: widget.port,
        source: widget.source,
        member: member,
        roles: _roles,
        writer: _writerFor(key),
        onAuthorityRead: widget.onAuthorityRead,
        onReadFailed: () {
          if (mounted) setState(() => _observed.remove(member['memberRef']));
        },
        onChanged: (page) async {
          if (mounted) setState(() => _observed[member['memberRef']] = page);
        },
        onRoleRead: _roleRead,
      ),
    );
    if (mounted) _release(key);
  }

  void _roleRead(Object? roleKey, GovernanceRow? role) {
    if (!mounted) {
      return;
    }
    setState(() {
      final at = _roles.indexWhere((r) => r['roleKey'] == roleKey);
      if (at < 0) return;
      if (role == null) {
        _roles.removeAt(at);
      } else {
        _roles[at] = role;
      }
    });
  }

  Iterable<GovernanceRow> _grants(GovernanceRow member) {
    final observation = _observed[member['memberRef']];
    return observation == null
        ? const []
        : governanceRows(observation['grants'])
              .where((g) => g['revoked'] == false);
  }

  bool _completeAt(Object? revision) {
    final totalPages = _directory?['totalPages'];
    return revision is int &&
        !_directoryShifted &&
        totalPages is int &&
        totalPages <= _memberPage &&
        _members.every(
          (member) =>
              _fixed(member) ||
              _observed[member['memberRef']]?['policyRevision'] == revision,
        );
  }

  bool _hasRole(
    GovernanceRow member,
    GovernanceRow role, {
    bool current = false,
  }) => _grants(member).any(
    (grant) =>
        grant['roleKey'] == role['roleKey'] &&
        (!current || !fleetRoleGrantNeedsConfirmation(grant, role)),
  );

  FleetRoleImpact? _impact(GovernanceRow role, Object? revision) {
    if (!_completeAt(revision)) return null;
    final members = _members.where(
      (member) => !_fixed(member) && _hasRole(member, role, current: true),
    );
    return (
      members: members.map(_memberName).toList(),
      permissions: members.isEmpty ? <String>{} : _permissions(role).toSet(),
    );
  }

  Iterable<String> _permissions(GovernanceRow role) =>
      governanceRows(role['permissions'])
          .where((p) => p['canUse'] == true && p['capability'] is String)
          .map((p) => p['capability'] as String);

  String _count(GovernanceRow role) {
    final count = _members
        .where(
          (member) => !_fixed(member) && _hasRole(member, role, current: true),
        )
        .length;
    final key = _completeAt(_templates?['revision'])
        ? 'roleMembersCount'
        : count == 0
        ? 'roleMembersUnknown'
        : 'roleMembersPartial';
    return _t(key).replaceAll('{count}', '$count');
  }

  String _t(String key) => fleetGovernanceText(context, key);

  String _memberName(GovernanceRow member) =>
      member['callsign'] as String? ?? _t('member');

  String? _current(GovernanceRow member) {
    if (_fixed(member)) return _t('fixed');
    if (!_observed.containsKey(member['memberRef'])) return null;
    final names = <String>{};
    for (final grant in _grants(member)) {
      final role = _roles
          .where((r) => r['roleKey'] == grant['roleKey'])
          .firstOrNull;
      if (role == null) {
        names.add(_t('unnamed'));
      } else if (role['enabled'] == true) {
        final name = fleetRoleName(context, role);
        names.add(
          fleetRoleGrantNeedsConfirmation(grant, role)
              ? '$name · ${_t('roleNeedsConfirmation')}'
              : name,
        );
      }
    }
    return names.isEmpty ? _t('none') : names.join(', ');
  }

  Future<void> _readLoadedMembers() async {
    if (_loading || _reading.isNotEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      for (final member in List<GovernanceRow>.of(_members)) {
        if (!mounted) {
          return;
        }
        if (!_fixed(member) &&
            _observed[member['memberRef']]?['policyRevision'] !=
                _templates?['revision']) {
          await _observe(member, reportFailure: false);
          if (_error != null) {
            if (mounted) unawaited(widget.onAuthorityRead());
            return;
          }
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _memberRow(GovernanceRow member) {
    final presence =
        member['identityState'] == 'starBridge' &&
            member['starBridgeConnected'] == true
        ? member['presence']
        : null;
    final summary = [
      ?_current(member),
      if (member['officialFleetRoleEditable'] == false)
        _t('roleEdit.${member['officialFleetRoleEditReason']}'),
      if (member['officialRankValue'] case final int rank
          when rank >= 1 && rank <= 5)
        '${6 - rank}★',
      if (presence case 'online' || 'away' || 'inGame') _t('roleOnline'),
      if (presence case 'offline' || 'invisible') _t('roleOffline'),
    ];
    final mayManage =
        widget.port.supports('assignRole') ||
        widget.port.supports('revokeRole');
    final stale = _grants(member).any(
      (grant) => _roles.any(
        (role) =>
            role['roleKey'] == grant['roleKey'] &&
            role['enabled'] == true &&
            fleetRoleGrantNeedsConfirmation(grant, role),
      ),
    );
    final avatar = switch (member) {
      {'identityState': 'restricted'} => null,
      {'avatarImageData': final String image} when image.isNotEmpty =>
        EmbeddedAvatar(source: image, fallback: const SizedBox.shrink()),
      {'avatarUrl': final String url} when url.isNotEmpty => RemoteImage(
        url,
        kind: RemoteImageResourceKind.avatar,
        followRedirects: false,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
      _ => null,
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: avatar == null
          ? null
          // D791: the app's rounded-square avatar frame.
          : StarBridgeAvatar(
              size: 32,
              image: SizedBox.square(dimension: 32, child: avatar),
            ),
      title: Text(_memberName(member)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary.isNotEmpty)
            Wrap(spacing: 8, children: summary.map(Text.new).toList()),
          if (!_fixed(member) || member['officialFleetRoleEditable'] == false)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!_fixed(member))
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate:
                        _loading ||
                            _reading.length >= 3 ||
                            _reading.contains(member['memberRef'])
                        ? null
                        : (_) => _observe(member),
                    child: Text(_t('read')),
                  ),
                if (mayManage)
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate:
                        _loading ||
                            _editing ||
                            _reading.isNotEmpty ||
                            member['officialFleetRoleEditable'] == false
                        ? null
                        : (_) => _memberEditor(member),
                    child: Text(_t('assign')),
                  ),
                if (widget.port.supports('revokeRole') &&
                    !stale &&
                    _grants(member).any(
                      (grant) => !_roles.any(
                        (role) =>
                            role['roleKey'] == grant['roleKey'] &&
                            role['enabled'] != true,
                      ),
                    ))
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate:
                        _loading ||
                            _editing ||
                            _reading.isNotEmpty ||
                            member['officialFleetRoleEditable'] == false
                        ? null
                        : (_) => _memberEditor(member),
                    child: Text(_t('revoke')),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _memberSection(GovernanceRow? role) {
    final assigned = role == null
        ? const <GovernanceRow>[]
        : _members
              .where((member) => !_fixed(member) && _hasRole(member, role))
              .toList();
    return FleetRoleSection(_t('members'), [
      if (_members.any(
        (member) =>
            !_fixed(member) &&
            _observed[member['memberRef']]?['policyRevision'] !=
                _templates?['revision'],
      ))
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: _loading || _editing || _reading.isNotEmpty
                ? null
                : (_) => _readLoadedMembers(),
            child: Text(_t('roleReadMembers')),
          ),
        ),
      for (final member in assigned) _memberRow(member),
      if (role != null && _members.length > assigned.length)
        Text(
          _t('roleOtherMembers'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
      for (final member in _members)
        if (!assigned.contains(member)) _memberRow(member),
      if ((_directory?['totalPages'] as int? ?? 1) > _memberPage)
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          onActivate: _loading || _editing || _reading.isNotEmpty
              ? null
              : (_) => _more(() => _readMembers(next: true)),
          child: Text(_t('load')),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final roles = _roles
        .where((role) => role['enabled'] == true || _hasPendingRole(role))
        .toList();
    final role =
        roles.where((role) => role['roleKey'] == _selectedKey).firstOrNull ??
        (_editing ? null : roles.firstOrNull);
    final memberSection = _memberSection(role);
    final list = FleetRoleSection(_t('templates'), [
      if (_templates != null && widget.port.supports('manageRoleTemplates'))
        Align(
          alignment: Alignment.centerLeft,
          child: StarBridgeActionButton(
            kind: StarBridgeActionKind.primary,
            onActivate: _loading || _editing || _reading.isNotEmpty
                ? null
                : (_) => _edit(null),
            child: Text(_t('create')),
          ),
        ),
      for (final entry in roles)
        ListTile(
          key: ValueKey(('fleet-role-row', entry['roleKey'])),
          leading: FleetRoleSwatch(fleetRoleColorValue(entry)),
          title: Text(fleetRoleName(context, entry)),
          subtitle: Text(_count(entry)),
          selected: identical(entry, role),
          onTap: () => _selectRole(entry),
        ),
      if (_templates?['nextPageRef'] != null)
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          onActivate: _loading || _editing
              ? null
              : (_) => _more(() => _readTemplates(next: true)),
          child: Text(_t('load')),
        ),
    ], key: const Key('fleet-role-list'));
    final detail = Column(
      key: const Key('fleet-role-detail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (_editing && _templates != null)
          OfficialFleetRoleEditor(
            key: _editorKey,
            port: widget.port,
            source: widget.source,
            page: _templates!,
            role: role,
            writer: _writerFor(('role', _selectedKey)),
            onChanged: widget.onAuthorityRead,
            onClose: _closeEditor,
            members: memberSection,
            readImpact: _impact,
          )
        else ...[
          if (role != null) ...[
            FleetRoleSection(_t('roleDisplay'), [
              Row(
                children: [
                  FleetRoleSwatch(fleetRoleColorValue(role)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(fleetRoleName(context, role))),
                  if (widget.port.supports('updateRolePermissions') ||
                      widget.port.supports('manageRoleTemplates'))
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: _loading || _editing || _reading.isNotEmpty
                          ? null
                          : (_) => _edit(role),
                      child: Text(_t('edit')),
                    ),
                ],
              ),
            ]),
            FleetRoleSection(_t('rolePermissions'), [
              Text(
                _permissions(role)
                    .where(allEditableGovernancePermissions.contains)
                    .map(_t)
                    .join(', '),
              ),
            ]),
          ],
          memberSection,
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(_t('additive')),
        if (_loading) const LinearProgressIndicator(),
        if (_error case final error?) ...[
          Text(_t(error)),
          Align(
            alignment: Alignment.centerLeft,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: _loading || _editing ? null : (_) => _open(),
              child: Text(_t('reload')),
            ),
          ),
        ],
        LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < 720
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [list, detail],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    SizedBox(width: 230, child: list),
                    Expanded(child: detail),
                  ],
                ),
        ),
      ],
    );
  }
}

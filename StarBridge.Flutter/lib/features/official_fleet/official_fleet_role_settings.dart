import '../../design_system/interaction/starbridge_action_button.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/styles/member_role_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/management_member_copy.dart';
import '../common/management_member_row.dart';
import '../common/management_member_table.dart';
import '../common/organization_member_row.dart';
import 'official_fleet_management_directory.dart';
import 'official_fleet_member_batch.dart';
import '../common/member_filters.dart';
import 'official_fleet_members_models.dart';
import 'official_fleet_members_port.dart';
import 'official_fleet_member_views.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_writer.dart';
import 'official_fleet_role_editor.dart';
import 'official_fleet_member_role_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_scope.dart';

class OfficialFleetRoleSettings extends StatefulWidget {
  const OfficialFleetRoleSettings({
    required this.port,
    required this.source,
    this.summary,
    required this.onAuthorityRead,
    this.onWritePending,
    this.showMembers,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final OfficialFleetMembersSummaryPort? summary;
  final bool? showMembers;
  final Future<void> Function() onAuthorityRead;
  final ValueChanged<bool>? onWritePending;
  @override
  State<OfficialFleetRoleSettings> createState() => _RolesState();
}

class _RolesState extends State<OfficialFleetRoleSettings> {
  GovernanceRow? _templates;
  final _roles = <GovernanceRow>[];
  late final directory = FleetManagementDirectory(
    widget.summary,
    widget.port,
    widget.source,
    widget.onAuthorityRead,
  );
  bool _started = false;
  void _start() {
    if (widget.showMembers != true) directory.visibility(false);
    if (widget.showMembers == true && !_started) {
      _started = true;
      directory.needsPage = false;
      directory.visible = true;
      unawaited(directory.load());
    } else {
      directory.pump();
    }
  }

  // The existing role editor consumes a versioned impact preview after
  // leaving the ordinary page. Never keep the full-roster task for this.
  final _previews = <(Object?, Object?, Object?), FleetRoleImpact>{};
  final _partialCounts = <(Object?, Object?), int>{};
  @override
  void didUpdateWidget(OfficialFleetRoleSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showMembers != widget.showMembers) {
      _previews.clear();
      _partialCounts.clear();
      if (oldWidget.showMembers == true &&
          !directory.local &&
          directory.available) {
        final revision = _templates?['revision'];
        for (final role in _roles) {
          final key = role['roleKey'], version = role['permissionVersion'];
          final preview = _impact(role, revision);
          if (preview != null) _previews[(key, version, revision)] = preview;
          _partialCounts[(key, version)] = directory.observed.keys
              .where((ref) => _current(ref, role))
              .length;
        }
      }
    }
    _start();
  }

  bool _loading = false;
  String? _error;
  int _templatePage = 0;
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
    directory.describe = _facts;
    _start();
    _open();
  }

  @override
  void dispose() {
    directory.dispose();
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
      await _readTemplates();
      final cursors = <Object?>{};
      while (mounted && _templates?['nextPageRef'] != null) {
        if (!cursors.add(_templates!['nextPageRef'])) {
          throw const FormatException();
        }
        await _readTemplates(next: true);
      }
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
        _projections = Expando();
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

  Future<void> _edit(GovernanceRow? role) async {
    if (_loading) return;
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

  Future<void> _memberEditor(GovernanceRow member, bool revoke) async {
    if (!mounted ||
        !directory.members.any((m) => m.memberRef == member['memberRef'])) {
      return;
    }
    final epoch = directory.generation;
    final ref = member['memberRef'] as String;
    if (member['officialFleetRoleEditable'] == false) return;
    final key = ('member', member['memberRef']);
    await showOwnedDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OfficialFleetMemberRoleDialog(
        port: widget.port,
        source: widget.source,
        member: member,
        revokeOnly: revoke,
        readBinding: directory.readBinding,
        roles: _roles,
        writer: _writerFor(key),
        onAuthorityRead: widget.onAuthorityRead,
        onReadFailed: () {
          if (mounted && epoch == directory.generation) {
            setState(() {
              directory.observed.remove(ref);
              directory.errors.add(ref);
            });
          }
        },
        onChanged: (page) async {
          if (mounted && epoch == directory.generation) {
            setState(() {
              directory.errors.remove(ref);
              directory.observed[ref] = page;
              if (directory.local) directory.project();
            });
          }
        },
        onRoleRead: _roleRead,
      ),
    );
    if (mounted) {
      _release(key);
      setState(() {});
    }
  }

  void _roleRead(Object? roleKey, GovernanceRow? role) {
    if (!mounted) {
      return;
    }
    setState(() {
      _projections = Expando();
      final at = _roles.indexWhere((r) => r['roleKey'] == roleKey);
      if (at < 0) return;
      if (role == null) {
        _roles.removeAt(at);
      } else {
        _roles[at] = role;
      }
    });
  }

  Iterable<GovernanceRow> _grants(String ref) {
    final row = directory.observed[ref];
    return row == null
        ? const []
        : governanceRows(row['grants']).where((g) => g['revoked'] == false);
  }

  bool _current(String ref, GovernanceRow role) => _grants(ref).any(
    (g) =>
        g['roleKey'] == role['roleKey'] &&
        !fleetRoleGrantNeedsConfirmation(g, role),
  );
  FleetRoleImpact? _impact(GovernanceRow role, Object? revision) {
    if (directory.members.isEmpty &&
        directory.available &&
        widget.showMembers == false) {
      return _previews[(role['roleKey'], role['permissionVersion'], revision)];
    }
    final members = directory.members;
    if (revision is! int ||
        directory.search.isNotEmpty ||
        directory.pages != 1 ||
        directory.page != 1 ||
        directory.total != members.length ||
        directory.observed.length != members.length ||
        members.any(
          (m) => directory.observed[m.memberRef]?['policyRevision'] != revision,
        )) {
      return null;
    }
    final names = [
      for (final m in members)
        if (_current(m.memberRef, role)) _identity(context, m).name,
    ];
    return (
      members: names,
      permissions: names.isEmpty ? <String>{} : _permissions(role).toSet(),
    );
  }

  OrganizationMemberIdentity _identity(
    BuildContext context,
    OfficialFleetMember m,
  ) =>
      officialFleetMemberEntry(context, m, sourceRef: widget.source).identity
          as OrganizationMemberIdentity;
  Iterable<String> _permissions(GovernanceRow role) =>
      governanceRows(role['permissions'])
          .where((p) => p['canUse'] == true && p['capability'] is String)
          .map((p) => p['capability'] as String);

  String _t(String key) => fleetGovernanceText(context, key);
  String _count(GovernanceRow role) {
    final impact = _impact(role, _templates?['revision']);
    final count =
        impact?.members.length ??
        (directory.available
            ? _partialCounts[(role['roleKey'], role['permissionVersion'])]
            : null) ??
        directory.observed.keys.where((ref) => _current(ref, role)).length;
    return _t(
      impact != null
          ? 'roleMembersCount'
          : count == 0
          ? 'roleMembersUnknown'
          : 'roleMembersPartial',
    ).replaceAll('{count}', '$count');
  }

  // A role reply changes one person's projection. Keep the rest reusable
  // while sorting or filtering the roster. Weak keys follow page lifetime.
  var _projections = Expando<(GovernanceRow?, MemberFacts)>();
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _projections = Expando();
  }

  MemberFacts _facts(OfficialFleetMember m) {
    final row = directory.observed[m.memberRef];
    final cached = _projections[m];
    if (cached != null && identical(cached.$1, row)) return cached.$2;
    final value = _describe(m);
    _projections[m] = (row, value);
    return value;
  }

  MemberFacts _describe(OfficialFleetMember m) {
    final ref = m.memberRef;
    final linked =
        m.identityState == OfficialFleetMemberIdentityState.starBridge;
    return MemberFacts(
      ref,
      m.identityState == OfficialFleetMemberIdentityState.callsignModerated
          ? _identity(context, m).name
          : m.callsign,
      rank: m.officialRankName ?? '',
      connected: m.starBridgeConnected == false
          ? false
          : linked
          ? m.starBridgeConnected
          : null,
      online: const {
        OfficialFleetMemberPresence.online,
        OfficialFleetMemberPresence.away,
        OfficialFleetMemberPresence.inGame,
      }.contains(m.publicPresence),
      days:
          m.publicPresence == OfficialFleetMemberPresence.offline &&
              m.presence == OfficialFleetMemberPresence.offline &&
              !m.sharingPaused &&
              !m.runtimeExpired
          ? m.lastOnlineDays
          : null,
      roles: directory.observed.containsKey(ref)
          ? {
              for (final role in _roles)
                if (role['enabled'] == true &&
                    _grants(ref).any((g) => g['roleKey'] == role['roleKey']))
                  role['roleKey'] as String: fleetRoleName(context, role),
            }
          : null,
    );
  }

  ManagementMember _member(BuildContext context, OfficialFleetMember m) {
    final ref = m.memberRef;
    final identity = _identity(context, m);
    String t(String k) => managementText(context, k);
    final labels = <String, MemberBadge>{};
    for (final grant in _grants(ref)) {
      final role = _roles
          .where((r) => r['roleKey'] == grant['roleKey'])
          .firstOrNull;
      if (role != null && role['enabled'] != true) continue;
      final stale =
          role != null && fleetRoleGrantNeedsConfirmation(grant, role);
      final name = role == null ? _t('unnamed') : fleetRoleName(context, role);
      labels[grant['roleKey'] as String] = (
        label: stale ? '$name · ${_t('roleNeedsConfirmation')}' : name,
        color: role == null
            ? null
            : memberRoleColor(
                fleetRoleColorValue(role) ?? '',
                fallback: context.tokens.colors.textSecondary,
              ),
      );
    }
    final status = directory.errors.contains(ref)
        ? t('failed')
        : !directory.observed.containsKey(ref)
        ? t('loading')
        : null;
    final rejection = m.officialFleetRoleEditable == false
        ? _t('roleEdit.${m.officialFleetRoleEditReason}')
        : null;
    final pending = _writers[('member', ref)]?.pending;
    final online = const {
      OfficialFleetMemberPresence.online,
      OfficialFleetMemberPresence.inGame,
      OfficialFleetMemberPresence.away,
    }.contains(m.publicPresence);
    return ManagementMember(
      ref: ref,
      identity: identity,
      rank: m.officialRankName ?? '',
      roles: labels.values.toList(),
      status: status,
      connected:
          m.starBridgeConnected == true &&
          m.identityState == OfficialFleetMemberIdentityState.starBridge,
      online: online,
      days:
          m.publicPresence == OfficialFleetMemberPresence.offline &&
              !m.sharingPaused &&
              !m.runtimeExpired &&
              m.presence != OfficialFleetMemberPresence.invisible
          ? m.lastOnlineDays
          : null,
      actions: [
        for (final revoke in [false, true])
          managementAction(
            context,
            revoke ? 'revoke' : 'assign',
            rejection ??
                (pending != null
                    ? null
                    : status ??
                          (!widget.port.supports(
                                revoke ? 'revokeRole' : 'assignRole',
                              )
                              ? t('denied')
                              : revoke && labels.isEmpty
                              ? t('noGrant')
                              : null)),
            () => _memberEditor({
              'memberRef': ref,
              'callsign': identity.name,
              'officialFleetRoleEditable': m.officialFleetRoleEditable,
            }, revoke),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final roles = _roles
        .where((role) => role['enabled'] == true || _hasPendingRole(role))
        .toList();
    final role =
        roles.where((role) => role['roleKey'] == _selectedKey).firstOrNull ??
        (_editing ? null : roles.firstOrNull);

    final list = FleetRoleSection(_t('templates'), [
      if (_templates != null && widget.port.supports('manageRoleTemplates'))
        Align(
          alignment: Alignment.centerLeft,
          child: StarBridgeActionButton(
            kind: StarBridgeActionKind.primary,
            onActivate: _loading || _editing ? null : (_) => _edit(null),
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
                      onActivate: _loading || _editing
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
        ],
      ],
    );
    final status = <Widget>[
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
    ];
    final editor = LayoutBuilder(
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
    );
    final members = widget.showMembers;
    if (members == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [...status, editor],
      );
    }
    return IndexedStack(
      index: members ? 0 : 1,
      sizing: StackFit.expand,
      children: [
        TickerMode(
          enabled: members,
          child: _error != null
              ? StarBridgePageState.failed(
                  body: _t('roleReadFailed'),
                  actionLabel: _t('reload'),
                  onAction: (_) => _open(),
                )
              : _loading
              ? const StarBridgePageState.loading()
              : ManagementMemberTable(
                  directory: directory,
                  namespace: 'fleet-management',
                  fleet: true,
                  row: _member,
                  batchPlan: (people, revoke) => fleetBatchPlan(
                    context,
                    directory,
                    people,
                    revoke,
                    _roles,
                    (ref) => _writerFor(('member', ref)),
                    (ref) => _release(('member', ref)),
                    (ref) => _writers[('member', ref)]?.pending != null,
                    _roleRead,
                  ),
                ),
        ),
        TickerMode(
          enabled: !members,
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [...status, editor],
            ),
          ),
        ),
      ],
    );
  }
}

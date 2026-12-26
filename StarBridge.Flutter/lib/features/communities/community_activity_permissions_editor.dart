import '../settings/organization_notification_leave_guard.dart';
import '../common/organization_member_management_shell.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../common/organization_activity_strings.dart';
import '../common/organization_activity_copy.dart';
import '../common/organization_activity_reader.dart';
import 'community_roles_copy.dart';
import 'community_roles_port.dart';
import 'community_workspace_copy.dart';

const communityActivityPermissionsRead = 'communities.readActivityPermissions';
const communityActivityPermissionsSave = 'communities.saveActivityPermissions';
const communityFixedActivityRoles = {
  'fleet_commander',
  'fleet_deputy_commander',
};

String communityActivityPermissionError(String code) => switch (code) {
  'ACTIVITY_PERMISSIONS_CONFLICT' ||
  'ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT' => 'conflict',
  'AMBIGUOUS' => 'ambiguous',
  'ACTIVITY_ROLE_NOT_EDITABLE' => 'disabledRole',
  'ACTIVITY_WRITE_RESULT_UNKNOWN' => 'unknownWrite',
  'communities.notAllowed' || 'activities.scopeRequired' => 'notAllowed',
  'activities.upgradeRequired' => 'upgrade',
  _ => 'unavailable',
};

final class CommunityActivityPermissionSnapshot {
  CommunityActivityPermissionSnapshot(Map<String, Object?> body)
    : revision = body['revision'] as String,
      fingerprint = body['fingerprint'] as String,
      roleKeys = (body['roleKeys'] as List).cast<String>().toSet(),
      editableRoles = (body['editableRoleKeys'] as List).cast<String>().toSet(),
      editableMembers = (body['editableMemberIds'] as List)
          .cast<String>()
          .toSet(),
      members = [
        for (final row
            in (body['editableMembers'] as List? ?? const []).whereType<Map>())
          (
            id: (row['memberId'] ?? row['activityMemberRef']) as String?,
            name: row['displayName'] as String?,
          ),
      ],
      nextOffset = body['nextMemberOffset'] as int?,
      overrides = {
        for (final row in body['memberOverrides'] as List)
          ((row as Map)['memberId'] ?? row['activityMemberRef']) as String:
              row['allowed'] as bool,
      };

  final String revision, fingerprint;
  final Set<String> roleKeys, editableRoles, editableMembers;
  final Map<String, bool> overrides;
  final List<({String? id, String? name})> members;
  final int? nextOffset;

  Map<String, Object?> update(Set<String> roles, [Map<String, bool>? edits]) =>
      {
        'expectedRevision': revision,
        'expectedFingerprint': fingerprint,
        'roleKeys': roles.where(editableRoles.contains).toList(),
        'memberOverrides': [
          for (final entry in (edits ?? overrides).entries)
            if (editableMembers.contains(entry.key))
              {'memberId': entry.key, 'allowed': entry.value},
        ],
      };
}

class CommunityActivityPermissionsEditor extends StatefulWidget {
  const CommunityActivityPermissionsEditor({
    required this.session,
    required this.code,
    required this.canManage,
    this.roles = const [],
    this.scopeType = 'COMMUNITY',
    this.confirmManager,
    super.key,
  });
  final BridgeClientSession session;
  final String code;
  final String scopeType;
  final List<CommunityRole> roles;
  final bool canManage;
  final Future<bool> Function()? confirmManager;

  @override
  State<CommunityActivityPermissionsEditor> createState() => _EditorState();
}

class _EditorState extends State<CommunityActivityPermissionsEditor> {
  OrganizationActivityScope? _scope;
  late final void Function() _removeGeneration;
  late final StreamSubscription<BridgeEnvelope> _accountEvents;
  CommunityActivityPermissionSnapshot? _snapshot;
  Set<String> _roles = {};
  Map<String, bool> _overrides = {};
  int _offset = 0;
  final _previous = <int>[];
  bool _showPersonal = false;
  String? _error;
  bool _busy = false, _saving = false, _dirty = false;
  bool _authorized = false, _knownManager = false, _retired = false;
  bool get _fleet => widget.scopeType == 'OFFICIAL_FLEET';

  bool _matchesCode(Object? code) {
    if (!_fleet) return code == widget.code;
    // The bridge verifies the fleet code. The scope ID is the numeric ID.
    return code is String && code.isNotEmpty;
  }

  late final VoidCallback _removeLeaveGuard;
  Future<bool> _confirmLeave() async {
    if (_retired) return true;
    if (_busy && _saving) return false;
    if (!_dirty) return true;
    if (!await confirmPermissionDiscard(context) || !mounted) return false;
    setState(() {
      _roles = {...?_snapshot?.roleKeys};
      _overrides = {...?_snapshot?.overrides};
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
    _removeGeneration = widget.session.observeGenerationChanges(
      (_, _) => _retire(),
    );
    _accountEvents = widget.session.events
        .where(
          (event) =>
              event.name == 'account.changed' ||
              event.name == 'bootstrap.invalidated' ||
              event.name == activityConnectionEvent,
        )
        .listen((event) {
          if (event.name != activityConnectionEvent) {
            _retire();
          } else if (mounted && !_retired) {
            _scope?.close();
            _scope = null;
            _snapshot = null;
            _busy = false;
            unawaited(_load());
          }
        });
    unawaited(_load());
  }

  void _retire() {
    _scope?.close();
    _scope = null;
    _retired = true;
    if (mounted) setState(() {});
  }

  Future<void> _load() => _run(saving: false);

  Future<void> _run({required bool saving}) async {
    if (_busy || _retired) return;
    setState(() {
      _busy = true;
      _saving = saving;
      _error = null;
    });
    if (!saving) {
      _scope?.close();
      _scope = OrganizationActivityScope(widget.session, (
        type: widget.scopeType,
        id: widget.code,
      ));
    }
    final scope = _scope!;
    final desired = _snapshot?.update(_roles, _overrides);
    bool current() => mounted && !_retired && identical(_scope, scope);
    try {
      if (!saving) {
        if (!widget.session.hostCapabilities.contains(
          communityActivityPermissionsRead,
        )) {
          throw const BridgeClientException('activities.upgradeRequired');
        }
        await scope.open();
        if (_fleet && _snapshot == null) {
          // The main read attaches the Host module when settings opens first.
          await scope.request(activityReadMethod);
        }
      }
      final body = saving
          ? await scope.request(communityActivityPermissionsSave, {
              if (!_fleet) 'memberOffset': _offset,
              'activityPermissions': desired!,
            })
          : await scope.request(communityActivityPermissionsRead, {
              if (!_fleet) 'memberOffset': _offset,
            });
      if (!current()) return;
      _apply(body);
    } on Object catch (error) {
      if (!current()) return;
      final code = activityError(error);
      if (saving &&
          const {
            'ACTIVITY_PERMISSIONS_CONFLICT',
            'ACTIVITY_FLEET_PERMISSIONS_REVISION_CONFLICT',
            'AMBIGUOUS',
            'ACTIVITY_WRITE_RESULT_UNKNOWN',
          }.contains(code)) {
        Map? readback = error is BridgeRemoteException
            ? error.activityDetails['activityPermissions'] as Map?
            : null;
        if (readback == null) {
          try {
            readback = await scope.request(communityActivityPermissionsRead, {
              if (!_fleet) 'memberOffset': _offset,
            });
          } on Object {
            // The editor keeps the write error when authoritative readback fails.
          }
        }
        if (!current()) return;
        if (readback != null && _matchesCode(readback['code'])) {
          final next = CommunityActivityPermissionSnapshot(
            readback.cast<String, Object?>(),
          );
          final expectedRoles = (desired?['roleKeys'] as List?)?.toSet();
          final matches =
              expectedRoles != null &&
              expectedRoles.length ==
                  next.roleKeys.where(next.editableRoles.contains).length &&
              expectedRoles.every(next.roleKeys.contains) &&
              _overrides.length == next.overrides.length &&
              _overrides.entries.every(
                (entry) => next.overrides[entry.key] == entry.value,
              );
          _apply(readback.cast<String, Object?>());
          if (code != 'ACTIVITY_WRITE_RESULT_UNKNOWN' || !matches) {
            setState(() => _error = communityActivityPermissionError(code));
          }
          return;
        }
      }
      // Review P2-2: an unsupported scope sends nothing more. Only what is
      // known locally decides whether "coming soon" shows; the member page
      // read behind confirmManager is skipped.
      final unsupported = !_fleet && isActivityScopeUnsupported(code);
      final knownManager =
          !unsupported && !saving && !_authorized && !widget.canManage
          ? await widget.confirmManager?.call() == true
          : _knownManager;
      if (!current()) return;
      setState(() {
        _knownManager = knownManager;
        _error = unsupported ? 'soon' : communityActivityPermissionError(code);
        _snapshot = null;
        _dirty = false;
      });
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _apply(Map<String, Object?> body) {
    if (!_matchesCode(body['code'])) throw const FormatException();
    final next = CommunityActivityPermissionSnapshot(body);
    setState(() {
      _authorized = true;
      _snapshot = next;
      _roles = {...next.roleKeys};
      _overrides = {...next.overrides};
      _dirty = false;
    });
  }

  void _page(int offset) {
    _offset = offset;
    unawaited(_load());
  }

  @override
  void dispose() {
    _removeLeaveGuard();
    _removeGeneration();
    unawaited(_accountEvents.cancel());
    _scope?.close();
    super.dispose();
  }

  Widget _individual(
    CommunityActivityPermissionSnapshot row,
    int index,
    String? id,
    String? name,
  ) {
    final confirmed =
        id != null &&
        row.editableMembers.contains(id) &&
        row.members.where((member) => member.id == id).length == 1 &&
        name != null &&
        name.trim().isNotEmpty &&
        // The wire placeholder uses the default member label.
        name != activityString(null, 'activity.common.member') &&
        row.members.where((member) => member.name == name).length == 1;
    return ListTile(
      key: ValueKey('community-activity-person:$_offset:$index'),
      title: Text(
        confirmed
            ? name
            : activityStringOf(context, 'activity.permissions.unknownMember'),
      ),
      trailing: SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: 'allow',
            label: Text(
              activityStringOf(context, 'activity.permissions.allow'),
            ),
          ),
          ButtonSegment(
            value: 'deny',
            label: Text(activityStringOf(context, 'activity.permissions.deny')),
          ),
          ButtonSegment(
            value: 'role',
            label: Text(activityStringOf(context, 'activity.permissions.role')),
          ),
        ],
        selected: {
          switch (_overrides[id]) {
            true => 'allow',
            false => 'deny',
            null => 'role',
          },
        },
        onSelectionChanged: _busy || !confirmed
            ? null
            : (set) => setState(() {
                final value = set.single;
                if (value == 'role') {
                  _overrides.remove(id);
                } else {
                  _overrides[id] = value == 'allow';
                }
                _dirty = true;
              }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_retired || !(_authorized || widget.canManage || _knownManager)) {
      return const SizedBox.shrink();
    }
    final row = _snapshot;
    String t(String key) => activityText(context, key);
    final editableRows = _fleet
        ? [
            for (var rank = 1; rank <= 6; rank++)
              (
                key: '$rank',
                name: t('fleetActivityRank').replaceAll('{rank}', '$rank'),
                enabled: true,
              ),
          ]
        : [
            for (final role in widget.roles)
              if (!role.system &&
                  !communityFixedActivityRoles.contains(role.key))
                (key: role.key, name: role.name, enabled: role.enabled),
          ];
    final children = <Widget>[
      if (_busy) ...[
        const LinearProgressIndicator(),
        ListTile(
          title: Text(t(_saving ? 'savingPermissions' : 'readingPermissions')),
        ),
      ],
      if (_error case final error?)
        ListTile(
          title: Text(
            error == 'notAllowed'
                ? workspaceText(context, 'notAllowed')
                : t(error),
          ),
          subtitle: switch (error) {
            'upgrade' => Text(t('upgradeHelp')),
            'soon' => Text(t('soonNote')),
            _ => null,
          },
        ),
      if (row != null) ...[
        if (!_fleet)
          for (final role in widget.roles.where(
            (role) => communityFixedActivityRoles.contains(role.key),
          ))
            ListTile(title: Text(role.name), trailing: Text(t('fixed'))),
        for (final role in editableRows)
          CheckboxListTile(
            key: ValueKey('community-activity-role:${role.key}'),
            title: Text(role.name),
            subtitle: _fleet
                ? null
                : Text(t(role.enabled ? 'activityPermission' : 'enableRole')),
            value: role.enabled && _roles.contains(role.key),
            onChanged:
                _busy || !role.enabled || !row.editableRoles.contains(role.key)
                ? null
                : (value) => setState(() {
                    value! ? _roles.add(role.key) : _roles.remove(role.key);
                    _dirty = true;
                  }),
          ),
        if (_fleet && row.editableRoles.isEmpty)
          ListTile(title: Text(t('fleetActivityPermissionsReadOnly'))),
        if (!_fleet)
          ListTile(
            key: const Key('community-activity-new-individual'),
            title: Text(
              activityStringOf(context, 'activity.permissions.addOverride'),
            ),
            onTap: _busy
                ? null
                : () => setState(() => _showPersonal = !_showPersonal),
          ),
        if (!_fleet && _showPersonal) ...[
          for (final (index, member) in row.members.indexed)
            _individual(row, index, member.id, member.name),
          OverflowBar(
            children: [
              if (_previous.isNotEmpty)
                TextButton(
                  onPressed: _busy || _dirty
                      ? null
                      : () => _page(_previous.removeLast()),
                  child: Text(
                    activityStringOf(context, 'activity.permissions.previous'),
                  ),
                ),
              if (row.nextOffset case final next?)
                TextButton(
                  onPressed: _busy || _dirty
                      ? null
                      : () {
                          _previous.add(_offset);
                          _page(next);
                        },
                  child: Text(
                    activityStringOf(context, 'activity.permissions.next'),
                  ),
                ),
            ],
          ),
        ],
      ],
      if (_error != 'upgrade' && _error != 'notAllowed' && _error != 'soon')
        OverflowBar(
          alignment: MainAxisAlignment.end,
          children: [
            StarBridgeActionButton(
              controlKey: const Key('community-activity-permissions-refresh'),
              kind: StarBridgeActionKind.quiet,
              onActivate: _busy ? null : (_) => _load(),
              child: Text(t('refresh')),
            ),
            if (row != null && (!_fleet || row.editableRoles.isNotEmpty))
              StarBridgeActionButton(
                controlKey: const Key('community-activity-permissions-save'),
                kind: StarBridgeActionKind.primary,
                onActivate: _busy || !_dirty ? null : (_) => _run(saving: true),
                child: Text(rolesText(context, 'save')),
              ),
          ],
        ),
    ];
    if (_fleet) return Column(children: children);
    return ExpansionTile(
      key: const Key('community-activity-permissions'),
      title: Text(t('activityPermission')),
      children: children,
    );
  }
}

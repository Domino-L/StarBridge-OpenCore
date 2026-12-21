import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_writer.dart';
import '../../design_system/interaction/panel_dialog_scope.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/styles/member_role_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_settings_surface.dart';
import '../settings/organization_notification_leave_guard.dart';

String? fleetRoleColorValue(GovernanceRow role) =>
    (role['metadata'] as Map?)?['color'] as String?;

class FleetRoleSwatch extends StatelessWidget {
  const FleetRoleSwatch(this.value, {super.key});
  final String? value;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 16,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: memberRoleColor(
          value ?? '',
          fallback: context.tokens.colors.textSecondary,
        ),
        shape: organizationSettingsShape(cut: 4),
      ),
    ),
  );
}

class FleetRoleSection extends StatelessWidget {
  const FleetRoleSection(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => OrganizationSettingsSurface(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );
}

typedef FleetRoleImpact = ({List<String> members, Set<String> permissions});

String fleetRoleName(BuildContext context, GovernanceRow role) {
  final metadata = role['metadata'];
  return metadata is Map && metadata['displayName'] is String
      ? metadata['displayName'] as String
      : fleetGovernanceText(context, 'unnamed');
}

Future<GovernanceRow> readFleetRoleTemplatePage(
  OfficialFleetGovernanceManagementPort port,
  String source,
  Object? roleKey,
) async {
  String? next;
  final seen = <String>{};
  do {
    final page = await port.read('readRoleTemplates', source, {
      'include': ['policyV2'],
      'pageRef': ?next,
    });
    if (roleKey == null ||
        governanceRows(page['roles']).any((r) => r['roleKey'] == roleKey)) {
      return page;
    }
    next = page['nextPageRef'] as String?;
    if (next != null && !seen.add(next)) throw const FormatException();
  } while (next != null && seen.length <= 410);
  throw const FormatException();
}

class OfficialFleetRoleEditor extends StatefulWidget {
  const OfficialFleetRoleEditor({
    required this.port,
    required this.source,
    required this.page,
    required this.onChanged,
    this.role,
    this.writer,
    this.onClose,
    this.members,
    this.readImpact,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final GovernanceRow page;
  final GovernanceRow? role;
  final Future<void> Function() onChanged;
  final ValueChanged<bool>? onClose;
  final Widget? members;
  final FleetRoleImpact? Function(GovernanceRow role, Object? revision)?
  readImpact;

  /// Outlives this dialog when given, with any unconfirmed write it holds.
  final FleetGovernanceWriter? writer;
  @override
  OfficialFleetRoleEditorState createState() => OfficialFleetRoleEditorState();
}

class OfficialFleetRoleEditorState extends State<OfficialFleetRoleEditor> {
  late GovernanceRow _page = widget.page;
  List<String> get _editableKeys =>
      fleetGovernanceActivityGate(widget.port)?.visible == false
      ? governancePermissions
      : governanceRolePermissionKeys(_page);
  late GovernanceRow? _role = widget.role;
  late final TextEditingController _name = TextEditingController(
    text: widget.role == null ? '' : fleetRoleName(context, widget.role!),
  );
  late final Set<String> _selected = {
    if (_role != null)
      for (final r in governanceRows(_role!['permissions']))
        if (r['canUse'] == true && _editableKeys.contains(r['capability']))
          r['capability'] as String,
  };
  bool _permissionsDone = false;
  bool _permissionSaved = false;
  bool _ready = false;
  bool _reading = false;
  bool _opened = false;
  bool _confirmingDelete = false;
  String? _color;
  VoidCallback? _removeLeaveGuard;
  Future<bool>? _leave;
  @override
  void initState() {
    super.initState();
    _writer.onChanged = _reread;
    if (widget.onClose != null) {
      _removeLeaveGuard = registerOrganizationNotificationLeaveGuard(
        confirmLeave,
      );
    }
    _open();
  }

  Future<void> _open() async {
    if (_reading) return;
    setState(() => _reading = true);
    try {
      final page = await readFleetRoleTemplatePage(
        widget.port,
        widget.source,
        _role?['roleKey'],
      );
      if (mounted) {
        setState(() {
          _page = page;
          if (_role != null) {
            _role = governanceRows(page['roles'])
                .firstWhere((r) => r['roleKey'] == _role!['roleKey']);
          }
          if (!_opened && _role != null) {
            _name.text = fleetRoleName(context, _role!);
            _selected.clear();
            _selected.addAll(
              governanceRows(_role!['permissions'])
                  .where(
                    (r) =>
                        r['canUse'] == true &&
                        _editableKeys.contains(r['capability']),
                  )
                  .map((r) => r['capability'] as String),
            );
          }
          _opened = true;
          _ready = true;
        });
      }
    } on Object {
      if (mounted) setState(() => _writer.result = 'unavailable');
    } finally {
      // A missing role can still have an exact pending deletion to retry.
      // Failed reads end loading without granting fresh edit authority.
      if (mounted) setState(() => _reading = false);
    }
  }

  late final FleetGovernanceWriter _writer =
      widget.writer ??
      FleetGovernanceWriter(widget.port, widget.source, _reread);

  Future<void> _reread() async {
    _ready = false;
    try {
      // A write retires Host edit refs. Read this page again before metadata.
      final page = await readFleetRoleTemplatePage(
        widget.port,
        widget.source,
        _role?['roleKey'],
      );
      if (!mounted) return;
      final roles = governanceRows(page['roles']);
      _page = page;
      if (_role != null) {
        _role = roles
            .where((r) => r['roleKey'] == _role!['roleKey'])
            .firstOrNull;
      }
      _ready = true;
    } finally {
      await widget.onChanged();
    }
  }

  bool get _rallyClosed => governanceRows(_page['creationCapabilities']).any(
    (r) =>
        r['capability'] == 'rally.manage' &&
        r['reason'] == 'rankPolicyWritesDisabled',
  );

  Set<Object?> get _delegable => {
    if (_role case final role?)
      for (final permission in governanceRows(role['permissions']))
        if (permission['canDelegate'] == true) permission['capability'],
  };

  List<GovernanceRow> get _permissions => [
    for (final key in _editableKeys)
      if (_selected.contains(key))
        {
          'capability': key,
          'canUse': true,
          'canDelegate': _delegable.contains(key),
        },
    if (_role != null)
      for (final permission in governanceRows(_role!['permissions']))
        if (!_editableKeys.contains(permission['capability'])) {...permission},
  ];

  bool get _hasPermissions => _permissions.any((p) => p['canUse'] == true);

  bool get _dirty {
    if (!_opened) return false;
    final role = _role;
    if (role == null) {
      return widget.role == null &&
          (_name.text.isNotEmpty || _selected.isNotEmpty || _color != null);
    }
    final previous = governanceRows(role['permissions'])
        .where(
          (p) => p['canUse'] == true && _editableKeys.contains(p['capability']),
        )
        .map((p) => p['capability'])
        .toSet();
    return _name.text.trim() != fleetRoleName(context, role) ||
        previous.length != _selected.length ||
        !previous.containsAll(_selected);
  }

  Future<bool> confirmLeave() {
    if (_writer.busy || _confirmingDelete) return Future.value(false);
    if (!_dirty || _writer.pending != null) return Future.value(true);
    return _leave ??= _askLeave().whenComplete(() => _leave = null);
  }

  Future<bool> _askLeave() async {
    final discard = await showDialog<bool>(
      context: context,
      useRootNavigator: PanelDialogScope.allowsRoot(context),
      builder: (context) {
        String t(String key) => fleetGovernanceText(context, key);
        return StarBridgeAlertDialog(
          title: t('roleUnsaved'),
          actions: [
            StarBridgeDialogAction.close(
              label: t('roleStay'),
              result: false,
              kind: StarBridgeActionKind.secondary,
            ),
            StarBridgeDialogAction.close(
              label: t('discard'),
              result: true,
              kind: StarBridgeActionKind.primary,
            ),
          ],
        );
      },
    );
    if (!mounted || discard != true) return false;
    _close(_permissionSaved);
    return true;
  }

  void _close(bool changed) {
    if (widget.onClose case final close?) {
      close(changed);
    } else {
      Navigator.of(context).pop();
    }
  }

  List<String> _palette(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return {
      for (final color in [
        scheme.primary,
        scheme.secondary,
        scheme.tertiary,
        context.tokens.colors.warning,
        scheme.error,
      ])
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
    }.toList();
  }

  bool get _pendingDeletion =>
      _writer.pending?.command == 'updateRolePermissions' &&
      _writer.pending?.fields['enabled'] == false;

  Future<void> _save() async {
    // A disabled or omitted role still has an exact pending deletion to resolve.
    // The writer reuses its original intent and operation ID, even after rereads.
    if (_pendingDeletion) {
      final result = await _writer.submit('updateRolePermissions', const {});
      if (mounted && const {'accepted', 'duplicate'}.contains(result)) {
        _close(true);
      }
      return;
    }
    if (_writer.pending == null &&
        (_name.text.trim().isEmpty || !_hasPermissions)) {
      return;
    }
    if (_role == null && widget.role == null) {
      final result = await _writer.submit('manageRoleTemplates', {
        'editRef': _page['editRef'],
        'action': 'create',
        'metadata': {
          'displayName': _name.text.trim(),
          'description': '',
          'color': _color ?? _palette(context).first,
          'sortOrder': 0,
        },
        'permissions': _permissions,
      });
      if (mounted && const {'accepted', 'duplicate'}.contains(result)) {
        _close(true);
      }
      return;
    }
    final role = _role;
    if (role == null) return;
    if (!_permissionsDone) {
      final previous = governanceRows(role['permissions'])
          .where(
            (r) =>
                r['canUse'] == true && _editableKeys.contains(r['capability']),
          )
          .map((r) => r['capability'])
          .toSet();
      final selected = _selected.where(_editableKeys.contains).toSet();
      if (previous.length != selected.length ||
          !previous.containsAll(selected) ||
          _writer.pending?.command == 'updateRolePermissions') {
        final result = await _writer.submit('updateRolePermissions', {
          'expectedPolicyRevision': _page['revision'],
          'roleKey': role['roleKey'],
          'expectedPermissionVersion': role['permissionVersion'],
          'enabled': role['enabled'],
          'permissions': _permissions,
        });
        if (!mounted ||
            !_ready ||
            !const {'accepted', 'duplicate'}.contains(result)) {
          return;
        }
        _permissionSaved = true;
      }
      _permissionsDone = true;
    }
    final fresh = _role;
    if (fresh == null) return;
    if (_name.text.trim() != fleetRoleName(context, fresh) ||
        _writer.pending?.command == 'manageRoleTemplates') {
      final metadata = fresh['metadata'] as Map?;
      await _writer.submit('manageRoleTemplates', {
        'editRef': _page['editRef'],
        'action': 'metadata',
        'roleRef': fresh['roleRef'],
        'metadata': {
          'displayName': _name.text.trim(),
          'description': metadata?['description'] ?? '',
          'color': metadata?['color'] ?? _palette(context).first,
          'sortOrder': metadata?['sortOrder'] ?? 0,
        },
      });
    }
    if (mounted &&
        _writer.pending == null &&
        (_writer.result == null ||
            const {'accepted', 'duplicate'}.contains(_writer.result))) {
      _close(true);
    } else if (mounted) {
      setState(() {});
    }
  }

  /// A disabled role grants nothing, and the policy refuses every grant bound to
  /// it: the relay has no other way to remove one, and the audit keeps the step.
  Future<void> _delete() async {
    final role = _role;
    if (role == null) return;
    setState(() => _confirmingDelete = true);
    final impact = widget.readImpact?.call(role, _page['revision']);
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: PanelDialogScope.allowsRoot(context),
      builder: (context) {
        String t(String key) => fleetGovernanceText(context, key);
        return StarBridgeAlertDialog(
          title: t('deleteRole'),
          content: SingleChildScrollView(
            child: Text(
              [
                t('deleteRoleConfirm'),
                if (impact == null)
                  t('roleImpactUnknown')
                else ...[
                  t('roleDeleteImpact')
                      .replaceAll('{count}', '${impact.members.length}'),
                  if (impact.members.isNotEmpty) impact.members.join(', '),
                  // These are the role template's permissions; what each
                  // member actually holds cannot be read (review P4 R1 P2).
                  if (impact.permissions.isNotEmpty)
                    t('roleImpactPermissions').replaceAll(
                      '{permissions}',
                      impact.permissions
                          .map(t)
                          .join(
                            AppStrings.of(context).locale.languageCode == 'zh'
                                ? '、'
                                : ', ',
                          ),
                    ),
                ],
              ].join('\n\n'),
            ),
          ),
          actions: [
            StarBridgeDialogAction.close(
              label: t('keepRole'),
              result: false,
              kind: StarBridgeActionKind.secondary,
            ),
            StarBridgeDialogAction.close(
              controlKey: const Key('role-delete-confirm'),
              label: t('deleteRole'),
              result: true,
              kind: StarBridgeActionKind.danger,
            ),
          ],
        );
      },
    );
    if (!mounted) return;
    setState(() => _confirmingDelete = false);
    if (confirmed != true) return;
    final result = await _writer.submit('updateRolePermissions', {
      'expectedPolicyRevision': _page['revision'],
      'roleKey': role['roleKey'],
      'expectedPermissionVersion': role['permissionVersion'],
      'enabled': false,
      'permissions': [
        for (final permission in governanceRows(role['permissions']))
          {...permission},
      ],
    });
    if (mounted && const {'accepted', 'duplicate'}.contains(result)) {
      _close(true);
    }
  }

  @override
  void dispose() {
    _removeLeaveGuard?.call();
    _name.dispose();
    if (widget.writer == null) _writer.dispose();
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
      final inline = widget.onClose != null;
      final locked =
          !_ready ||
          _writer.busy ||
          _writer.pending != null ||
          _writer.retired ||
          _confirmingDelete;
      final access = _page['access'];
      final writable =
          access is Map &&
          governanceAllowed(
            access[widget.role == null ? 'create' : 'updateMetadata'],
          );
      final canSave =
          (_ready || _pendingDeletion) &&
          !_writer.busy &&
          !_writer.retired &&
          !_confirmingDelete &&
          (_writer.pending != null ||
              writable &&
                  _name.text.trim().isNotEmpty &&
                  _hasPermissions &&
                  !(_rallyClosed && _selected.contains('rally.manage')));
      final display = <Widget>[
        TextField(
          key: const Key('role-name'),
          controller: _name,
          enabled:
              !locked &&
              writable &&
              widget.port.supports('manageRoleTemplates'),
          onChanged: (_) => setState(() {}),
          maxLength: 64,
          decoration: InputDecoration(labelText: t('name')),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
        if (widget.role == null) ...[
          Text(t('roleColorHelp')),
          StarBridgeSelectFormField<String>(
            identity: 'role-color-choice',
            optionLabel: (item) => item.value!,
            key: const Key('role-color-choice'),
            icon: const StandardIcon(StandardIconSemantic.expandMore),
            initialValue: _color ?? _palette(context).first,
            decoration: InputDecoration(labelText: t('roleColor')),
            items: [
              for (final color in _palette(context))
                DropdownMenuItem(
                  value: color,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FleetRoleSwatch(color),
                      const SizedBox(width: 8),
                      Text(color),
                    ],
                  ),
                ),
            ],
            onChanged: locked || !writable
                ? null
                : (color) => setState(() => _color = color),
          ),
        ],
      ];
      final permissions = <Widget>[
        Text(t(widget.role == null ? 'additive' : 'roleChange')),
        for (final key in _editableKeys)
          StarBridgeCheckboxTile(
            controlKey: ValueKey('role-$key'),
            label: t(key),
            trailingControl: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            value: _selected.contains(key),
            onChanged:
                locked ||
                    !widget.port.supports(
                      widget.role == null
                          ? 'manageRoleTemplates'
                          : 'updateRolePermissions',
                    ) ||
                    key == 'rally.manage' && _rallyClosed
                ? null
                : (v) => setState(() {
                    _permissionsDone = false;
                    v ? _selected.add(key) : _selected.remove(key);
                  }),
          ),
        if (!_hasPermissions && _ready) Text(t('rolePermissionRequired')),
        if (_rallyClosed) Text(t('closed')),
      ];
      final status = <Widget>[
        if (_writer.retired) Text(t('identityUnavailable')),
        if (_writer.busy || _reading) const LinearProgressIndicator(),
        if (_permissionSaved &&
            _role != null &&
            _name.text.trim() != fleetRoleName(context, _role!))
          Text(t('permissionsSaved')),
        if (_writer.result case final result?) Text(t(result)),
        if (!_ready && !_reading && !_writer.busy && !_writer.retired)
          StarBridgeActionButton(
            kind: inline
                ? StarBridgeActionKind.quiet
                : StarBridgeActionKind.secondary,
            onActivate: (_) => _open(),
            child: Text(t('retry')),
          ),
      ];
      final delete =
          widget.role != null &&
              writable &&
              widget.port.supports('updateRolePermissions')
          ? StarBridgeDialogAction(
              controlKey: const Key('role-delete'),
              kind: inline
                  ? StarBridgeActionKind.quiet
                  : StarBridgeActionKind.secondary,
              onActivate: locked ? null : (_) => _delete(),
              label: t('deleteRole'),
            )
          : null;
      final saveLabel = t(_writer.pending == null ? 'save' : 'retry');
      if (inline) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            FleetRoleSection(t('roleDisplay'), display),
            FleetRoleSection(t('rolePermissions'), permissions),
            ...status,
            if (_dirty || _writer.pending != null)
              OrganizationSettingsSaveBar(
                message: t(
                  _writer.pending == null
                      ? 'roleUnsaved'
                      : 'operationOutcomeUnknown',
                ),
                discardLabel: t('discard'),
                saveLabel: saveLabel,
                discardKey: const Key('role-discard'),
                saveKey: const Key('role-save'),
                onDiscard: _writer.busy ? null : () => _close(_permissionSaved),
                onSave: canSave ? _save : null,
              )
            else
              Align(
                alignment: Alignment.centerRight,
                child: StarBridgeActionButton(
                  kind: StarBridgeActionKind.quiet,
                  onActivate: _writer.busy
                      ? null
                      : (_) => _close(_permissionSaved),
                  child: Text(t('roleClose')),
                ),
              ),
            ?widget.members,
            if (delete != null)
              Align(
                alignment: Alignment.centerRight,
                child: StarBridgeActionButton(
                  controlKey: delete.controlKey,
                  kind: delete.kind,
                  onActivate: delete.onActivate,
                  child: Text(delete.label),
                ),
              ),
          ],
        );
      }

      return PopScope(
        canPop: !_writer.busy,
        child: StarBridgeAlertDialog(
          title: t(widget.role == null ? 'create' : 'edit'),
          maxWidth: 480,
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [...display, ...permissions, ...status],
              ),
            ),
          ),
          actions: [
            ?delete,
            StarBridgeDialogAction(
              onActivate: _writer.busy ? null : (_) => _close(false),
              label: t('discard'),
            ),
            StarBridgeDialogAction(
              controlKey: const Key('role-save'),
              kind: StarBridgeActionKind.primary,
              onActivate: canSave ? (_) => _save() : null,
              label: saveLabel,
            ),
          ],
        ),
      );
    },
  );
}

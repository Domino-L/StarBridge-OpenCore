import '../../shared/visible_surface.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/styles/member_role_style.dart';

import 'dart:async';

import 'community_visible_refresh.dart';

import 'package:flutter/material.dart';

import '../../platform/bridge/activity_protocol.dart';
import 'community_activity_section.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'community_roles_controller.dart';
import 'community_activity_permissions_editor.dart';
import 'community_workspace_port.dart';
import 'community_activity_manager.dart';
import 'community_bridge_transport.dart';
import 'community_roles_port.dart';
import 'community_roles_copy.dart';
import 'community_editor_surface.dart';
import '../common/social_read_activity.dart';
import '../../design_system/surfaces/light_visual_text.dart';

class CommunityRolesDialog extends StatefulWidget {
  const CommunityRolesDialog({
    required this.port,
    required this.targetRef,
    this.embedded = false,
    this.onSaved,
    this.activityWorkspace,
    super.key,
  });
  final CommunityRolesPort port;
  final String targetRef;
  final bool embedded;
  final CommunityWorkspace? activityWorkspace;
  final VoidCallback? onSaved;
  @override
  State<CommunityRolesDialog> createState() => CommunityRolesDialogState();
}

class CommunityRolesDialogState extends State<CommunityRolesDialog>
    with
        VisibleSurface<CommunityRolesDialog>,
        CommunityVisibleRefresh<CommunityRolesDialog> {
  @override
  Future<void> refreshVisibleCommunity() => model.refreshLease();
  @override
  Duration get communityRefreshInterval => const Duration(minutes: 2);
  late final model = CommunityRolesController(widget.port, widget.targetRef);
  late final SocialReadActivityBinding _reading, _saving;
  final name = TextEditingController(), description = TextEditingController();
  final confirmations = <StarBridgeDialogRoute<bool>>[];
  String? shownKey, shownEdit;
  bool confirming = false;
  String t(String key) => rolesText(context, key);
  bool get busy => model.locked || confirming;
  @override
  void initState() {
    super.initState();
    _reading = SocialReadActivityBinding(
      model,
      () => model.loading,
      initialRead: true,
    );
    _saving = SocialReadActivityBinding(
      model,
      () => model.submitting,
      initialRead: false,
    );
    model.addListener(_changed);
    unawaited(model.load());
  }

  void _changed() {
    if (!mounted) return;
    if (model.invalidated) {
      for (final route in confirmations.toList()) {
        retireStarBridgeDialog(route);
      }
      name.clear();
      description.clear();
    }
    final selected = model.selected;
    if (shownKey != selected?.key || shownEdit != model.snapshot?.editRef) {
      shownKey = selected?.key;
      shownEdit = model.snapshot?.editRef;
      if (name.text != (selected?.name ?? '')) name.text = selected?.name ?? '';
      if (description.text != (selected?.description ?? '')) {
        description.text = selected?.description ?? '';
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    for (final route in confirmations.toList()) {
      retireStarBridgeDialog(route);
    }
    model.removeListener(_changed);
    _reading.dispose();
    _saving.dispose();
    model.dispose();
    name.dispose();
    description.dispose();
    super.dispose();
  }

  Future<bool> _confirm(
    String title,
    String detail,
    String action, {
    StarBridgeActionKind kind = StarBridgeActionKind.primary,
  }) async {
    if (confirming) return false;
    setState(() => confirming = true);
    StarBridgeDialogRoute<bool>? route;
    try {
      return await showStarBridgeDialog<bool>(
                context,
                useRootNavigator: false,
                builder: (context) => StarBridgeAlertDialog(
                  title: title,
                  message: detail,
                  actions: [
                    StarBridgeDialogAction.close(
                      label: rolesText(context, 'cancel'),
                      controlKey: const Key('roles-confirm-cancel'),
                      kind: StarBridgeActionKind.secondary,
                      result: false,
                    ),
                    StarBridgeDialogAction(
                      label: action,
                      controlKey: const Key('roles-confirm-accept'),
                      kind: kind,
                      onActivate: (source) => dismissStarBridgeDialog<bool>(
                        context,
                        source: source,
                        result: true,
                      ),
                    ),
                  ],
                ),
                onRouteCreated: (opened) {
                  route = opened;
                  confirmations.add(opened);
                },
              ) ==
              true &&
          mounted &&
          !model.invalidated;
    } finally {
      confirmations.remove(route);
      if (mounted) setState(() => confirming = false);
    }
  }

  Future<bool> confirmLeave() async {
    if (model.submitting || confirming) return false;
    if (model.invalidated) return true;
    if (model.dirty &&
        !await _confirm(
          t('rolesLeave'),
          t('rolesLeaveHelp'),
          t('leaveRoles'),
        )) {
      return false;
    }
    if (mounted && widget.embedded && model.dirty) {
      model.discard();
      shownKey = null;
      _changed();
    }
    return mounted;
  }

  Future<void> _close() async {
    if (await confirmLeave() && mounted && !widget.embedded) {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
      );
    }
  }

  Future<void> _reload() async {
    if (model.dirty &&
        !await _confirm(t('reloadRoles'), t('rolesReload'), t('reloadRoles'))) {
      return;
    }
    await model.load(discardChanges: true);
  }

  Future<void> _save() async {
    final confirm = model.requiresRetryConfirmation;
    if (confirm &&
        !await _confirm(t('rolesRetry'), t('rolesRetryHelp'), t('save'))) {
      return;
    }
    await model.save(confirmUncertainRetry: confirm);
    if (mounted && model.outcome?.status == 'accepted') widget.onSaved?.call();
  }

  Future<void> _delete() async {
    final role = model.selected;
    if (role == null || role.system || role.owner || busy) return;
    if (await _confirm(
      '${t('deleteRole')} · ${role.name}',
      '${t('memberCount')}: ${role.memberCount}\n${t('deleteHelp')}',
      t('deleteRole'),
      kind: StarBridgeActionKind.danger,
    )) {
      if (model.selected?.key == role.key) model.removeSelected();
    }
  }

  Color _roleColor(String raw) {
    return memberRoleColor(raw, fallback: context.tokens.colors.textSecondary);
  }

  // ListTile paints its shape on the nearest Material, including cached rows.
  Widget _list() => ClipRect(
    key: const Key('roles-viewport'),
    child: Material(type: MaterialType.transparency, child: _roleList()),
  );

  Widget _roleList() => ListView(
    key: const Key("roles-list"),
    primary: false,
    clipBehavior: Clip.hardEdge,
    children: [
      for (final role in model.roles)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: StarBridgeActionRow(
            controlKey: ValueKey('role-${role.key}'),
            semanticLabel: role.name,
            semanticSelected: role.key == model.selectedKey,
            onActivate: busy ? null : (_, _) => model.select(role.key),
            child: ListTile(
              selected: role.key == model.selectedKey,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: context.tokens.surfaces.panel.border),
              ),
              leading: StandardIcon(
                role.system
                    ? StandardIconSemantic.verifiedUser
                    : StandardIconSemantic.badge,
                color: _roleColor(role.color),
              ),
              title: Text(
                role.name,
                style: Theme.of(context).textTheme.bodyMedium,
                maxLines: 1,
                overflow: fadeOverflow(context),
                softWrap: false,
              ),
              subtitle: Text(
                '${role.system ? '${t('systemRole')} · ' : ''}${t('memberCount')}: ${role.memberCount}',
              ),
            ),
          ),
        ),
    ],
  );
  // The activity panel shares only the editor column. It cannot shrink
  // the role list or push the action bar into either viewport.
  Widget _editingArea() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: _editor()),
      if (model.snapshot case final snapshot?)
        if (widget.port case final CommunityBridgeTransport transport)
          ListenableBuilder(
            listenable: ActivityProtocol.of(transport.session),
            builder: (context, _) =>
                !communityPollsVisible(transport) ||
                    !transport.session.hostCapabilities.contains(
                      communityActivityPermissionsRead,
                    )
                ? const SizedBox.shrink()
                : Flexible(
                    child: SingleChildScrollView(
                      child: CommunityActivityPermissionsEditor(
                        key: ValueKey((transport.session, snapshot.code)),
                        session: transport.session,
                        code: snapshot.code,
                        roles: snapshot.roles,
                        canManage: knownCommunityActivityManager(
                          widget.activityWorkspace,
                          snapshot.roles,
                        ),
                        confirmManager: widget.port is CommunityWorkspacePort
                            ? () => confirmCommunityActivityManager(
                                widget.port as CommunityWorkspacePort,
                                snapshot,
                              )
                            : null,
                      ),
                    ),
                  ),
          ),
    ],
  );

  Widget _editor() {
    final role = model.selected;
    if (role == null) return const SizedBox.shrink();
    return ListView(
      primary: false,
      clipBehavior: Clip.hardEdge,
      // Keep the floating input label and field-focus chrome within the
      // existing editor viewport; no column or form ownership changes.
      padding: const EdgeInsets.only(top: 8),
      children: [
        StarBridgeFieldFrame(
          builder: (_, focus) => TextField(
            key: const ValueKey('role-name'),
            focusNode: focus,
            style: Theme.of(context).textTheme.bodyMedium,
            controller: name,
            enabled: !busy,
            maxLength: communityRoleNameLimit,
            decoration: InputDecoration(labelText: t('roleName')),
            onChanged: (value) => model.update(name: value),
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        ),
        const SizedBox(height: 8),
        StarBridgeFieldFrame(
          builder: (_, focus) => TextField(
            key: const ValueKey('role-description'),
            focusNode: focus,
            style: Theme.of(context).textTheme.bodyMedium,
            controller: description,
            enabled: !busy,
            maxLines: 2,
            maxLength: communityRoleDescriptionLimit,
            decoration: InputDecoration(labelText: t('roleDescription')),
            onChanged: (value) => model.update(description: value),
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        ),
        Text(t('roleColor')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final color in {
              '#49B5F8',
              '#32D296',
              '#FFC34D',
              '#FF535D',
              '#9B7BFF',
              '#DB83C6',
              '#C5D3DE',
              role.color,
            })
              StarBridgeIconAction(
                controlKey: ValueKey('role-color-$color'),
                label: '${t('roleColor')} $color',
                selected: role.color == color,
                onActivate: busy ? null : (_) => model.update(color: color),
                icon: StandardIcon(
                  role.color == color
                      ? StandardIconSemantic.checkCircle
                      : StandardIconSemantic.circle,
                  color: _roleColor(color),
                ),
              ),
          ],
        ),
        if (role.owner)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(t('ownerHelp')),
          ),
        for (final group in communityRolePermissions.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: Text(
              t(group.key),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          // Never shipped. Saved roles keep the id; nothing offers it.
          for (final id in group.value.where(
            (id) => id != 'broadcasts.publish',
          ))
            StarBridgeSwitch.tile(
              controlKey: ValueKey(id),
              label: t(id),
              titleWidget: Text(
                t(id),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              value:
                  role.owner ||
                  role.permissions.any((value) => value.toLowerCase() == id),
              onChanged: busy || role.owner
                  ? null
                  : (value) => model.setPermission(id, value),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.embedded,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        unawaited(
          runStarBridgeActivation<void>(InteractionSource.keyboard, _close),
        );
      }
    },
    child: CommunityEditorSurface(
      embedded: widget.embedded,
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 820),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.embedded)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('rolesTitle'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    StarBridgeIconAction(
                      controlKey: const Key('roles-close'),
                      onActivate: model.submitting || confirming
                          ? null
                          : (_) => _close(),
                      label: t('close'),
                      icon: const StandardIcon(StandardIconSemantic.close),
                    ),
                  ],
                ),
              if (!widget.embedded && model.snapshot != null)
                Text(model.snapshot!.name),
              Text(
                t('rolesHelp'),
                style: TextStyle(color: context.tokens.colors.textSecondary),
              ),
              const SizedBox(height: 12),
              Wrap(
                key: const Key('roles-actions'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  StarBridgeActionButton(
                    controlKey: const Key('roles-add'),
                    onActivate:
                        busy ||
                            model.snapshot == null ||
                            model.roles.length >= 512
                        ? null
                        : (_) => model.add(
                            '${t('newName').characters.take(communityRoleNameLimit - '${model.roles.length + 1}'.length - 1)} ${model.roles.length + 1}',
                          ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const StandardIcon(StandardIconSemantic.add),
                        const SizedBox(width: 8),
                        Text(t('newRole')),
                      ],
                    ),
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('roles-copy'),
                    onActivate:
                        busy || model.selected == null || model.selected!.owner
                        ? null
                        : (_) => model.add(
                            '${model.selected!.name.characters.take(communityRoleNameLimit - t('copySuffix').characters.length - 1)} ${t('copySuffix')}',
                            copySelected: true,
                          ),
                    child: Text(t('copyRole')),
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('roles-delete'),
                    tone: ActionTone.danger,
                    onActivate:
                        busy ||
                            model.selected == null ||
                            model.selected!.system ||
                            model.selected!.owner
                        ? null
                        : (_) => _delete(),
                    child: Text(t('deleteRole')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (model.loading || model.submitting)
                KeyedSubtree(
                  key: ValueKey((
                    model.submitting,
                    model.submitting ? _saving.revision : _reading.revision,
                  )),
                  child: SocialReadActivity(
                    key: ValueKey(
                      model.submitting
                          ? 'roles-save-activity'
                          : 'roles-read-activity',
                    ),
                    source: model.submitting ? _saving.source : _reading.source,
                    opening: !model.submitting && _reading.opening,
                    label: t(model.submitting ? 'saving' : 'loading'),
                    height: 4,
                  ),
                ),
              Expanded(
                child: model.snapshot == null
                    ? Center(
                        child: Text(
                          model.error == null ? t('loading') : t(model.error!),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) =>
                            constraints.maxWidth >= 620
                            ? Row(
                                children: [
                                  SizedBox(
                                    width: widget.embedded ? 210 : 260,
                                    child: _list(),
                                  ),
                                  const SizedBox(width: 20),
                                  Expanded(child: _editingArea()),
                                ],
                              )
                            : Column(
                                children: [
                                  SizedBox(
                                    height:
                                        constraints.maxHeight.clamp(
                                          0.0,
                                          280.0,
                                        ) /
                                        2,
                                    child: _list(),
                                  ),
                                  const Divider(),
                                  Expanded(child: _editingArea()),
                                ],
                              ),
                      ),
              ),
              if (model.error != null && model.snapshot != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    t(model.error!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const Divider(),
              Wrap(
                key: const Key("roles-footer"),
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t(
                      model.dirty
                          ? 'dirty'
                          : model.outcome?.status == 'accepted'
                          ? 'saved'
                          : 'clean',
                    ),
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('roles-reload'),
                    kind: StarBridgeActionKind.secondary,
                    onActivate:
                        model.loading ||
                            model.submitting ||
                            confirming ||
                            model.invalidated
                        ? null
                        : (_) => _reload(),
                    child: Text(t('reloadRoles')),
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('roles-discard'),
                    kind: StarBridgeActionKind.secondary,
                    onActivate: busy || !model.dirty
                        ? null
                        : (_) {
                            model.discard();
                            shownKey = null;
                            _changed();
                          },
                    child: Text(t('discard')),
                  ),
                  StarBridgeActionButton(
                    controlKey: const Key('roles-save'),
                    kind: StarBridgeActionKind.primary,
                    onActivate: confirming || !model.canSave
                        ? null
                        : (_) => _save(),
                    child: Text(t('save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'help_support_action.dart';
import '../communities/community_hangar_sharing_port.dart';
import 'community_sharing.dart';
import 'community_member_visibility_dialog.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_page.dart';
import 'organization_privacy_default.dart';
import 'organization_privacy_editor.dart';
import 'organization_hangar_switch_row.dart';
import 'organization_privacy_widgets.dart';
import 'organization_event_sharing_row.dart';
import 'privacy_bridge_editors.dart';
import 'v2/settings_layout.dart';

class OrganizationPrivacyDetailPage extends StatefulWidget {
  const OrganizationPrivacyDetailPage({
    required this.controller,
    required this.target,
    this.hangar,
    this.onBack,
    this.embedded = false,
    this.events,
    super.key,
  });
  final LocalPrivacyController controller;
  final CommunitySharingTarget target;
  final CommunityHangarSharingPort? hangar;
  final VoidCallback? onBack;
  final bool embedded;
  final PrivacyBridgeEditors? events;
  @override
  State<OrganizationPrivacyDetailPage> createState() => _DetailState();
}

class _DetailState extends State<OrganizationPrivacyDetailPage> {
  bool _independent = false;
  late int _epoch = widget.controller.scopeEpoch;
  @override
  void initState() {
    super.initState();
    widget.controller.organizationPrivacy.initialize();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, editor = c.organizationPrivacy;
    final queue = privacyQueueFor(c);
    String t(String key, [int? n]) => orgText(context, key, n);
    return ListenableBuilder(
      listenable: Listenable.merge([c, editor, queue]),
      builder: (context, _) {
        final current = c.communityTargets?.communities
            .where(widget.target.matchesTarget)
            .firstOrNull;
        final active = _epoch == c.scopeEpoch && current != null;
        final scope = editor.choice(widget.target);
        final follow = !_independent && follows(scope, editor.fields);
        final enabled = active && editor.canEdit && !queue.busy;
        void write(
          String id,
          CommunitySharingScope Function(CommunitySharingScope) edit,
        ) => editor.change(
          '${widget.target.code}-$id',
          () => editor.save(edit(editor.choice(widget.target))),
        );
        final reason = !active
            ? 'privacy.local.accountChanged'
            : c.savedSettings?.publicationEnabled == false
            ? 'privacy.sharingBlocked.paused'
            : queue.errors['organizations'] ?? editor.error ?? c.errorKey;
        return SettingsPageLayout(
          title: widget.target.name,
          embedded: widget.embedded,
          header: widget.onBack == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OrganizationPrivacyBack(
                      label: t('back'),
                      onBack: widget.onBack,
                    ),
                  ],
                ),
          leading: OrganizationPrivacyAvatar(widget.target),
          status: reason == null
              ? null
              : Text(AppStrings.of(context).text(reason)),
          children: [
            if (active && (c.errorKey != null || editor.error != null))
              HelpSupportAction(
                controlKey: const Key('organization-privacy-reload'),
                onActivate: c.saving
                    ? null
                    : (_) async {
                        final before = c.scopeEpoch;
                        if (!await confirmLocalPrivacyLeave(context, c) ||
                            !mounted ||
                            before != c.scopeEpoch) {
                          return;
                        }
                        await c.refresh();
                        if (!mounted || c.scopeEpoch != before + 1) return;
                        setState(() {
                          _epoch = c.scopeEpoch;
                          _independent = false;
                        });
                        editor.initialize();
                      },
                child: Text(
                  AppStrings.of(context).text('privacy.local.reload'),
                ),
              ),
            if (active)
              ValueListenableBuilder<bool>(
                valueListenable: c.communitySharingUnsaved,
                builder: (context, unsaved, _) =>
                    !unsaved || c.requestCommunityConfirmation == null
                    ? const SizedBox.shrink()
                    : HelpSupportAction(
                        controlKey: const Key(
                          'organization-privacy-unsaved-retry',
                        ),
                        onActivate: (_) async =>
                            c.requestCommunityConfirmation!(),
                        child: Text(
                          AppStrings.of(context)
                              .text('communities.sharing.unsavedRetry'),
                        ),
                      ),
              ),
            Opacity(
              opacity: enabled ? 1 : .5,
              child: Column(
                children: [
                  SettingsGroup(
                    rows: [
                      SettingsRow(
                        title: t('followSwitch'),
                        hint: t('followHint'),
                        trailing: StarBridgeSwitch(
                          controlKey: const Key('org-privacy-follow'),
                          label: t('followSwitch'),
                          value: follow,
                          onChanged: !enabled
                              ? null
                              : (value) {
                                  setState(() => _independent = !value);
                                  if (value) {
                                    write(
                                      'follow',
                                      (s) => s.copyWith(fields: editor.fields),
                                    );
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SettingsGroup(
                    title: t('fields'),
                    footnote: follow ? t('followingReason') : null,
                    rows: [
                      for (var i = 0; i < 4; i++)
                        SettingsRow(
                          title: AppStrings.of(context)
                              .text('settings.v2.privacy.${orgFieldNames[i]}'),
                          hint: t(
                            editor.fields & orgFieldBits[i] != 0
                                ? 'defaultOn'
                                : 'defaultOff',
                          ),
                          enabled: enabled && !follow,
                          trailing: SizedBox(
                            width: 32,
                            child: StarBridgeCheckboxTile(
                              controlKey: Key(
                                'org-privacy-field-${orgFieldNames[i]}',
                              ),
                              label: AppStrings.of(
                                context,
                              ).text('settings.v2.privacy.${orgFieldNames[i]}'),
                              value:
                                  (follow ? editor.fields : scope.fields) &
                                      orgFieldBits[i] !=
                                  0,
                              rowBuilder: (control) => control,
                              onChanged: !enabled || follow
                                  ? null
                                  : (value) => write(
                                      'fields',
                                      (s) => s.copyWith(
                                        fields: value
                                            ? s.fields | orgFieldBits[i]
                                            : s.fields & ~orgFieldBits[i],
                                      ),
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SettingsGroup(
                    title: t('audience'),
                    rows: [
                      SettingsRow(
                        title: t('viewers'),
                        hint: t('viewersHint'),
                        trailing: StarBridgeSegmentedControl<bool>(
                          segments: [
                            StarBridgeSegment(
                              value: false,
                              label: t('members'),
                            ),
                            StarBridgeSegment(value: true, label: t('admins')),
                          ],
                          value:
                              scope.administratorsCanView &&
                              !scope.allMembersCanView,
                          onChanged: !enabled
                              ? null
                              : (admins) => write(
                                  'audience',
                                  (s) => s.copyWith(
                                    administratorsCanView: admins,
                                    allMembersCanView: !admins,
                                  ),
                                ),
                        ),
                      ),
                      SettingsRow(
                        title: t('exceptions'),
                        hint: t('exceptionsHint'),
                        trailing: SettingsChevron(
                          value: t(
                            'people',
                            scope.memberOverrides?.length ?? 0,
                          ),
                        ),
                        onActivate:
                            !enabled || !c.communityMemberSharingSupported
                            ? null
                            : (source) async {
                                final result =
                                    await showStarBridgeDialog<
                                      CommunitySharingScope
                                    >(
                                      context,
                                      source: source,
                                      builder: (_) =>
                                          CommunityMemberVisibilityDialog(
                                            controller: c,
                                            target: widget.target,
                                            scope: scope,
                                          ),
                                    );
                                if (result != null &&
                                    mounted &&
                                    _epoch == c.scopeEpoch) {
                                  write(
                                    'members',
                                    (s) => s.copyWith(
                                      memberOverrides: result.memberOverrides,
                                      retireGroups:
                                          result.visibilityGroupIds.isEmpty,
                                    ),
                                  );
                                }
                              },
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SettingsGroup(
                    title: t('other'),
                    rows: [
                      OrganizationEventSharingRow(
                        target: widget.target,
                        editors: widget.events,
                        enabled: enabled,
                        disabledReason: reason,
                      ),
                      OrganizationHangarSwitchRow(
                        port: widget.hangar,
                        target: widget.target,
                        enabled: enabled,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

extension on CommunitySharingTarget {
  bool matchesTarget(CommunitySharingTarget other) =>
      code.toLowerCase() == other.code.toLowerCase() &&
      joinedAt == other.joinedAt;
}

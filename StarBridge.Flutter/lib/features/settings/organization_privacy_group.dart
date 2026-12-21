import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';

import 'community_sharing.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_scope_sections.dart';
import 'organization_privacy_default.dart';
import 'organization_privacy_editor.dart';
import 'organization_privacy_widgets.dart';
import 'v2/settings_layout.dart';

class OrganizationPrivacyGroup extends StatelessWidget {
  const OrganizationPrivacyGroup({
    required this.controller,
    this.onOpen,
    this.onOpenAll,
    super.key,
  });
  final LocalPrivacyController controller;
  final ValueChanged<CommunitySharingTarget>? onOpen;
  final VoidCallback? onOpenAll;

  @override
  Widget build(BuildContext context) {
    final editor = controller.organizationPrivacy;
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        editor,
        privacyQueueFor(controller),
      ]),
      builder: (context, _) {
        final targets = controller.communityTargets?.communities;
        if (!controller.communitySharingSupported ||
            controller.communityTargetsFailed ||
            targets == null ||
            targets.isEmpty ||
            controller.draft == null ||
            controller.draft!.communities == null) {
          return SettingsGroup(
            title: orgText(context, 'group'),
            rows: [
              if (controller.draft != null)
                LocalPrivacyOrganizationsSection(
                  controller: controller,
                  inGroup: true,
                )
              else
                SettingsRow(
                  title: AppStrings.of(context)
                      .text('settings.v2.privacy.unavailable'),
                ),
            ],
          );
        }
        if (!editor.ready) {
          return SettingsGroup(
            title: orgText(context, 'group'),
            rows: [
              SettingsRow(
                title: AppStrings.of(context).text(
                  editor.error ?? 'settings.v2.privacy.organizationsLoading',
                ),
              ),
            ],
          );
        }
        final inline = targets.length <= 6;
        final custom = targets
            .where((t) => !follows(editor.choice(t), editor.fields))
            .toList();
        final following = targets.length - custom.length;
        return SettingsGroup(
          title: inline
              ? orgText(context, 'groupCount', targets.length)
              : orgText(context, 'group'),
          footnote: [
            if (!inline) orgText(context, 'exceptionsOnly'),
            if (editor.error ??
                    privacyQueueFor(controller).errors['organizations']
                case final error?)
              AppStrings.of(context).text(error),
          ].join('\n'),
          rows: [
            for (final target in inline ? targets : custom)
              OrganizationPrivacyRow(
                target: target,
                scope: editor.choice(target),
                defaults: editor.fields,
                onOpen: () => onOpen?.call(target),
              ),
            if (!inline)
              SettingsRow(
                title: orgText(context, 'allTitle', targets.length),
                hint: orgText(context, 'allRowHint'),
                trailing: SettingsChevron(
                  value: orgText(context, 'followingCount', following),
                ),
                onActivate: onOpenAll == null ? null : (_) => onOpenAll!(),
              ),
          ],
        );
      },
    );
  }
}

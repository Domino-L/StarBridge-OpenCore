import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../communities/community_logo.dart';
import 'community_sharing.dart';
import 'organization_privacy_default.dart';
import 'v2/settings_layout.dart';

String orgText(BuildContext context, String key, [int? count]) =>
    AppStrings.of(context)
        .text('settings.v2.orgPrivacy.$key')
        .replaceAll('{count}', '$count');

const orgFieldNames = ['presence', 'server', 'ship', 'location'];
const orgFieldBits = [1, 8, 2, 4];
String orgState(
  BuildContext context,
  CommunitySharingScope scope,
  int defaults,
) {
  if (follows(scope, defaults)) return orgText(context, 'following');
  final names = [
    for (var i = 0; i < 4; i++)
      if (scope.fields & orgFieldBits[i] != 0)
        orgText(context, 'short.${orgFieldNames[i]}'),
  ];
  return [
    orgText(context, 'custom'),
    names.isEmpty
        ? orgText(context, 'none')
        : names.join(
            Localizations.localeOf(context).languageCode == 'zh' ? '、' : ', ',
          ),
    if (scope.administratorsCanView && !scope.allMembersCanView)
      orgText(context, 'admins'),
  ].join(' · ');
}

class OrganizationPrivacyAvatar extends StatelessWidget {
  const OrganizationPrivacyAvatar(this.target, {super.key});
  final CommunitySharingTarget target;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: CommunityLogo(data: target.logoImageData, size: 32, framed: false),
  );
}

class OrganizationPrivacyRow extends StatelessWidget {
  const OrganizationPrivacyRow({
    required this.target,
    required this.scope,
    required this.defaults,
    required this.onOpen,
    super.key,
  });
  final CommunitySharingTarget target;
  final CommunitySharingScope scope;
  final int defaults;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16),
        child: OrganizationPrivacyAvatar(target),
      ),
      Expanded(
        child: SettingsRow(
          id: 'privacy-org-${target.code}',
          title: target.name,
          hint: orgState(context, scope, defaults),
          trailing: const SettingsChevron(),
          onActivate: (_) => onOpen(),
        ),
      ),
    ],
  );
}

class OrganizationPrivacyBack extends StatelessWidget {
  const OrganizationPrivacyBack({required this.label, this.onBack, super.key});
  final String label;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: StarBridgeActionButton(
      onActivate: onBack == null ? null : (_) => onBack!(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const StandardIcon(StandardIconSemantic.chevronLeft, size: 18),
          const SizedBox(width: 4),
          Text(label),
        ],
      ),
    ),
  );
}

import '../../design_system/icons/standard_icon.dart';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_avatar.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'last_online_days.dart';
import 'management_member_copy.dart';
import 'organization_holo.dart';
import 'organization_member_row.dart';
import 'user_avatar_menu.dart';

typedef MemberBadge = ({String label, Color? color});

class ManagementMember {
  const ManagementMember({
    required this.ref,
    required this.identity,
    required this.actions,
    this.rank = '',
    this.connected = false,
    this.days,
    this.online = false,
    this.roles = const [],
    this.status,
  });
  final String ref, rank;
  final OrganizationMemberIdentity identity;
  final bool connected, online;
  final int? days;
  final List<MemberBadge> roles;
  final String? status;
  final List<StarBridgeMenuEntry> actions;
}

StarBridgeMenuEntry managementAction(
  BuildContext context,
  String key,
  String? reason,
  Future<void> Function() action,
) {
  final label = managementText(context, key);
  return StarBridgeMenuEntry(
    id: key,
    label: label,
    child: Text(label),
    disabledReason: reason,
    tone: key == 'remove'
        ? StarBridgeMenuTone.danger
        : StarBridgeMenuTone.normal,
    onActivate: reason != null
        ? null
        : (source) => runStarBridgeActivation<void>(source, action),
  );
}

class ManagementMemberRow extends StatelessWidget {
  const ManagementMemberRow({
    required this.fleet,
    this.member,
    this.selected = false,
    this.toggle,
    super.key,
  });
  final bool fleet, selected;
  final ManagementMember? member;
  final VoidCallback? toggle;
  @override
  Widget build(BuildContext context) {
    final m = member, i = m?.identity;
    String t(String k) => managementText(context, k);
    Widget label(String text) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
    final roles = m?.roles ?? const <MemberBadge>[];
    final names = roles.map((e) => e.label).join('、');
    final content = Row(
      children: [
        SizedBox(
          width: 40,
          child: m == null
              ? null
              : StarBridgeCheckboxTile(
                  key: ValueKey('check-${m.ref}'),
                  value: selected,
                  label: i!.name,
                  onChanged: (_) => toggle!(),
                  rowBuilder: (box) => Center(child: box),
                ),
        ),
        if (i == null) const SizedBox(width: 42),
        if (i != null) ...[
          UserAvatarMenu(
            name: i.name,
            isSelf: i.isSelf,
            target: i.target,
            avatarImageData: i.avatarImageData,
            avatarBytes: i.avatarBytes,
            profileDisabledReason: i.profileDisabledReason,
            listPresenceKey: i.listPresenceKey,
            includeSocialActions: i.includeSocialActions,
            onPrimary: toggle,
            child: StarBridgeAvatar(
              size: 34,
              image: SizedBox.square(dimension: 34, child: i.avatar),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: label(i?.name ?? t('name')),
          ),
        ),
        if (fleet)
          SizedBox(
            width: 106,
            child: label(
              m == null
                  ? t('rank')
                  : m.rank.isEmpty
                  ? '—'
                  : m.rank,
            ),
          ),
        SizedBox(
          width: 192,
          child: m == null
              ? label(t('roles'))
              : roles.isEmpty
              ? label(m.status ?? '—')
              : StarBridgeTooltip(
                  message: names,
                  child: Semantics(
                    label: names,
                    excludeSemantics: true,
                    child: Row(
                      spacing: 4,
                      children: [
                        for (final role in roles.take(2))
                          Flexible(
                            child: OrganizationMemberRoleBadge(
                              label: role.label,
                              color: role.color,
                            ),
                          ),
                        if (roles.length > 2) Text('+${roles.length - 2}'),
                      ],
                    ),
                  ),
                ),
        ),
        if (fleet)
          SizedBox(
            width: 32,
            child: m?.connected == true
                ? StarBridgeTooltip(
                    message: t('connected'),
                    child: StandardIcon(
                      StandardIconSemantic.checkCircle,
                      size: 18,
                      semanticLabel: t('connected'),
                    ),
                  )
                : null,
          ),
        SizedBox(
          width: 112,
          child: label(
            m == null
                ? t('last')
                : m.online
                ? t('online')
                : m.days == null
                ? '—'
                : lastOnlineDaysText(m.days!, Localizations.localeOf(context)),
          ),
        ),
        SizedBox(
          width: 44,
          child: m == null
              ? null
              : StarBridgeMenuAnchor(
                  entries: m.actions,
                  semanticLabel: t('actions'),
                  builder: (context, controller, focus, toggle) =>
                      StarBridgeActionButton(
                        controlKey: ValueKey('manage-${m.ref}'),
                        semanticLabel: t('actions'),
                        nativeStyle: organizationHoloButton(context),
                        padding: EdgeInsets.zero,
                        focusNode: focus,
                        onActivate: toggle,
                        child: const Text('⋯'),
                      ),
                ),
        ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: context.tokens.surfaces.panel.border),
        ),
      ),
      height: m == null ? 36 : 52,
      child: m == null
          ? content
          : ColoredBox(
              color: selected
                  ? context.tokens.surfaces.selected.fill
                  : Colors.transparent,
              child: StarBridgeActionRow(
                semanticSelected: selected,
                onActivate: (_, _) => toggle!(),
                child: content,
              ),
            ),
    );
  }
}

import 'official_fleet_members_module.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../app/localization/app_strings.dart';
import '../common/organization_communication.dart';
import '../common/organization_settings_surface.dart';
import '../common/organization_identity_card.dart';
import 'official_fleet_identity_roles.dart';
import 'official_fleet_activity_section.dart';
import 'official_fleet_members_models.dart';
import '../common/organization_governance_port.dart';
import '../common/organization_governance_settings.dart';
import '../common/organization_hangar_sharing.dart';
import '../communities/community_hangar_sharing_dialog.dart';
import '../settings/organization_notification_pane.dart';
import '../settings/organization_personal_settings.dart';
import '../settings/organization_privacy_pane.dart';
import 'official_fleet_models.dart';
import 'official_fleet_profile_section.dart';
import 'official_fleet_rally.dart';
import 'official_fleet_rally_views.dart';
import 'official_fleet_governance_workspace.dart';
import 'official_fleet_governance_copy.dart';

String _text(BuildContext context, String key) {
  if (key == 'memberManagement') {
    return fleetGovernanceText(context, key);
  }
  const copy = <String, (String, String, String)>{
    'overview': ('概览', '概覽', 'Overview'),
    'announcements': ('公告中心', '公告中心', 'Announcements'),
    'rally': ('召集', '召集', 'Rally'),
    'sharing': ('隐私', '隱私', 'Privacy'),
    'teamGroup': ('团队管理', '團隊管理', 'Team management'),
    'mineGroup': ('我自己', '我自己', 'For me'),
    'notifications': ('通知', '通知', 'Notifications'),
    'fleet': ('舰队信息', '艦隊資訊', 'Fleet information'),
    'quickActions': ('常用管理', '常用管理', 'Quick actions'),
    'announcementsHelp': (
      '发布通知，管理当前公告与历史公告。',
      '發布通知，管理目前公告與歷史公告。',
      'Publish notices and manage current and past announcements.',
    ),
    'rallyHelp': (
      '通知此刻在线的成员马上集合。',
      '通知此刻在線的成員馬上集合。',
      'Ask the members online right now to gather.',
    ),
    'rallyRunning': (
      '召集进行中，进度显示在页面上方。',
      '召集進行中，進度顯示在頁面上方。',
      'A rally is running. Its progress is at the top of the page.',
    ),
    'sharingHelp': (
      '选择主舰队能看到你机库里的哪些舰船。',
      '選擇主艦隊能看到你機庫裡的哪些艦船。',
      'Choose which of your ships the main fleet can see.',
    ),
    'sharingOpen': ('管理', '管理', 'Manage'),
    'sharingCount': (
      '已共享 {shared} 艘，共 {total} 艘',
      '已共享 {shared} 艘，共 {total} 艘',
      '{shared} ships shared out of {total}',
    ),
    'overviewHelp': (
      '查看舰队信息并打开常用设置。',
      '查看艦隊資訊並開啟常用設定。',
      'See fleet information and open frequently used settings.',
    ),
    'permissionsHelp': (
      '查看你的等级、职位和能做的事。',
      '查看你的等級、職位和能做的事。',
      'See your rank, position, and what you can do.',
    ),
  };
  final value = copy[key]!;
  final locale = AppStrings.of(context).locale;
  if (locale.languageCode != 'zh') return value.$3;
  return locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK'
      ? value.$2
      : value.$1;
}

/// 组织设置 for the main fleet, in the community settings' left-hand structure.
/// Only management this client can really complete: what lives on the RSI or
/// SCM sites has no entry here. Each pane shows only for who may use it, and
/// the relay and Host still decide every action.
class OfficialFleetManageWorkspace extends StatefulWidget {
  const OfficialFleetManageWorkspace({
    required this.fleet,
    required this.projection,
    required this.communication,
    required this.rally,
    required this.onBack,
    this.hangarSharingPort,
    this.members,
    this.membersModule,
    super.key,
  });

  final OfficialFleetMembersModule? membersModule;
  final OfficialFleetSummary fleet;
  final OfficialFleetProjection projection;
  final OrganizationCommunication communication;
  final OfficialFleetRallyController rally;
  final Future<void> Function() onBack;
  final OrganizationHangarSharingPort? hangarSharingPort;
  final ValueListenable<OfficialFleetMemberDirectoryProjection>? members;

  @override
  State<OfficialFleetManageWorkspace> createState() => _ManageWorkspaceState();
}

class _ManageWorkspaceState extends State<OfficialFleetManageWorkspace> {
  final _notifications = GlobalKey<OrganizationNotificationPaneState>();
  final _privacy = GlobalKey<OrganizationPrivacyPaneState>();
  OfficialFleetSummary get fleet => widget.fleet;
  OfficialFleetProjection get projection => widget.projection;
  OrganizationCommunication get communication => widget.communication;
  OfficialFleetRallyController get rally => widget.rally;
  ValueListenable<OfficialFleetMemberDirectoryProjection>? get members =>
      widget.membersModule?.projection ?? widget.members;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([rally, communication, ?members]),
    builder: (context, _) {
      final live = rally.current?.activeAt(rally.now()) == true;
      final self = members?.value.members
          .where((member) => member.isSelf)
          .firstOrNull;
      final rank = fleet.officialRankValue ?? self?.officialRankValue;
      final roles = <OrganizationIdentityRole>[
        if (fleet.profile?.starBridgeRoleName case final role?
            when role.trim().isNotEmpty)
          (name: role, color: context.tokens.domainColors.command.foreground),
      ];
      final canAnnounce = communication.announcementManagementGranted;
      // A running rally stays in the page strip for everyone; this section is
      // only for who may start one (user 2026-10-31: revoking removes it).
      final canRally = rally.canStart;
      final sharing = widget.hangarSharingPort?.available == true
          ? widget.hangarSharingPort
          : null;
      final personal = OrganizationPersonalSettings.of(context);
      final privacy = personal?.privacy;
      final notifications = personal?.notificationSources;
      return OfficialFleetGovernanceWorkspace(
        summary: widget.membersModule == null
            ? null
            : fleetManagementSummary(widget.membersModule!),
        port: communication.governance,
        source: fleet.sourceRef,
        onAuthorityRead: (authority) {
          unawaited(rally.refresh(eligibility: true));
          unawaited(
            communication.recheckAnnouncementManagement(
              allowed: authority.capabilities.any(
                (d) =>
                    d.key == 'announcements.manage' &&
                    d.state == OrganizationDecisionState.allowed,
              ),
            ),
          );
        },
        builder: (governancePanes, authorityRead, authorityUnavailable) =>
            OrganizationGovernanceSettings(
              port: communication.governance,
              sourceRef: fleet.sourceRef,
              name: fleet.name,
              onBack: widget.onBack,
              label: (key) => _text(context, key),
              initialPane: 'overview',
              permissionsGroup: 'mineGroup',
              mainFleet: true,
              identity: (
                callsign: self?.callsign.trim().isNotEmpty == true
                    ? self!.callsign.trim()
                    : null,
                stars: rank == null ? null : 6 - rank,
                position: fleet.officialRankName ?? self?.officialRankName,
                roles: roles,
              ),
              buildExtraRoles: self == null
                  ? null
                  : (authority) => OfficialFleetIdentityRoles(
                      port: communication.governance,
                      authority: authority,
                      memberRef: self.memberRef,
                      fallback: roles,
                    ),
              // Enabling or revoking changes what this page may offer at once.
              onAuthorityRead: authorityRead,
              onAuthorityUnavailable: authorityUnavailable,
              panesBefore: [
                OrganizationGovernancePane(
                  id: 'overview',
                  icon: StandardIconSemantic.dashboard,
                  builder: (select) => _Overview(
                    fleet: fleet,
                    projection: projection,
                    canAnnounce: canAnnounce,
                    canRally: canRally,
                    sharing: sharing != null || privacy != null,
                    select: select,
                  ),
                ),
              ],
              panesAfter: [
                if (privacy != null || sharing != null)
                  OrganizationGovernancePane(
                    id: 'sharing',
                    icon: StandardIconSemantic.verifiedUser,
                    group: 'mineGroup',
                    ownsScroll: privacy != null,
                    confirmLeave: privacy == null
                        ? null
                        : () =>
                              _privacy.currentState?.confirmLeave() ??
                              Future.value(true),
                    builder: (_) {
                      final hangar = sharing == null
                          ? null
                          : _SharingPane(
                              port: sharing,
                              sourceRef: fleet.sourceRef,
                            );
                      return privacy != null
                          ? OrganizationPrivacyPane(
                              key: _privacy,
                              controller: privacy,
                              mainFleet: true,
                              fleet: fleet,
                              hangar: hangar,
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                OrganizationSettingsHeading(
                                  _text(context, 'sharing'),
                                  _text(context, 'sharingHelp'),
                                ),
                                hangar!,
                              ],
                            );
                    },
                  ),
                if (notifications != null)
                  OrganizationGovernancePane(
                    id: 'notifications',
                    icon: StandardIconSemantic.campaign,
                    group: 'mineGroup',
                    ownsScroll: true,
                    confirmLeave: () =>
                        _notifications.currentState?.confirmLeave() ??
                        Future.value(true),
                    builder: (_) => OrganizationNotificationPane(
                      key: _notifications,
                      create: notifications,
                      mainFleet: true,
                    ),
                  ),
                if (canAnnounce)
                  OrganizationGovernancePane(
                    id: 'announcements',
                    icon: StandardIconSemantic.campaign,
                    group: 'teamGroup',
                    builder: (_) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OrganizationSettingsHeading(
                          _text(context, 'announcements'),
                          _text(context, 'announcementsHelp'),
                        ),
                        officialFleetOwnAnnouncementOutcomes(communication),
                        communication.announcement(expanded: true),
                      ],
                    ),
                  ),
                if (canRally)
                  OrganizationGovernancePane(
                    id: 'rally',
                    icon: StandardIconSemantic.event,
                    group: 'teamGroup',
                    builder: (_) => _RallyPane(rally: rally, live: live),
                  ),
                ...governancePanes,
              ],
            ),
      );
    },
  );
}

/// The same start action and rally state as the activity page; the running
/// rally itself stays in the workspace strip above, so it never shows twice.
class _RallyPane extends StatelessWidget {
  const _RallyPane({required this.rally, required this.live});

  final OfficialFleetRallyController rally;
  final bool live;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      OrganizationSettingsHeading(
        _text(context, 'rally'),
        _text(context, live ? 'rallyRunning' : 'rallyHelp'),
      ),
      OfficialFleetRallyStartButton(controller: rally),
    ],
  );
}

class _SharingPane extends StatefulWidget {
  const _SharingPane({required this.port, required this.sourceRef});

  final OrganizationHangarSharingPort port;
  final String sourceRef;

  @override
  State<_SharingPane> createState() => _SharingPaneState();
}

class _SharingPaneState extends State<_SharingPane> {
  late Future<({int shared, int total})?> _summary = _read();
  late StreamSubscription<void> _invalidations;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _invalidations = widget.port.invalidations.listen((_) {
      if (mounted) setState(() => _summary = Future.value(null));
    });
  }

  @override
  void dispose() {
    unawaited(_invalidations.cancel());
    super.dispose();
  }

  Future<({int shared, int total})?> _read() async {
    final port = widget.port, source = widget.sourceRef;
    try {
      final draft = await port.read(source);
      if (draft.sourceRef != source ||
          draft.state != 'available' ||
          !draft.selectionKnown ||
          draft.inventoryState != 'complete') {
        return null;
      }
      final selected = draft.selectedRefs.toSet();
      var page = draft.page;
      var total = 0, shared = 0;
      while (true) {
        for (final ship in page.options.where((ship) => !ship.missing)) {
          total++;
          if (selected.contains(ship.reference)) shared++;
        }
        final next = page.next;
        if (next == null) break;
        if (next <= page.offset) return null;
        if (!mounted || widget.port != port || widget.sourceRef != source) {
          return null;
        }
        page = await port.page(draft.editRef, source, next);
        if (page.offset != next ||
            page.totalOptions != draft.page.totalOptions) {
          return null;
        }
      }
      return (shared: shared, total: total);
    } on Object {
      return null;
    }
  }

  @override
  void didUpdateWidget(_SharingPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port ||
        oldWidget.sourceRef != widget.sourceRef) {
      unawaited(_invalidations.cancel());
      _bind();
      _summary = _read();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _summary,
    builder: (context, snapshot) {
      final summary = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return OrganizationSettingsSurface(
        child: OrganizationSettingsFieldRow(
          title: summary != null
              ? _text(context, 'sharingCount')
                    .replaceAll('{shared}', '${summary.shared}')
                    .replaceAll('{total}', '${summary.total}')
              : null,
          description: _text(context, 'sharingHelp'),
          control: StarBridgeActionButton(
            controlKey: const Key('official-fleet-manage-sharing'),
            kind: StarBridgeActionKind.primary,
            // As from the ships page: a save in flight must not lose its result.
            onActivate: (source) async {
              final saved = await showStarBridgeDialog<bool>(
                context,
                source: source,
                useRootNavigator: false,
                barrierDismissible: false,
                builder: (_) => CommunityHangarSharingDialog.editor(
                  editor: widget.port,
                  sourceRef: widget.sourceRef,
                ),
              );
              if (mounted && saved == true) setState(() => _summary = _read());
            },
            child: Text(_text(context, 'sharingOpen')),
          ),
        ),
      );
    },
  );
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.fleet,
    required this.projection,
    required this.canAnnounce,
    required this.canRally,
    required this.sharing,
    required this.select,
  });

  final OfficialFleetSummary fleet;
  final OfficialFleetProjection projection;
  final bool canAnnounce, canRally, sharing;
  final Future<void> Function(String) select;

  Widget _action(
    BuildContext context,
    String id,
    StandardIconSemantic icon,
    String help,
  ) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        type: MaterialType.transparency,
        child: StarBridgeActionRow(
          controlKey: ValueKey('official-fleet-manage-quick-$id'),
          semanticLabel: _titleOf(context, id),
          onActivate: (_, _) => select(id),
          child: ListTile(
            dense: true,
            leading: StandardIcon(icon, size: 20),
            title: Text(_titleOf(context, id)),
            subtitle: Text(
              help,
              style: TextStyle(color: tokens.colors.textSecondary),
            ),
            shape: organizationSettingsShape(
              border: tokens.surfaces.panel.border,
            ),
          ),
        ),
      ),
    );
  }

  String _titleOf(BuildContext context, String id) => id == 'permissions'
      ? organizationGovernanceText(context, 'fleet.permissions')
      : _text(context, id);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OrganizationSettingsHeading(
        _text(context, 'overview'),
        _text(context, 'overviewHelp'),
      ),
      Text(
        _text(context, 'quickActions'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 12),
      if (canAnnounce)
        _action(
          context,
          'announcements',
          StandardIconSemantic.campaign,
          _text(context, 'announcementsHelp'),
        ),
      if (canRally)
        _action(
          context,
          'rally',
          StandardIconSemantic.event,
          _text(context, 'rallyHelp'),
        ),
      _action(
        context,
        'permissions',
        StandardIconSemantic.adminPanelSettings,
        _text(context, 'permissionsHelp'),
      ),
      if (sharing)
        _action(
          context,
          'sharing',
          StandardIconSemantic.visibility,
          _text(context, 'sharingHelp'),
        ),
      const SizedBox(height: 16),
      Text(
        _text(context, 'fleet'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 12),
      OfficialFleetProfileSection(
        fleet: fleet,
        observedAtUtc: projection.observedAtUtc,
        profileReadState: projection.profileReadState,
        isReading: projection.isProfileReading,
        profileObservedAtUtc: projection.profileObservedAtUtc,
      ),
    ],
  );
}

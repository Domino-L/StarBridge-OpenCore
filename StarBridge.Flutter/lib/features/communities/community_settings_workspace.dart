import '../common/organization_member_management_shell.dart';
import 'community_member_management.dart';
import '../../design_system/icons/standard_icon.dart';

import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_holo_workspace.dart' show communityCanManage;
import 'community_workspace_port.dart';
import 'community_hangar_sharing_port.dart';
import 'community_workspace_image.dart';
import 'community_profile_port.dart';
import 'community_profile_dialog.dart';
import 'community_roles_port.dart';
import '../common/organization_settings_layout.dart';
import 'community_roles_dialog.dart';
import 'community_admissions_port.dart';
import 'community_management_dialog.dart';
import 'community_logs_port.dart';
import 'community_logs_dialog.dart';
import 'community_announcements_port.dart';
import 'community_announcements_dialog.dart';
import '../settings/organization_notification_pane.dart';
import '../settings/organization_notification_leave_guard.dart';
import '../settings/organization_personal_settings.dart';
import '../settings/organization_privacy_pane.dart';

String communitySettingsText(BuildContext context, String key) {
  if (key == memberManagement) return memberManagementText(context, key);
  const copy = <String, (String, String, String)>{
    'title': ('组织设置', '組織設定', 'Organization settings'),
    'back': ('返回组织', '返回組織', 'Back to organization'),
    'reload': ('重新读取概览', '重新讀取概覽', 'Reload overview'),
    'refreshFailed': (
      '暂时无法读取最新概览，请重试。',
      '暫時無法讀取最新概覽，請重試。',
      'Unable to load the latest overview. Please retry.',
    ),
    'overview': ('概览', '概覽', 'Overview'),
    'profile': ('基本资料', '基本資料', 'Basic profile'),
    'discovery': ('招募与公开', '招募與公開', 'Recruitment & visibility'),
    'schedule': ('活动安排', '活動安排', 'Activity schedule'),
    'contacts': ('联系方式', '聯絡方式', 'Contact details'),
    'profileGroup': ('组织资料', '組織資料', 'Organization profile'),
    'teamGroup': ('团队管理', '團隊管理', 'Team management'),
    'mineGroup': ('我自己', '我自己', 'For me'),
    'privacy': ('隐私', '隱私', 'Privacy'),
    'notifications': ('通知', '通知', 'Notifications'),
    'quickActions': ('常用管理', '常用管理', 'Quick actions'),
    'membersHelp': (
      '查看成员并分配角色。',
      '查看成員並分配角色。',
      'View members and assign roles.',
    ),
    'announcementsHelp': (
      '发布通知，管理当前公告与历史公告。',
      '發布通知，管理目前公告與歷史公告。',
      'Publish notices and manage current and past announcements.',
    ),
    'announcements': ('公告中心', '公告中心', 'Announcements'),
    'admissions': ('申请与邀请', '申請與邀請', 'Applications & invites'),
    'roles': ('成员角色', '成員角色', 'Member roles'),
    'advanced': ('高级', '進階', 'Advanced'),
    'danger': ('交接与解散', '交接與解散', 'Transfer & dissolution'),
    'identity': ('组织信息', '組織資訊', 'Organization'),
    'members': ('组织成员', '組織成員', 'Members'),
    'code': ('组织代号', '組織代號', 'Organization code'),
    'description': ('组织简介', '組織簡介', 'Description'),
    'emptyDescription': ('尚未填写组织简介。', '尚未填寫組織簡介。', 'No description yet.'),
    'overviewHelp': (
      '管理组织资料、成员权限与加入方式。',
      '管理組織資料、成員權限與加入方式。',
      'Manage your organization, permissions and joining options.',
    ),
    'profileHelp': (
      '编辑标识、简介、活动安排与联系方式。',
      '編輯標誌、簡介、活動安排與聯絡方式。',
      'Edit branding, description, activity and contacts.',
    ),
    'rolesHelp': (
      '设置成员角色；在成员页分配角色。',
      '設定成員角色；在成員頁分配角色。',
      'Configure roles and permissions; assign them on the members page.',
    ),
    'admissionsHelp': (
      '处理加入申请，生成或撤销邀请码。',
      '處理加入申請，產生或撤銷邀請碼。',
      'Review applications and manage invite codes.',
    ),
    'dangerHelp': (
      '交接或解散会影响整个组织。请核对对象和后果后再确认。',
      '交接或解散會影響整個組織。請核對對象和後果後再確認。',
      'Transfer or dissolution affects the whole organization. Check the target and consequences before confirming.',
    ),
    'openMembers': ('管理成员', '管理成員', 'Manage members'),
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

/// WPF's settings-center structure: persistent categories and an inline editor.
/// All editors keep their existing controllers and write/confirmation contracts.
class CommunitySettingsWorkspace extends StatefulWidget {
  const CommunitySettingsWorkspace({
    required this.port,
    required this.workspace,
    required this.targetRef,
    required this.onMembers,
    this.members,
    required this.dangerActions,
    required this.hasDangerActions,
    this.logo,
    this.images,
    this.logoLoading = false,
    this.logoFailed = false,
    this.contextInvalidations,
    this.onWorkspaceChanged,
    this.onNameConfirmed,
    this.requestedTab,
    super.key,
  });
  final CommunityWorkspacePort port;

  /// A page asked for from outside (the sidebar menu); opened once, when
  /// that page is offered.
  final CommunitySettingsRequest? requestedTab;
  final CommunityWorkspace workspace;
  final String targetRef;
  final Uint8List? logo;

  /// Loaded workspace images by kind (logo, banner, background).
  final Uint8List? Function(String kind)? images;
  final bool logoLoading, logoFailed;
  final Stream<void>? contextInvalidations;
  final ValueChanged<Set<String>>? onWorkspaceChanged;
  final void Function(String code, String name)? onNameConfirmed;
  final VoidCallback onMembers;
  final Widget? members;
  final Widget dangerActions;
  final bool hasDangerActions;

  @override
  State<CommunitySettingsWorkspace> createState() =>
      CommunitySettingsWorkspaceState();
}

/// One request to open a settings page (for example `notifications`), used
/// once by whichever settings page offers it first.
final class CommunitySettingsRequest {
  CommunitySettingsRequest(this.tab);
  final String tab;
  bool taken = false;
}

class CommunitySettingsWorkspaceState
    extends State<CommunitySettingsWorkspace> {
  final _shell = GlobalKey<OrganizationMemberManagementShellState>();
  bool _visited = false;
  String? _initialTab;
  CommunityManagementAccess get _access =>
      CommunityManagementAccess(widget.port, widget.workspace);
  String? _target(String id) => switch (id) {
    'members' when _access.members => 'members',
    'roles' when _access.roles => 'roles',
    'logs' || 'audit' when _access.audit => 'audit',
    _ => null,
  };
  final _profile = GlobalKey<CommunityProfileDialogState>();
  final _roles = GlobalKey<CommunityRolesDialogState>();
  final _admissions = GlobalKey<CommunityManagementDialogState>();
  final _logs = GlobalKey<CommunityLogsDialogState>();
  final _announcements = GlobalKey<CommunityAnnouncementEntryState>();
  String _selected = 'overview';
  bool _switching = false;
  CommunityWorkspace? _summary;
  bool _overviewLoading = false, _overviewFailed = false;
  int _overviewRead = 0;
  String t(String key) => communitySettingsText(context, key);
  OrganizationPersonalSettings? _personal;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _personal = OrganizationPersonalSettings.of(context);
    // On first show nothing can be lost: open the asked page directly.
    if (_offeredRequest() case final id?) {
      _initialTab = _target(id);
      _selected = _initialTab == null ? id : memberManagement;
    }
  }

  @override
  void didUpdateWidget(covariant CommunitySettingsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Already showing: switch through the normal leave confirmation.
    if (_offeredRequest() case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_select(id));
      });
    }
  }

  /// The requested page id when not yet taken and offered here. Either way
  /// the request is used up, so a rebuilt settings page never jumps later
  /// (a page not offered here, e.g. without notification sources, ends it).
  String? _offeredRequest() {
    final request = widget.requestedTab;
    if (request == null || request.taken) return null;
    request.taken = true;
    return _target(request.tab) != null ||
            _sections.any((entry) => entry.$1 == request.tab)
        ? request.tab
        : null;
  }

  static const _profileSections = [
    'profile',
    'discovery',
    'schedule',
    'contacts',
  ];

  Future<bool> confirmLeave() async {
    if (_switching) return false;
    _switching = true;
    try {
      if (!await confirmOrganizationNotificationLeave()) return false;
      for (final guard in [
        _profile.currentState?.confirmLeave,
        _admissions.currentState?.confirmLeave,
        _logs.currentState?.confirmLeave,
        _announcements.currentState?.confirmLeave,
        _roles.currentState?.confirmLeave,
      ]) {
        if (guard != null && !await guard()) return false;
      }
      return true;
    } finally {
      _switching = false;
    }
  }

  Future<void> _select(String id) async {
    final target = _target(id);
    if (target != null) {
      if (_selected != memberManagement &&
          (!await confirmLeave() || !mounted)) {
        return;
      }
      if (_target(id) == null) return;
      setState(() {
        _initialTab = target;
        _selected = memberManagement;
      });
      await _shell.currentState?.select(target);
      return;
    }
    if (id == _selected) {
      if (_profileSections.contains(id)) {
        _profile.currentState?.scrollToSection(_profileSections.indexOf(id));
        setState(() {});
      }
      return;
    }
    if (_profileSections.contains(id) && _profileSections.contains(_selected)) {
      // These categories edit a single shared profile draft. Do not prompt,
      // discard or refetch when moving between its fields.
      if (_switching) return;
    } else if (!await confirmLeave() || !mounted) {
      return;
    }
    setState(() => _selected = id);
  }

  void _workspaceChanged(Set<String> images) {
    _summary = null;
    if (widget.onWorkspaceChanged case final changed?) {
      changed(images);
    } else {
      // Standalone settings also refresh after confirmed writes, not navigation.
      unawaited(_refreshOverview());
    }
  }

  Future<void> _refreshOverview() async {
    final read = ++_overviewRead;
    setState(() {
      _overviewLoading = true;
      _overviewFailed = false;
      _summary = null;
    });
    try {
      final latest = await widget.port.readWorkspace(widget.targetRef, '', 0);
      if (latest.targetRef != widget.targetRef) throw const FormatException();
      if (!mounted || read != _overviewRead) return;
      setState(() => _summary = latest);
    } catch (_) {
      if (mounted && read == _overviewRead) {
        setState(() => _overviewFailed = true);
      }
    } finally {
      if (mounted && read == _overviewRead) {
        setState(() => _overviewLoading = false);
      }
    }
  }

  List<(String, StandardIconSemantic)> get _sections {
    final port = widget.port, access = widget.workspace.access;
    final owner = access['isOwner'] == true;
    return [
      ('overview', StandardIconSemantic.dashboard),
      if (port is CommunityProfilePort &&
          (owner ||
              access['canEditProfile'] == true ||
              access['canEditLogo'] == true ||
              access['canEditBanner'] == true)) ...[
        ('profile', StandardIconSemantic.edit),
        if (owner || access['canEditProfile'] == true) ...[
          ('discovery', StandardIconSemantic.visibility),
          ('schedule', StandardIconSemantic.event),
          ('contacts', StandardIconSemantic.alternateEmail),
        ],
      ],
      // Each page needs its own grant (user report 2026-10-29); reading
      // announcements stays in the activity section for everyone.
      if (port is CommunityAnnouncementsPort &&
          (port as CommunityAnnouncementsPort).announcementsAvailable &&
          (owner || access['canManageAnnouncements'] == true))
        ('announcements', StandardIconSemantic.campaign),
      if (port is CommunityAdmissionsPort &&
          (owner ||
              access['canReviewApplications'] == true ||
              access['canCreateInvite'] == true))
        ('admissions', StandardIconSemantic.personAddAlt),
      if (_access.visible)
        (memberManagement, StandardIconSemantic.adminPanelSettings),
      if (widget.hasDangerActions)
        ('danger', StandardIconSemantic.warningAmber),
      if (_personal?.privacy != null)
        ('privacy', StandardIconSemantic.verifiedUser),
      if (_personal?.notificationSources != null)
        ('notifications', StandardIconSemantic.campaign),
    ];
  }

  Widget _module(String title, Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: context.tokens.surfaces.raised.fill,
      border: Border.all(color: context.tokens.surfaces.panel.border),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
        child,
      ],
    ),
  );

  Widget _overview() {
    if (_overviewLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_overviewFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(t('refreshFailed')),
              const SizedBox(height: 12),
              StarBridgeActionButton(
                controlKey: const Key('settings-overview-reload'),
                onActivate: (_) => _refreshOverview(),
                child: Text(t('reload')),
              ),
            ],
          ),
        ),
      );
    }
    final workspace = _summary ?? widget.workspace;
    final available = _sections.map((entry) => entry.$1).toSet();
    return ListView(
      key: const PageStorageKey('community-settings-overview'),
      padding: const EdgeInsets.all(24),
      children: [
        // A member with nothing to manage is here for their own settings.
        if (communityCanManage(widget.workspace)) ...[
          Text(
            t('quickActions'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            t('overviewHelp'),
            style: TextStyle(color: context.tokens.colors.textSecondary),
          ),
          const SizedBox(height: 24),
        ],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: CommunityWorkspaceImage(
                  bytes: widget.logo ?? widget.images?.call('logo'),
                  loading: widget.logoLoading,
                  loadFailed: widget.logoFailed,
                  icon: StandardIconSemantic.groups,
                  maxWidth: 128,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      workspace.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${workspace.code}  ·  ${t('members')} ${workspace.totalCount}',
                      style: TextStyle(
                        color: context.tokens.colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        for (final action in [
          if (available.contains('profile'))
            ('profile', StandardIconSemantic.edit, 'profile', 'profileHelp'),
          if (_access.members)
            (
              'members',
              StandardIconSemantic.people,
              'openMembers',
              'membersHelp',
            ),
          if (available.contains('admissions'))
            (
              'admissions',
              StandardIconSemantic.personAddAlt,
              'admissions',
              'admissionsHelp',
            ),
          if (_access.roles)
            (
              'roles',
              StandardIconSemantic.adminPanelSettings,
              'roles',
              'rolesHelp',
            ),
          if (available.contains('announcements'))
            (
              'announcements',
              StandardIconSemantic.campaign,
              'announcements',
              'announcementsHelp',
            ),
        ])
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: _quickAction(action.$1, action.$2, action.$3, action.$4),
            ),
          ),
        const SizedBox(height: 28),
        Text(t('description'), style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        StarBridgeExpandableText(
          workspace.description.isEmpty
              ? t('emptyDescription')
              : workspace.description,
          collapsedLines: 3,
          viewportShare: .3,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _quickAction(
    String id,
    StandardIconSemantic icon,
    String title,
    String help,
  ) => Material(
    color: Colors.transparent,
    child: StarBridgeActionRow(
      controlKey: ValueKey('settings-quick-$id'),
      semanticLabel: t(title),
      onActivate: (_, _) => _select(id),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: context.tokens.surfaces.panel.border),
          ),
        ),
        child: Row(
          children: [
            StandardIcon(icon, size: 22, color: context.tokens.colors.accent),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t(title),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(t(help), style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 12),
            const StandardIcon(StandardIconSemantic.chevronRight, size: 18),
          ],
        ),
      ),
    ),
  );

  String? _group(String section) => switch (section) {
    'overview' => null,
    'profile' || 'discovery' || 'schedule' || 'contacts' => 'profileGroup',
    'danger' => 'advanced',
    'privacy' || 'notifications' => 'mineGroup',
    _ => 'teamGroup',
  };

  Widget _content(String selected) => switch (selected) {
    'privacy' => SingleChildScrollView(
      padding: const EdgeInsets.only(top: 24),
      child: OrganizationPrivacyPane(
        controller: _personal!.privacy!,
        communityCode: widget.workspace.code,
        hangarSharing: widget.port is CommunityHangarSharingPort
            ? widget.port as CommunityHangarSharingPort
            : null,
      ),
    ),
    'notifications' => SingleChildScrollView(
      child: OrganizationNotificationPane(
        create: _personal!.notificationSources!,
        communityCode: widget.workspace.code,
      ),
    ),
    'profile' ||
    'discovery' ||
    'schedule' ||
    'contacts' => CommunityProfileDialog(
      key: _profile,
      embedded: true,
      sectionIndex: _profileSections.indexOf(selected),
      onSectionChanged: (index) =>
          setState(() => _selected = _profileSections[index]),
      port: widget.port as CommunityProfilePort,
      targetRef: widget.targetRef,
      logoBytes: widget.logo ?? widget.images?.call('logo'),
      bannerBytes: widget.images?.call('banner'),
      backgroundBytes: widget.images?.call('background'),
      onNameConfirmed: widget.onNameConfirmed,
      onSaved: (fields) {
        _workspaceChanged({
          if (fields.contains('logoImageData')) 'logo',
          if (fields.contains('bannerImageData') ||
              fields.contains('clearBannerImage'))
            'banner',
          if (fields.contains('backgroundImageData') ||
              fields.contains('clearBackgroundImage'))
            'background',
        });
      },
    ),
    memberManagement => Padding(
      padding: const EdgeInsets.only(top: 16, left: 16, right: 16),
      child: OrganizationMemberManagementShell(
        key: _shell,
        initial: _initialTab,
        confirmLeave: confirmLeave,
        tabs: [
          if (_access.members)
            MemberManagementTab(
              'members',
              (_) =>
                  widget.members ??
                  Center(
                    child: StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: (_) => widget.onMembers(),
                      child: Text(t('openMembers')),
                    ),
                  ),
              bounded: true,
            ),
          if (_access.roles)
            MemberManagementTab(
              'roles',
              (_) => CommunityRolesDialog(
                key: _roles,
                embedded: true,
                activityWorkspace: widget.workspace,
                port: widget.port as CommunityRolesPort,
                targetRef: widget.targetRef,
                onSaved: () {
                  _workspaceChanged({});
                },
              ),
              bounded: true,
            ),
          if (_access.audit)
            MemberManagementTab(
              'audit',
              (_) => CommunityLogsDialog(
                key: _logs,
                embedded: true,
                port: widget.port as CommunityLogsPort,
                targetRef: widget.targetRef,
                contextInvalidations: widget.contextInvalidations,
              ),
              bounded: true,
            ),
        ],
      ),
    ),
    'admissions' => CommunityManagementDialog(
      key: _admissions,
      embedded: true,
      port: widget.port as CommunityAdmissionsPort,
      targetRef: widget.targetRef,
      name: widget.workspace.name,
      onMembersChanged: () {
        _workspaceChanged({});
      },
      initialSection:
          widget.workspace.access['canReviewApplications'] == true ||
              widget.workspace.access['isOwner'] == true
          ? 'applications'
          : 'invites',
    ),
    'announcements' => CommunityAnnouncementEntry(
      key: _announcements,
      embedded: true,
      port: widget.port as CommunityAnnouncementsPort,
      targetRef: widget.targetRef,
    ),
    'danger' => ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(t('danger'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Text(
          t('dangerHelp'),
          style: TextStyle(color: context.tokens.colors.textSecondary),
        ),
        const SizedBox(height: 24),
        _module(t('advanced'), widget.dangerActions),
      ],
    ),
    _ => _overview(),
  };

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    final selected = sections.any((entry) => entry.$1 == _selected)
        ? _selected
        : 'overview';
    if (selected != _selected) _selected = selected;
    if (!_access.visible) {
      _visited = false;
      _initialTab = null;
    }
    if (selected == memberManagement) _visited = true;
    return OrganizationSettingsLayout(
      sections: [
        for (final entry in sections)
          (id: entry.$1, icon: entry.$2, group: _group(entry.$1)),
      ],
      label: t,
      selected: selected,
      onSelected: _select,
      content: IndexedStack(
        index: selected == memberManagement ? 1 : 0,
        sizing: StackFit.expand,
        children: [
          if (selected != memberManagement)
            _content(selected)
          else
            const SizedBox.shrink(),
          if (_visited)
            TickerMode(
              enabled: selected == memberManagement,
              child: _content(memberManagement),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_scope.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_choice_navigation.dart';
import '../settings/organization_notification_leave_guard.dart';
import 'organization_holo_choice.dart';

const memberManagement = 'memberManagement';

String memberManagementText(BuildContext context, String key) {
  const copy = {
    memberManagement: ('成员管理', '成員管理', 'Member management'),
    'members': ('成员', '成員', 'Members'),
    'roles': ('角色', '角色', 'Roles'),
    'ranks': ('星级权限', '星級權限', 'Rank permissions'),
    'activity': ('活动权限', '活動權限', 'Activity permissions'),
    'unsaved': (
      '放弃未保存的权限修改？',
      '放棄未儲存的權限修改？',
      'Discard unsaved permission changes?',
    ),
    'stay': ('继续编辑', '繼續編輯', 'Keep editing'),
    'discard': ('放弃修改', '放棄修改', 'Discard changes'),
    'audit': ('操作记录', '操作記錄', 'Audit log'),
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

typedef MemberPageBuilder = Widget Function(bool selected);

class MemberManagementTab {
  const MemberManagementTab(
    this.id,
    this.build, {
    this.bounded = false,
    String? slot,
  }) : slot = slot ?? id;
  final String id;
  // Fleet members and templates share one controller and pending writes.
  final String slot;
  final MemberPageBuilder build;
  final bool bounded;
}

class OrganizationMemberManagementShell extends StatefulWidget {
  const OrganizationMemberManagementShell({
    required this.tabs,
    this.initial,
    this.confirmLeave,
    super.key,
  });
  final List<MemberManagementTab> tabs;
  final String? initial;
  final Future<bool> Function()? confirmLeave;
  @override
  State<OrganizationMemberManagementShell> createState() =>
      OrganizationMemberManagementShellState();
}

class OrganizationMemberManagementShellState
    extends State<OrganizationMemberManagementShell> {
  late String _selected = widget.initial ?? widget.tabs.first.id;
  final _visited = <String, String>{};
  bool _switching = false;

  @override
  void didUpdateWidget(OrganizationMemberManagementShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.tabs.map((t) => t.id).toSet();
    _visited.removeWhere((_, id) => !ids.contains(id));
    if (!ids.contains(_selected)) {
      final index = oldWidget.tabs.indexWhere((t) => t.id == _selected);
      _selected =
          oldWidget.tabs
              .skip(index + 1)
              .where((t) => ids.contains(t.id))
              .firstOrNull
              ?.id ??
          widget.tabs.first.id;
    }
  }

  Future<void> select(String id) async {
    if (_switching || id == _selected || !widget.tabs.any((t) => t.id == id)) {
      return;
    }
    _switching = true;
    try {
      if (!await (widget.confirmLeave ??
          confirmOrganizationNotificationLeave)()) {
        return;
      }
      if (mounted && widget.tabs.any((t) => t.id == id)) {
        setState(() => _selected = id);
      }
    } finally {
      _switching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final current =
        tabs.where((t) => t.id == _selected).firstOrNull ?? tabs.first;
    _selected = current.id;
    _visited[current.slot] = current.id;
    final pages = tabs.where((t) => _visited[t.slot] == t.id).toList();
    final active = TickerMode.valuesOf(context).enabled;
    String text(String id) => memberManagementText(context, id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (MediaQuery.sizeOf(context).width >= 760)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 28),
                child: Text(
                  text(memberManagement),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            Flexible(
              child: StarBridgeChoiceNavigation(
                key: const Key('member-mgmt-tabs'),
                faceBuilder: organizationHoloNavigationFace,
                selected: _selected,
                onSelected: select,
                choices: [
                  for (final t in tabs)
                    StarBridgeNavigationChoice(
                      id: t.id,
                      label: text(t.id),
                      controlKey: ValueKey('member-mgmt-tab-${t.id}'),
                      child: Text(text(t.id)),
                    ),
                ],
              ),
            ),
          ],
        ),
        const Divider(height: 16),
        Expanded(
          child: IndexedStack(
            key: const Key('member-mgmt-content'),
            sizing: StackFit.expand,
            index: pages.indexOf(current),
            children: [
              for (final tab in pages)
                TickerMode(
                  key: ValueKey(tab.slot),
                  enabled: tab == current,
                  child: tab.bounded
                      ? tab.build(active && tab == current)
                      : SingleChildScrollView(
                          primary: false,
                          child: tab.build(active && tab == current),
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<bool> confirmPermissionDiscard(BuildContext context) async {
  String text(String key) => memberManagementText(context, key);
  return await showOwnedDialog<bool>(
        context: context,
        builder: (_) => StarBridgeAlertDialog(
          title: text('unsaved'),
          actions: [
            StarBridgeDialogAction.close(
              label: text('stay'),
              result: false,
              kind: StarBridgeActionKind.secondary,
            ),
            StarBridgeDialogAction.close(
              label: text('discard'),
              result: true,
              kind: StarBridgeActionKind.primary,
            ),
          ],
        ),
      ) ==
      true;
}

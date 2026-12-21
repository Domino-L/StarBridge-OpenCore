import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'notification_settings_models.dart';
import 'player_activity_copy.dart';
import 'player_activity_picker.dart';
import 'v2/settings_layout.dart';

class ActivityRows extends StatefulWidget {
  const ActivityRows({
    required this.activity,
    required this.editable,
    required this.save,
    this.reloadDirectory,
    super.key,
  });
  final PlayerActivityNotificationSettings activity;
  final bool editable;
  final Future<bool> Function(PlayerActivityNotificationSettings) save;
  final VoidCallback? reloadDirectory;

  @override
  State<ActivityRows> createState() => _ActivityRowsState();
}

class _ActivityRowsState extends State<ActivityRows> {
  (ActivityTargetKind, String?)? open;
  StarBridgeDialogRoute<void>? picker;

  @override
  void dispose() {
    retireStarBridgeDialog(picker);
    super.dispose();
  }

  Future<bool> change(ActivityTargetRule row, ActivityTargetRule? next) {
    final activity = widget.activity;
    return widget.save(
      activity.withRows([
        for (final item in activity.rows)
          if (item.identity != row.identity) item else ?next,
      ]),
    );
  }

  Future<bool> add(ActivityTargetKind kind, [String? id]) {
    if (!mounted || !widget.editable) return Future.value(false);
    final activity = widget.activity;
    if (activity.rows.any((row) => row.identity == (kind, id))) {
      return Future.value(false);
    }
    final inherited = switch (kind) {
      ActivityTargetKind.organization => ActivityTargetKind.allOrganizations,
      ActivityTargetKind.person => ActivityTargetKind.allFriends,
      _ => null,
    };
    final events =
        activity.rows
            .where((row) => row.kind == inherited)
            .firstOrNull
            ?.events ??
        activity.legacyEvents;
    return widget.save(
      activity.withRows([
        ...activity.rows,
        ActivityTargetRule(kind, id: id, enabled: true, events: events),
      ]),
    );
  }

  Future<void> pick(
    InteractionSource source,
    ActivityTargetKind kind,
    Map<String, ActivityChoice> choices,
  ) async {
    if (picker != null) return;
    final added = {
      for (final row in widget.activity.rows)
        if (row.kind == kind) row.id!,
    };
    await showStarBridgeDialog<void>(
      context,
      source: source,
      onRouteCreated: (route) => picker = route,
      builder: (_) => PlayerActivityPicker(
        organizations: kind == ActivityTargetKind.organization,
        choices: choices.values.toList(),
        added: added,
        add: (id) => add(kind, id),
      ),
    );
    picker = null;
  }

  @override
  Widget build(BuildContext context) {
    final activity = widget.activity;
    final rows = activity.rows;
    final orgs = activity.directory.organizations;
    final friends = activity.directory.friends;
    final separate = rows
        .where(
          (r) =>
              r.kind == ActivityTargetKind.organization &&
              orgs?.containsKey(r.id) == true,
        )
        .length;
    final c = PlayerActivityCopy(Localizations.localeOf(context));
    final t = context.tokens;
    final strings = AppStrings.of(context);
    final active = widget.editable;
    final unavailable = c('名单暂不可用', '名單暫時無法使用', 'List unavailable');
    Widget target(ActivityTargetRule row) {
      final choice = (row.kind == ActivityTargetKind.person
          ? friends
          : orgs)?[row.id];
      final (title, detail, key) = switch (row.kind) {
        ActivityTargetKind.allFriends => (
          c('所有好友', '所有好友', 'All friends'),
          friends == null
              ? unavailable
              : c(
                  '${friends.length} 人',
                  '${friends.length} 人',
                  friends.length == 1
                      ? '1 friend'
                      : '${friends.length} friends',
                ),
          'friends',
        ),
        ActivityTargetKind.allOrganizations => (
          c('所有组织成员', '所有組織成員', 'All organization members'),
          orgs == null ? unavailable : c.organizations(orgs.length, separate),
          'fleet',
        ),
        ActivityTargetKind.officialFleet => (
          strings.text('settings.notification.activity.audience.officialFleet'),
          '',
          'official-fleet',
        ),
        ActivityTargetKind.currentRoom => (
          c.room,
          c('在房间里时生效', '在房間裡時生效', 'Only while in a room'),
          'room',
        ),
        ActivityTargetKind.organization => (
          choice?.name ?? c('组织暂不可用', '組織暫時無法使用', 'Organization unavailable'),
          [
            c('组织', '組織', 'Organization'),
            if (choice?.memberCount case final count?) c.members(count),
          ].join(' · '),
          'org-${row.id}',
        ),
        ActivityTargetKind.person => (
          choice?.name ?? c('好友暂不可用', '好友暫時無法使用', 'Friend unavailable'),
          c.friend,
          'person-${row.id}',
        ),
      };
      final expanded = open == row.identity;
      return SettingsRow(
        key: ValueKey(row.identity),
        title: title,
        hint: detail.isEmpty ? c.summary(row) : '$detail · ${c.summary(row)}',
        hintMaxLines: 1,
        onActivate: (_) =>
            setState(() => open = expanded ? null : row.identity),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Points up while the row is open, like other unfolding rows.
            AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 150),
              child: StarBridgeIcon(
                StarBridgeIconSemantic.menuDown,
                size: 20,
                color: t.colors.textSecondary,
              ),
            ),
            SizedBox(width: t.space.md),
            StarBridgeSwitch(
              controlKey: Key('notification-activity-$key'),
              label: title,
              value: row.enabled,
              onChanged: active
                  ? (v) => change(row, row.copyWith(enabled: v))
                  : null,
            ),
          ],
        ),
        below: !expanded
            ? null
            : Wrap(
                spacing: t.space.xl,
                runSpacing: t.space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final event in ActivityEvent.values)
                    // Plain checkbox + label, like the other v2 rows: the
                    // focus corners belong to the focused box only. The
                    // 40-wide box overhangs so the tick lines up with the
                    // row title above.
                    StarBridgeCheckboxTile(
                      controlKey: Key(
                        'notification-activity-$key-${event.name}',
                      ),
                      label: c.event(event),
                      value: row.events.contains(event),
                      rowBuilder: (control) => Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 32,
                            child: OverflowBox(
                              maxWidth: 40,
                              maxHeight: 40,
                              child: control,
                            ),
                          ),
                          SizedBox(width: t.space.sm),
                          Text(c.event(event)),
                        ],
                      ),
                      onChanged: active
                          ? (on) {
                              final events = {...row.events};
                              if (on) {
                                events.add(event);
                              } else {
                                events.remove(event);
                              }
                              change(row, row.copyWith(events: events));
                            }
                          : null,
                    ),
                  if (row.kind.removable)
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: active
                          ? (_) async {
                              if (await change(row, null) &&
                                  mounted &&
                                  open == row.identity) {
                                setState(() => open = null);
                              }
                            }
                          : null,
                      child: Text(c('移除', '移除', 'Remove')),
                    ),
                ],
              ),
      );
    }

    final missing = [
      if (orgs == null) c('组织', '組織', 'Organization'),
      if (friends == null) c('好友', '好友', 'Friend'),
    ].join(c('和', '和', ' and '));
    return SettingsGroup(
      title: strings.text('settings.notification.v2.activity'),
      footnote: c(
        '点一行选择要提醒的变化，右边的开关决定这一行提不提醒。单独添加的组织和好友按各自那一行提醒。',
        '點一行選擇要提醒的變化，右邊的開關決定這一行提不提醒。單獨新增的組織和好友按各自那一行提醒。',
        'Click a row to choose which changes to notify about. The switch turns that row on or off. Organizations and friends you add use their own row.',
      ),
      rows: [
        for (final row in rows) target(row),
        SettingsRow(
          title: c('单独添加', '單獨新增', 'Add separately'),
          hint: c(
            '给某个组织、当前房间成员或某个好友单独设置',
            '為某個組織、目前房間成員或某個好友單獨設定',
            'Set an organization, current room members or a friend on its own',
          ),
          trailing: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: c.english ? 360 : 320),
            child: Wrap(
              spacing: t.space.sm,
              runSpacing: t.space.xs,
              children: [
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: active && orgs != null
                      ? (source) =>
                            pick(source, ActivityTargetKind.organization, orgs)
                      : null,
                  child: Text(c.org),
                ),
                if (!rows.any(
                  (row) => row.kind == ActivityTargetKind.currentRoom,
                ))
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate: active
                        ? (_) => add(ActivityTargetKind.currentRoom)
                        : null,
                    child: Text(c.room),
                  ),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: active && friends != null
                      ? (source) =>
                            pick(source, ActivityTargetKind.person, friends)
                      : null,
                  child: Text(c.person),
                ),
              ],
            ),
          ),
          below: missing.isEmpty
              ? null
              : Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: t.space.sm,
                  children: [
                    Text(
                      c(
                        '$missing名单暂时读不到，点「刷新名单」再试。',
                        '$missing名單暫時讀不到，點「重新整理名單」再試。',
                        '$missing list could not be loaded. Use Refresh lists to try again.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: t.colors.textSecondary),
                    ),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: widget.reloadDirectory == null
                          ? null
                          : (_) => widget.reloadDirectory!(),
                      child: Text(c('刷新名单', '重新整理名單', 'Refresh lists')),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

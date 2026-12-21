import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'v2/settings_layout.dart';
import 'notification_settings_models.dart';
import 'player_activity_rows.dart';

class PlayerActivityNotificationPanel extends StatelessWidget {
  const PlayerActivityNotificationPanel({
    required this.settings,
    required this.enabled,
    required this.onSave,
    this.communityAudienceLabel,
    this.reloadDirectory,
    this.connectedRows = const [],
    super.key,
  });

  final String? communityAudienceLabel;
  final VoidCallback? reloadDirectory;
  final List<Widget> connectedRows;
  final NotificationSettingsValue settings;
  final bool enabled;
  final Future<bool> Function(NotificationSettingsValue settings) onSave;

  @override
  Widget build(BuildContext context) {
    final activity = settings.playerActivity;
    final tokens = context.tokens;
    final locale = Localizations.localeOf(context);
    final en = locale.languageCode == 'en';
    final tw = locale.countryCode == 'TW' || locale.scriptCode == 'Hant';

    String t(String key) =>
        AppStrings.of(context).text('settings.notification.$key');
    final perTarget = activity.targetRules != null;
    String copy(String cn, String traditional, String english) => en
        ? english
        : tw
        ? traditional
        : cn;
    Widget toggle(
      String id,
      String key,
      bool value,
      PlayerActivityNotificationSettings Function(bool) update, {
      bool master = false,
    }) {
      final active = enabled && (master || activity.enabled);
      final (title, hint) = switch (perTarget ? key : '') {
        'backgroundOnly' => (
          copy(
            '只在星海舰桥位于后台时弹出',
            '只在星海艦橋位於背景時彈出',
            'Only when StarBridge is in the background',
          ),
          copy(
            '正在查看星海舰桥时不再重复弹出',
            '正在查看星海艦橋時不再重複彈出',
            'Skip pop-ups while you are viewing StarBridge',
          ),
        ),
        'reduceInGame' => (
          copy('游戏中改在浮层里提醒', '遊戲中改在浮層裡提醒', 'Use the overlay in game'),
          copy(
            '开着游戏内浮层时不弹桌面提醒，改在浮层里显示',
            '開著遊戲內浮層時不彈桌面提醒，改在浮層裡顯示',
            'When the in-game overlay is on, show notifications there instead of on the desktop',
          ),
        ),
        _ => (t('activity.$key.title'), t('activity.$key.description')),
      };
      return SettingsRow(
        title: title,
        hint: hint,
        enabled: active,
        trailing: StarBridgeSwitch(
          controlKey: Key('notification-$id'),
          label: title,
          value: value,
          onChanged: active
              ? (v) => onSave(settings.copyWith(playerActivity: update(v)))
              : null,
        ),
      );
    }

    final preview = SettingsRow(
      title: t('preview.example'),
      below: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              key: const Key('player-activity-card-preview'),
              width: 344,
              padding: EdgeInsets.all(tokens.space.md),
              decoration: BoxDecoration(
                color: tokens.surfaces.ground.fill,
                gradient: LinearGradient(
                  colors: [
                    tokens.colors.success,
                    tokens.colors.success,
                    tokens.surfaces.ground.fill,
                    tokens.surfaces.ground.fill,
                  ],
                  stops: const [0, 0.009, 0.009, 1],
                ),
                borderRadius: tokens.shape.small,
                border: Border.all(color: tokens.surfaces.panel.border),
              ),
              child: Row(
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.friends,
                    size: 36,
                    color: tokens.colors.textSecondary,
                  ),
                  SizedBox(width: tokens.space.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          en
                              ? 'Test player'
                              : tw
                              ? '測試玩家'
                              : '测试玩家',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        Text(
                          en
                              ? 'Started playing Star Citizen'
                              : tw
                              ? '開始遊玩星際公民'
                              : '开始游玩星际公民',
                          style: TextStyle(color: tokens.colors.success),
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                        ),
                        Text(
                          en
                              ? 'Friend · Example Fleet member · Same room'
                              : tw
                              ? '好友 · 範例組織成員 · 同房間'
                              : '好友 · 示例组织成员 · 同房间',
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: tokens.space.sm),
          Text(
            en
                ? 'The card goes away after a moment and does not block the mouse.'
                : tw
                ? '卡片稍後消失，不影響滑鼠操作。'
                : '卡片稍后消失，不影响鼠标操作。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
    final rows = <Widget>[
      if (!perTarget) preview,
      toggle(
        'player-activity-enabled',
        'enabled',
        activity.enabled,
        (v) => activity.copyWith(enabled: v),
        master: true,
      ),
      if (!perTarget) ...[
        _ActivityGroup(
          titleKey: 'settings.notification.activity.audiences.title',
          descriptionKey:
              'settings.notification.activity.audiences.description',
          child: _ToggleGrid(
            children: [
              _CompactToggle(
                settingKey: const Key('notification-activity-fleet'),
                icon: StarBridgeIconSemantic.officialFleet,
                titleKey:
                    'settings.notification.activity.audience.organization',
                titleOverride: communityAudienceLabel,
                value: activity.includeOrganization,
                enabled: enabled && activity.enabled,
                color: tokens.domainColors
                    .resolve(DomainColorRole.command)
                    .foreground,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(
                      includeOrganization: value,
                    ),
                  ),
                ),
              ),
              if (activity.includeOfficialFleet case final bool includeFleet)
                _CompactToggle(
                  settingKey: const Key('notification-activity-official-fleet'),
                  icon: StarBridgeIconSemantic.officialFleet,
                  titleKey:
                      'settings.notification.activity.audience.officialFleet',
                  value: includeFleet,
                  enabled: enabled && activity.enabled,
                  color: tokens.domainColors
                      .resolve(DomainColorRole.command)
                      .foreground,
                  onChanged: (value) => onSave(
                    settings.copyWith(
                      playerActivity: activity.copyWith(
                        includeOfficialFleet: value,
                      ),
                    ),
                  ),
                ),
              _CompactToggle(
                settingKey: const Key('notification-activity-friends'),
                icon: StarBridgeIconSemantic.friends,
                titleKey: 'settings.notification.activity.audience.friends',
                value: activity.includeFriends,
                enabled: enabled && activity.enabled,
                color: tokens.colors.info,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(includeFriends: value),
                  ),
                ),
              ),
              _CompactToggle(
                settingKey: const Key('notification-activity-room'),
                icon: StarBridgeIconSemantic.room,
                titleKey: 'settings.notification.activity.audience.room',
                value: activity.includeCurrentRoom,
                enabled: enabled && activity.enabled,
                color: tokens.colors.success,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(
                      includeCurrentRoom: value,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        _ActivityGroup(
          titleKey: 'settings.notification.activity.events.title',
          descriptionKey: 'settings.notification.activity.events.description',
          child: _ToggleGrid(
            children: [
              _CompactToggle(
                settingKey: const Key('notification-activity-online'),
                icon: StarBridgeIconSemantic.connected,
                titleKey: 'settings.notification.activity.event.online',
                value: activity.notifyOnline,
                enabled: enabled && activity.enabled,
                color: tokens.colors.info,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(notifyOnline: value),
                  ),
                ),
              ),
              _CompactToggle(
                settingKey: const Key('notification-activity-offline'),
                icon: StarBridgeIconSemantic.disconnected,
                titleKey: 'settings.notification.activity.event.offline',
                value: activity.notifyOffline,
                enabled: enabled && activity.enabled,
                color: tokens.colors.offline,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(notifyOffline: value),
                  ),
                ),
              ),
              _CompactToggle(
                settingKey: const Key('notification-activity-game-start'),
                icon: StarBridgeIconSemantic.statusGame,
                titleKey: 'settings.notification.activity.event.gameStart',
                value: activity.notifyGameStarted,
                enabled: enabled && activity.enabled,
                color: tokens.colors.success,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(notifyGameStarted: value),
                  ),
                ),
              ),
              _CompactToggle(
                settingKey: const Key('notification-activity-game-stop'),
                icon: StarBridgeIconSemantic.statusGame,
                titleKey: 'settings.notification.activity.event.gameStop',
                value: activity.notifyGameStopped,
                enabled: enabled && activity.enabled,
                color: tokens.colors.warning,
                onChanged: (value) => onSave(
                  settings.copyWith(
                    playerActivity: activity.copyWith(notifyGameStopped: value),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      toggle(
        'activity-background-only',
        'backgroundOnly',
        activity.backgroundOnly,
        (v) => activity.copyWith(backgroundOnly: v),
      ),
      toggle(
        'activity-reduce-in-game',
        'reduceInGame',
        activity.reduceInGame,
        (v) => activity.copyWith(reduceInGame: v),
      ),
      if (perTarget) preview,
      ...connectedRows,
    ];
    const panelKey = Key('notification-player-activity-panel');
    if (!perTarget) {
      return SettingsGroup(key: panelKey, title: t('v2.activity'), rows: rows);
    }
    return Column(
      key: panelKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActivityRows(
          activity: activity,
          editable: enabled && activity.enabled,
          reloadDirectory: enabled ? reloadDirectory : null,
          save: (next) => onSave(settings.copyWith(playerActivity: next)),
        ),
        SizedBox(height: tokens.space.xl),
        SettingsGroup(
          title: copy('什么时候弹出', '什麼時候彈出', 'When to show notifications'),
          rows: rows,
        ),
      ],
    );
  }
}

class _ActivityGroup extends StatelessWidget {
  const _ActivityGroup({
    required this.titleKey,
    required this.descriptionKey,
    required this.child,
  });

  final String titleKey;
  final String descriptionKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);

    return SettingsRow(
      title: strings.text(titleKey),
      hint: strings.text(descriptionKey),
      below: child,
    );
  }
}

class _ToggleGrid extends StatelessWidget {
  const _ToggleGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 860
            ? 4
            : constraints.maxWidth >= 470
            ? 2
            : 1;
        final gap = tokens.space.xs;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

class _CompactToggle extends StatelessWidget {
  const _CompactToggle({
    required this.settingKey,
    required this.icon,
    required this.titleKey,
    this.titleOverride,
    required this.value,
    required this.enabled,
    required this.color,
    required this.onChanged,
  });

  final String? titleOverride;
  final Key settingKey;
  final StarBridgeIconSemantic icon;
  final String titleKey;
  final bool value;
  final bool enabled;
  final Color color;
  final Future<bool> Function(bool value) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final title = titleOverride ?? strings.text(titleKey);
    return Material(
      color: value ? color.withValues(alpha: 0.09) : tokens.surfaces.panel.fill,
      borderRadius: tokens.shape.small,
      child: StarBridgeSwitch.tile(
        value: value,
        label: title,
        controlKey: settingKey,
        onChanged: enabled
            ? (next) {
                onChanged(next);
              }
            : null,
        rowBuilder: (control) => Container(
          padding: EdgeInsets.all(tokens.space.sm),
          decoration: BoxDecoration(
            border: Border.all(
              color: value
                  ? color.withValues(alpha: 0.55)
                  : tokens.surfaces.panel.border,
              width: tokens.stroke.hairline,
            ),
            borderRadius: tokens.shape.small,
          ),
          child: Row(
            children: [
              StarBridgeIcon(
                icon,
                size: tokens.icons.medium,
                color: enabled ? color : tokens.colors.textDisabled,
              ),
              SizedBox(width: tokens.space.xs),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              control,
            ],
          ),
        ),
      ),
    );
  }
}

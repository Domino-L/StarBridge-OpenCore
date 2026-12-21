import '../../design_system/interaction/starbridge_select_form_field.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_switch.dart';

import 'notification_save_queue.dart';
import 'v2/settings_layout.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../notifications/starbridge_notification_toast.dart';
import 'notification_settings_common.dart';
import 'notification_settings_models.dart';
import '../../platform/host/desktop_notification_port.dart';
import 'desktop_notification_test_button.dart';
import '../tools/key_bindings_port.dart';

class NotificationChannelPanel extends StatelessWidget {
  const NotificationChannelPanel({
    required this.settings,
    required this.enabled,
    required this.onSave,
    this.showSound = true,
    this.desktop,
    this.onPreviewRally,
    this.keyBindings,
    super.key,
  });

  final NotificationSettingsValue settings;
  final bool showSound;
  final DesktopNotificationPort? desktop;
  // Shows a sample rally alert; null when the Host cannot.
  final Future<void> Function()? onPreviewRally;
  final KeyBindingsPort? keyBindings;
  final bool enabled;
  final Future<bool> Function(NotificationSettingsValue settings) onSave;

  @override
  Widget build(BuildContext context) {
    final channels = settings.channels;
    final strings = AppStrings.of(context);
    final tokens = context.tokens;

    final showDirectMessage =
        !settings.localInAppOnly || settings.directMessageDeliveryAvailable;
    final showTrade =
        !settings.localInAppOnly || settings.tradeDeliveryAvailable;

    String t(String key) => strings.text('settings.notification.$key');
    final queue = NotificationSaveScope.of(context);
    bool live(String id) => enabled && queue?.pending(id) != true;
    Future<bool> edit(String id, NotificationEdit change) =>
        saveNotificationField(context, id, settings, onSave, change);
    Widget toggle(
      String id,
      String title,
      String hint,
      bool value,
      NotificationChannelSettings Function(NotificationChannelSettings, bool)
      apply, {
      bool available = true,
      Widget? below,
    }) {
      final active = available && live(id);
      return SettingsRow(
        id: id,
        title: t(title),
        hint: t(hint),
        enabled: active,
        below: below,
        trailing: StarBridgeSwitch(
          label: t(title),
          controlKey: Key(id),
          value: value,
          onChanged: active
              ? (v) =>
                    edit(id, (s) => s.copyWith(channels: apply(s.channels, v)))
              : null,
        ),
      );
    }

    final local = settings.localInAppOnly;
    final windows = !local || settings.desktopDeliveryAvailable;
    final childEnabled =
        channels.windowsDesktopEnabled && live('notification-channel-windows');
    final methods = SettingsGroup(
      key: const Key('notification-channel-panel'),
      title: t('v2.methods'),
      footnote: t('v2.history'),
      rows: [
        if (windows) ...[
          toggle(
            'notification-channel-windows',
            'channels.windows.title',
            local ? 'local.windowsDescription' : 'v2.desktopHint',
            channels.windowsDesktopEnabled,
            (c, v) => c.copyWith(windowsDesktopEnabled: v),
            below: channels.windowsDesktopEnabled
                ? null
                : Text(
                    t('channels.windows.recommended'),
                    key: const Key('notification-recommended'),
                  ),
          ),
          if (showDirectMessage || showTrade)
            Padding(
              key: const Key('notification-desktop-child'),
              padding: EdgeInsetsDirectional.only(start: tokens.space.lg),
              child: Column(
                children: [
                  if (showDirectMessage)
                    toggle(
                      'notification-channel-direct-message',
                      'v2.dm',
                      'channels.directMessage.description',
                      channels.directMessageWindowsEnabled,
                      (c, v) => c.copyWith(directMessageWindowsEnabled: v),
                      available: childEnabled,
                    ),
                  if (showTrade && showDirectMessage)
                    const Divider(height: 1, indent: 14, endIndent: 14),
                  if (showTrade)
                    toggle(
                      'notification-channel-trade',
                      'v2.trade',
                      'channels.trade.description',
                      channels.tradeWindowsEnabled,
                      (c, v) => c.copyWith(tradeWindowsEnabled: v),
                      available: childEnabled,
                    ),
                ],
              ),
            ),
        ],
        if (!local || settings.overlayDeliveryAvailable)
          toggle(
            'notification-channel-overlay',
            'v2.overlay',
            local ? 'local.overlayDescription' : 'channels.overlay.description',
            channels.overlayEnabled,
            (c, v) => c.copyWith(overlayEnabled: v),
          ),
        if (local)
          toggle(
            'notification-channel-in-app',
            'local.enabled',
            'local.enabledDescription',
            channels.inAppEnabled,
            (c, v) => c.copyWith(inAppEnabled: v),
          ),
        SettingsRow(
          title: t('channels.position.label'),
          id: 'notification-desktop-position',
          enabled: live('position'),
          trailing: SizedBox(
            key: const Key('notification-desktop-position'),
            width: 165,
            child: StarBridgeSelectFormField<DesktopNotificationPosition>(
              identity: 'notification-desktop-position',
              controlKey: const Key('notification-desktop-position-control'),
              key: ValueKey((
                channels.desktopPosition,
                queue?.reverts('position'),
              )),
              initialValue: channels.desktopPosition,
              isExpanded: true,
              semanticLabel: t('channels.position.label'),
              items: [
                for (final p in DesktopNotificationPosition.values)
                  DropdownMenuItem(
                    value: p,
                    child: Text(strings.text(_positionKey(p))),
                  ),
              ],
              onChanged: !live('position')
                  ? null
                  : (p) {
                      if (p != null && p != channels.desktopPosition) {
                        edit(
                          'position',
                          (s) => s.copyWith(
                            channels: s.channels.copyWith(desktopPosition: p),
                          ),
                        );
                      }
                    },
            ),
          ),
        ),
        SettingsRow(
          key: const Key('notification-preview-panel'),
          title: t('v2.preview'),
          enabled: live('preview'),
          hintKey: const Key('notification-preview-example'),
          hint: t(switch (settings.previewMode) {
            NotificationPreviewMode.fullContent =>
              local ? 'local.fullBody' : 'test.body',
            NotificationPreviewMode.sourceOnly => 'local.sourceBody',
            NotificationPreviewMode.hiddenDetails => 'local.hiddenBody',
          }).replaceAll('{invitations}', '1').replaceAll('{applications}', '2'),
          below:
              local &&
                  settings.previewMode != NotificationPreviewMode.hiddenDetails
              ? Text(
                  t(
                    settings.previewMode == NotificationPreviewMode.fullContent
                        ? 'local.directExample.full'
                        : 'local.directExample.source',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                )
              : null,
          trailing: SizedBox(
            width: 182,
            child: StarBridgeSelectFormField<NotificationPreviewMode>(
              identity: 'notification-preview',
              key: ValueKey((settings.previewMode, queue?.reverts('preview'))),
              controlKey: const Key('notification-preview-control'),
              semanticLabel: t('v2.preview'),
              initialValue: settings.previewMode,
              isExpanded: true,
              menuFitsContent: true,
              items: [
                for (final mode in NotificationPreviewMode.values)
                  DropdownMenuItem(
                    key: Key('notification-preview-${mode.name}'),
                    value: mode,
                    child: Text(strings.text(_previewTitleKey(mode))),
                  ),
              ],
              onChanged: !live('preview')
                  ? null
                  : (mode) {
                      if (mode != null && mode != settings.previewMode) {
                        edit('preview', (s) => s.copyWith(previewMode: mode));
                      }
                    },
            ),
          ),
        ),
        SettingsRow(
          title: t('v2.try'),
          trailing: StarBridgeActionButton(
            controlKey: const Key('notification-test-button'),
            semanticLabel: t('test.action'),
            onActivate: !enabled
                ? null
                : (source) => showStarBridgeNotificationToast(
                    context,
                    source: source,
                    alignment: _toastAlignment(channels.desktopPosition),
                    title: t(local ? 'local.testTitle' : 'test.title'),
                    message: t(switch (settings.previewMode) {
                      NotificationPreviewMode.fullContent => 'test.body',
                      NotificationPreviewMode.sourceOnly => 'local.sourceBody',
                      NotificationPreviewMode.hiddenDetails =>
                        'local.hiddenBody',
                    }),
                  ),
            child: Text(t('test.action')),
          ),
          below: local && windows && desktop != null
              ? DesktopNotificationTestButton(
                  port: desktop!,
                  enabled: childEnabled,
                )
              : null,
        ),
        if (settings.rallyAlertsAvailable) ...[
          toggle(
            'notification-channel-rally',
            'channels.rally.title',
            'channels.rally.description',
            channels.rallyAlertsEnabled,
            (c, v) => c.copyWith(rallyAlertsEnabled: v),
          ),
          if (settings.rallyHotkeys != null || onPreviewRally != null)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: tokens.space.md,
                vertical: tokens.space.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (settings.rallyHotkeys case final bindings?)
                    RallyHotkeySettingsCard(
                      bindings: bindings,
                      inUse: settings.rallyHotkeysInUse,
                      enabled: live('hotkeys'),
                      keyBindings: keyBindings,
                      onChanged: (keys) => edit(
                        'hotkeys',
                        (s) => s.copyWith(rallyHotkeys: keys),
                      ),
                    ),
                  if (onPreviewRally != null)
                    StarBridgeTooltip(
                      message: t('channels.rally.previewHint'),
                      child: StarBridgeActionButton(
                        controlKey: const Key('notification-rally-preview'),
                        semanticLabel: t('channels.rally.preview'),
                        onActivate:
                            live('notification-channel-rally') &&
                                channels.rallyAlertsEnabled
                            ? (_) => unawaited(onPreviewRally!())
                            : null,
                        child: Text(t('channels.rally.preview')),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
    if (!showSound) return methods;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        methods,
        SizedBox(height: tokens.space.xl),
        SettingsGroup(
          title: t('v2.audio'),
          rows: [
            if (channels.sound.availability !=
                NotificationSoundAvailability.available)
              SettingsRow(
                title: t('channels.sound.title'),
                hint: t('channels.sound.pendingDescription'),
                trailing: SettingsValue(
                  t('channels.sound.pending'),
                  emphasis: false,
                ),
              )
            else
              toggle(
                'notification-channel-sound',
                'channels.sound.title',
                'channels.sound.description',
                channels.sound.enabled,
                (c, v) => c.copyWith(sound: c.sound.copyWith(enabled: v)),
              ),
          ],
        ),
      ],
    );
  }
}

class NotificationPreviewPanel extends StatelessWidget {
  const NotificationPreviewPanel({
    required this.settings,
    required this.enabled,
    required this.onSave,
    super.key,
  });

  final NotificationSettingsValue settings;
  final bool enabled;
  final Future<bool> Function(NotificationSettingsValue settings) onSave;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return NotificationSettingsPanel(
      key: const Key('notification-preview-panel'),
      icon: StarBridgeIconSemantic.privacy,
      titleKey: settings.localInAppOnly
          ? 'settings.notification.local.previewTitle'
          : 'settings.notification.preview.title',
      descriptionKey: 'settings.notification.preview.description',
      accentColor: tokens.domainColors
          .resolve(DomainColorRole.recon)
          .foreground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 780 ? 3 : 1;
              final gap = tokens.space.sm;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final mode in NotificationPreviewMode.values)
                    SizedBox(
                      width: width,
                      child: _PreviewChoice(
                        localOnly: settings.localInAppOnly,
                        mode: mode,
                        selected: settings.previewMode == mode,
                        enabled: enabled,
                        onSelect: () =>
                            onSave(settings.copyWith(previewMode: mode)),
                      ),
                    ),
                ],
              );
            },
          ),
          SizedBox(height: tokens.space.md),
          Container(
            key: const Key('notification-preview-example'),
            padding: EdgeInsets.all(tokens.space.md),
            decoration: BoxDecoration(
              color: tokens.surfaces.ground.fill,
              borderRadius: tokens.shape.small,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.of(context)
                      .text('settings.notification.preview.example'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                SizedBox(height: tokens.space.sm),
                Text(
                  AppStrings.of(context)
                      .text(switch (settings.previewMode) {
                        NotificationPreviewMode.fullContent =>
                          settings.localInAppOnly
                              ? 'settings.notification.local.fullBody'
                              : 'settings.notification.test.body',
                        NotificationPreviewMode.sourceOnly =>
                          'settings.notification.local.sourceBody',
                        NotificationPreviewMode.hiddenDetails =>
                          'settings.notification.local.hiddenBody',
                      })
                      .replaceAll('{invitations}', '1')
                      .replaceAll('{applications}', '2'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (settings.localInAppOnly &&
                    settings.previewMode !=
                        NotificationPreviewMode.hiddenDetails) ...[
                  SizedBox(height: tokens.space.xs),
                  Text(
                    AppStrings.of(context).text(
                      settings.previewMode ==
                              NotificationPreviewMode.fullContent
                          ? 'settings.notification.local.directExample.full'
                          : 'settings.notification.local.directExample.source',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Alignment _toastAlignment(DesktopNotificationPosition position) =>
    switch (position) {
      DesktopNotificationPosition.topLeft => Alignment.topLeft,
      DesktopNotificationPosition.bottomLeft => Alignment.bottomLeft,
      DesktopNotificationPosition.topRight => Alignment.topRight,
      DesktopNotificationPosition.bottomRight => Alignment.bottomRight,
    };

class _PreviewChoice extends StatelessWidget {
  const _PreviewChoice({
    required this.localOnly,
    required this.mode,
    required this.selected,
    required this.enabled,
    required this.onSelect,
  });

  final NotificationPreviewMode mode;
  final bool localOnly;
  final bool selected;
  final bool enabled;
  final Future<bool> Function() onSelect;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return StarBridgeInteractionRegion(
      child: Builder(
        builder: (_) => Semantics(
          inMutuallyExclusiveGroup: true,
          hint: strings.text(
            localOnly
                ? 'settings.notification.local.preview.${mode.name}'
                : _previewBodyKey(mode),
          ),
          child: Material(
            color: selected
                ? tokens.surfaces.selected.fill
                : tokens.surfaces.ground.fill,
            borderRadius: tokens.shape.small,
            child: SuitePressable(
              key: Key('notification-preview-${mode.name}'),
              kind: PressableKind.row,
              selected: selected,
              semanticSelected: selected,
              semanticLabel: strings.text(_previewTitleKey(mode)),
              excludeChildSemantics: true,
              baseRadius: tokens.shape.radiusSmall,
              onActivate: enabled
                  ? (source) {
                      if (!selected) {
                        unawaited(
                          runStarBridgeActivation<bool>(source, onSelect),
                        );
                      }
                    }
                  : null,
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: EdgeInsets.all(tokens.space.sm),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: selected
                        ? tokens.colors.accent
                        : tokens.surfaces.panel.border,
                    width: tokens.stroke.regular,
                  ),
                  borderRadius: tokens.shape.small,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            strings.text(_previewTitleKey(mode)),
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                        if (selected)
                          StarBridgeIcon(
                            StarBridgeIconSemantic.connected,
                            size: tokens.icons.small,
                            color: tokens.colors.accent,
                          ),
                      ],
                    ),
                    SizedBox(height: tokens.space.xs),
                    Text(
                      strings.text(
                        localOnly
                            ? 'settings.notification.local.preview.${mode.name}'
                            : _previewBodyKey(mode),
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _positionKey(DesktopNotificationPosition position) => switch (position) {
  DesktopNotificationPosition.topLeft =>
    'settings.notification.position.topLeft',
  DesktopNotificationPosition.bottomLeft =>
    'settings.notification.position.bottomLeft',
  DesktopNotificationPosition.topRight =>
    'settings.notification.position.topRight',
  DesktopNotificationPosition.bottomRight =>
    'settings.notification.position.bottomRight',
};

String _previewTitleKey(NotificationPreviewMode mode) => switch (mode) {
  NotificationPreviewMode.fullContent =>
    'settings.notification.preview.full.title',
  NotificationPreviewMode.sourceOnly =>
    'settings.notification.preview.source.title',
  NotificationPreviewMode.hiddenDetails =>
    'settings.notification.preview.hidden.title',
};

String _previewBodyKey(NotificationPreviewMode mode) => switch (mode) {
  NotificationPreviewMode.fullContent =>
    'settings.notification.preview.full.description',
  NotificationPreviewMode.sourceOnly =>
    'settings.notification.preview.source.description',
  NotificationPreviewMode.hiddenDetails =>
    'settings.notification.preview.hidden.description',
};

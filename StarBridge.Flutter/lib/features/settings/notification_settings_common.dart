import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../overlay_settings/overlay_workspace_hotkey_card.dart';
import '../tools/key_bindings_index.dart';
import '../tools/key_bindings_labels.dart';
import '../tools/key_bindings_names.dart';
import '../tools/key_bindings_port.dart';
import 'notification_settings_models.dart';

class NotificationSettingsPanel extends StatelessWidget {
  const NotificationSettingsPanel({
    required this.icon,
    required this.child,
    this.titleKey = '',
    this.descriptionKey = '',
    this.title,
    this.description,
    this.accentColor,
    this.trailing,
    this.role = SurfaceRole.panel,
    super.key,
  });

  final StarBridgeIconSemantic icon;
  final String titleKey;
  final String descriptionKey;

  /// Copy that lives outside AppStrings (do not disturb has its own table).
  final String? title, description;
  final Widget child;
  final Color? accentColor;
  final Widget? trailing;
  final SurfaceRole role;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return StarBridgeSurface(
      role: role,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: (accentColor ?? tokens.colors.textSecondary)
                      .withValues(alpha: 0.12),
                  borderRadius: tokens.shape.small,
                ),
                child: StarBridgeIcon(
                  icon,
                  size: tokens.icons.medium,
                  color: accentColor ?? tokens.colors.textSecondary,
                ),
              ),
              SizedBox(width: tokens.space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title ?? strings.text(titleKey),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    SizedBox(height: tokens.space.xxs),
                    Text(
                      description ?? strings.text(descriptionKey),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                SizedBox(width: tokens.space.sm),
                trailing!,
              ],
            ],
          ),
          SizedBox(height: tokens.space.md),
          child,
        ],
      ),
    );
  }
}

class NotificationToggleRow extends StatelessWidget {
  const NotificationToggleRow({
    required this.settingKey,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.titleKey = '',
    this.descriptionKey = '',
    this.title,
    this.description,
    this.leading,
    this.showDivider = true,
    this.badgeKey,
    this.recommendKey,
    super.key,
  });

  final Key settingKey;
  final String titleKey;
  final String descriptionKey;

  /// Copy that lives outside AppStrings (do not disturb has its own table).
  final String? title, description;
  final bool value;
  final bool enabled;
  final Future<bool> Function(bool value) onChanged;
  final Widget? leading;
  final bool showDivider;
  final String? badgeKey;

  /// Accent badge for a recommended choice the user has not made yet.
  final String? recommendKey;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final title = this.title ?? strings.text(titleKey);
    final description = this.description ?? strings.text(descriptionKey);
    return StarBridgeSwitch.tile(
      value: value,
      label: title,
      subtitle: description,
      controlKey: settingKey,
      onChanged: enabled
          ? (next) {
              onChanged(next);
            }
          : null,
      rowBuilder: (control) => Container(
        padding: EdgeInsets.symmetric(vertical: tokens.space.sm),
        decoration: BoxDecoration(
          border: showDivider
              ? Border(
                  bottom: BorderSide(
                    color: tokens.surfaces.panel.border,
                    width: tokens.stroke.hairline,
                  ),
                )
              : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (leading != null) ...[
              Padding(
                padding: EdgeInsets.only(top: tokens.space.xxs),
                child: leading,
              ),
              SizedBox(width: tokens.space.sm),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      if (badgeKey != null) ...[
                        SizedBox(width: tokens.space.xs),
                        _InlineBadge(label: strings.text(badgeKey!)),
                      ],
                      if (recommendKey != null) ...[
                        SizedBox(width: tokens.space.xs),
                        _InlineBadge(
                          key: const Key('notification-recommended'),
                          label: strings.text(recommendKey!),
                          color: tokens.colors.accent,
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: tokens.space.xxs),
                  Text(
                    description,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: enabled
                          ? tokens.colors.textSecondary
                          : tokens.colors.textDisabled,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: tokens.space.md),
            control,
          ],
        ),
      ),
    );
  }
}

class NotificationReadOnlyRow extends StatelessWidget {
  const NotificationReadOnlyRow({
    required this.icon,
    required this.titleKey,
    required this.descriptionKey,
    required this.statusKey,
    required this.color,
    this.showDivider = true,
    super.key,
  });

  final StarBridgeIconSemantic icon;
  final String titleKey;
  final String descriptionKey;
  final String statusKey;
  final Color color;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(vertical: tokens.space.sm),
      decoration: BoxDecoration(
        border: showDivider
            ? Border(
                bottom: BorderSide(
                  color: tokens.surfaces.panel.border,
                  width: tokens.stroke.hairline,
                ),
              )
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StarBridgeIcon(icon, size: tokens.icons.medium, color: color),
          SizedBox(width: tokens.space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.text(titleKey),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                SizedBox(height: tokens.space.xxs),
                Text(
                  strings.text(descriptionKey),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          SizedBox(width: tokens.space.md),
          _InlineBadge(label: strings.text(statusKey), color: color),
        ],
      ),
    );
  }
}

class NotificationFailureBanner extends StatelessWidget {
  const NotificationFailureBanner({
    required this.messageKey,
    required this.onRetry,
    super.key,
  });

  final String messageKey;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Container(
      padding: EdgeInsets.all(tokens.space.sm),
      decoration: BoxDecoration(
        color: tokens.colors.warningSoft,
        border: Border.all(
          color: tokens.colors.warning,
          width: tokens.stroke.regular,
        ),
        borderRadius: tokens.shape.small,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final message = Row(
            children: [
              StarBridgeIcon(
                StarBridgeIconSemantic.warning,
                size: tokens.icons.medium,
                color: tokens.colors.warning,
              ),
              SizedBox(width: tokens.space.sm),
              Expanded(child: Text(strings.text(messageKey))),
            ],
          );
          final retry = StarBridgeActionButton(
            controlKey: const Key('notification-failure-retry'),
            tone: ActionTone.warning,
            semanticLabel: strings.text('settings.notification.retry'),
            onActivate: (source) =>
                unawaited(runStarBridgeActivation<void>(source, onRetry)),
            child: Text(strings.text('settings.notification.retry')),
          );
          // Give long copy its own row rather than shrinking the configured
          // text scale. Keep the element path stable across the breakpoint so
          // resizing does not retire the focused retry action.
          final stacked =
              constraints.maxWidth <
              440 * (MediaQuery.textScalerOf(context).scale(14) / 14);
          return Flex(
            direction: stacked ? Axis.vertical : Axis.horizontal,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: stacked
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              Flexible(fit: FlexFit.loose, child: message),
              SizedBox(
                width: stacked ? 0 : tokens.space.sm,
                height: stacked ? tokens.space.sm : 0,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                widthFactor: stacked ? null : 1,
                child: retry,
              ),
            ],
          );
        },
      ),
    );
  }
}

class NotificationLoadingView extends StatefulWidget {
  const NotificationLoadingView({
    this.source = InteractionSource.programmatic,
    super.key,
  });

  final InteractionSource source;

  @override
  State<NotificationLoadingView> createState() =>
      _NotificationLoadingViewState();
}

class _NotificationLoadingViewState extends State<NotificationLoadingView> {
  InteractionSource? _source;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Freeze this phase's opening fact; a later viewport action cannot relabel it.
    _source ??= resolveStarBridgeInitialReadSource(context, widget.source);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return StarBridgeInteractionRegion(
      child: Builder(
        builder: (context) {
          final data = InteractionScope.of(context);
          return InteractionScope(
            data: data.copyWith(
              reduceMotion:
                  data.reduceMotion || _source == InteractionSource.keyboard,
            ),
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(tokens.space.xl),
                child: SuiteBusyFrame(
                  busy: true,
                  child: Padding(
                    padding: EdgeInsets.all(tokens.space.md),
                    child: SuiteBusyLabel(
                      AppStrings.of(context)
                          .text('settings.notification.loading'),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class NotificationStateView extends StatelessWidget {
  const NotificationStateView({
    required this.icon,
    required this.titleKey,
    required this.bodyKey,
    this.actionKey,
    this.onAction,
    this.warning = false,
    super.key,
  });

  final StarBridgeIconSemantic icon;
  final String titleKey;
  final String bodyKey;
  final String? actionKey;
  final Future<void> Function()? onAction;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return SingleChildScrollView(
      padding: EdgeInsets.all(tokens.space.xl),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: StarBridgeSurface(
            role: SurfaceRole.raised,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StarBridgeIcon(
                  icon,
                  size: tokens.icons.large,
                  color: warning ? tokens.colors.warning : tokens.colors.accent,
                ),
                SizedBox(height: tokens.space.md),
                Text(
                  strings.text(titleKey),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SizedBox(height: tokens.space.xs),
                Text(
                  strings.text(bodyKey),
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: tokens.colors.textSecondary),
                ),
                if (actionKey != null && onAction != null) ...[
                  SizedBox(height: tokens.space.lg),
                  StarBridgeActionButton(
                    controlKey: const Key('notification-state-action'),
                    semanticLabel: strings.text(actionKey!),
                    onActivate: (source) => unawaited(
                      runStarBridgeActivation<void>(source, onAction!),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const StarBridgeIcon(StarBridgeIconSemantic.refresh),
                        const SizedBox(width: 8),
                        Text(strings.text(actionKey!)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineBadge extends StatelessWidget {
  const _InlineBadge({required this.label, this.color, super.key});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final resolved = color ?? tokens.colors.textSecondary;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.xs,
        vertical: tokens.space.xxs,
      ),
      decoration: BoxDecoration(
        color: resolved.withValues(alpha: 0.11),
        border: Border.all(
          color: resolved.withValues(alpha: 0.36),
          width: tokens.stroke.hairline,
        ),
        borderRadius: tokens.shape.small,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: resolved),
      ),
    );
  }
}

class RallyHotkeyScope
    extends InheritedNotifier<ValueListenable<NotificationSettingsProjection>> {
  const RallyHotkeyScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  static RallyHotkeys of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RallyHotkeyScope>()
          ?.notifier
          ?.value
          .settings
          ?.rallyHotkeys ??
      defaultRallyHotkeys;

  /// What a rally uses now, when the Host reports it.
  static RallyHotkeysInUse? inUse(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RallyHotkeyScope>()
      ?.notifier
      ?.value
      .settings
      ?.rallyHotkeysInUse;
}

String formatRallyHotkeys(String template, RallyHotkeys keys) => template
    .replaceAll('{accept}', keys.accept)
    .replaceAll('{decline}', keys.decline);

class RallyHotkeySettingsCard extends StatefulWidget {
  const RallyHotkeySettingsCard({
    required this.bindings,
    required this.enabled,
    required this.onChanged,
    this.keyBindings,
    this.inUse,
    super.key,
  });

  final RallyHotkeys bindings;

  /// What a rally uses now; the card says so when it is not the saved pair.
  final RallyHotkeysInUse? inUse;
  final bool enabled;
  final Future<bool> Function(RallyHotkeys) onChanged;
  final KeyBindingsPort? keyBindings;

  @override
  State<RallyHotkeySettingsCard> createState() =>
      _RallyHotkeySettingsCardState();
}

class _RallyHotkeySettingsCardState extends State<RallyHotkeySettingsCard> {
  final _focus = FocusNode(debugLabel: 'rally-hotkey');
  bool? _accepting;
  String? _error;
  Future<KeyBindingsSnapshot>? _gameBindings;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _start(bool accept, String language) {
    setState(() {
      _accepting = accept;
      _error = null;
      // read again on every recording: the player may have changed keys in game meanwhile
      _gameBindings = widget.keyBindings?.read('LIVE', language);
    });
    _focus.requestFocus();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final accept = _accepting;
    if (!widget.enabled || accept == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() {
        _accepting = null;
        _error = null;
      });
      return KeyEventResult.handled;
    }
    if (isOverlayHotkeyModifier(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    final binding = captureOverlayHotkey(event);
    final other = accept ? widget.bindings.decline : widget.bindings.accept;
    final error = switch (binding) {
      null => 'overlay.workspace.hotkeyCaptureInvalid',
      final String chord
          when chord.endsWith('+F4') && chord.split('+').contains('Alt') =>
        'settings.notification.rallyHotkey.reserved',
      'Alt+M' => 'settings.notification.rallyHotkey.menu',
      final String chord when shortcutChord(chord) == shortcutChord(other) =>
        'settings.notification.rallyHotkey.duplicate',
      _ => null,
    };
    setState(() {
      _error = error;
      if (error == null) _accepting = null;
    });
    if (error == null && binding != null) {
      unawaited(
        widget.onChanged((
          accept: accept ? binding : widget.bindings.accept,
          decline: accept ? widget.bindings.decline : binding,
        )),
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    const prefix = 'settings.notification.rallyHotkey';
    return Focus(
      focusNode: _focus,
      onKeyEvent: _handleKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: tokens.space.sm,
            runSpacing: tokens.space.xs,
            children: [
              for (final (accept, label, binding) in [
                (true, 'accept', widget.bindings.accept),
                (false, 'decline', widget.bindings.decline),
              ])
                StarBridgeActionButton(
                  controlKey: Key('rally-hotkey-$label'),
                  semanticLabel: strings.text('$prefix.$label'),
                  onActivate: widget.enabled
                      ? (_) => _start(accept, keyBindingLanguage(strings))
                      : null,
                  child: Text(
                    "${strings.text('$prefix.$label')} · ${_accepting == accept ? strings.text('$prefix.capture') : binding}",
                  ),
                ),
              StarBridgeActionButton(
                controlKey: const Key('rally-hotkey-defaults'),
                semanticLabel: strings.text('$prefix.defaults'),
                onActivate: widget.enabled
                    ? (_) {
                        setState(() {
                          _accepting = null;
                          _error = null;
                        });
                        unawaited(widget.onChanged(defaultRallyHotkeys));
                      }
                    : null,
                child: Text(strings.text('$prefix.defaults')),
              ),
            ],
          ),
          if (_error case final error?)
            Text(
              strings.text(error),
              style: TextStyle(color: tokens.colors.warning),
            ),
          // never switch keys silently: say when the backup pair stands in, or when no pair can be used
          if (widget.inUse case final inUse? when inUse.state != 'saved')
            Text(
              strings
                  .text('$prefix.inUse.${inUse.state}')
                  .replaceAll(
                    '{conflict}',
                    strings.text(
                      '$prefix.inUse.${inUse.conflict == 'menu' ? 'menu' : 'information'}',
                    ),
                  )
                  .replaceAll('{accept}', inUse.accept)
                  .replaceAll('{decline}', inUse.decline),
              key: const Key('rally-hotkey-in-use'),
              style: TextStyle(color: tokens.colors.warning),
            ),
          if (_gameBindings case final gameBindings?)
            FutureBuilder<KeyBindingsSnapshot>(
              future: gameBindings,
              builder: (context, snapshot) {
                final game = snapshot.data;
                if (game == null) return const SizedBox.shrink();
                final index = KeyBindingsIndex(strings, game);
                final candidates = {
                  for (final chord in [
                    widget.bindings.accept,
                    widget.bindings.decline,
                  ]) ...{chord, ...chord.split('+')},
                };
                final names = {
                  for (final ref in index.keyboard)
                    if (matchingShortcut(ref.entry, candidates) != null)
                      ref.name ?? ref.action.name,
                };
                return names.isEmpty
                    ? const SizedBox.shrink()
                    : Text(
                        strings
                            .text('$prefix.game')
                            .replaceAll('{actions}', names.join(' / ')),
                        style: TextStyle(color: tokens.colors.warning),
                      );
              },
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/app_preferences.dart';
import '../../app/preferences/app_preferences_port.dart';
import '../../app/preferences/app_preferences_projection.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import '../gameplay_time/gameplay_time_panel.dart';
import 'chat_bubble_setting.dart';
import 'general_settings_appearance.dart';
import 'general_settings_behavior.dart';
import 'general_settings_language.dart';
import 'general_settings_interaction.dart';
import 'general_settings_sections.dart';
import 'general_settings_sidebar.dart';
import '../../shared/guide/guide_settings_section.dart';
import '../../shared/release/official_client_profile.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'general_settings_failure_banner.dart';
import 'general_settings_motion.dart';
import 'scm_route_port.dart';
import 'scm_route_settings.dart';
import '../personal_profile/profile_wallpaper_packs.dart';
import '../personal_profile/profile_wallpaper_settings.dart';
import '../../design_system/typography/cjk_line_break.dart';

class GeneralSettingsPage extends StatelessWidget {
  const GeneralSettingsPage({
    required this.preferences,
    this.gameplayTime,
    this.localRecordsBuilder,
    this.scmRoute,
    this.openAccountAndIdentity,
    super.key,
  });

  final AppPreferencesPort preferences;
  final GameplayTimeController? gameplayTime;
  final Widget Function(bool? gameplayEnabled)? localRecordsBuilder;

  /// Opens Usage mode, where the installed game identity is reviewed.
  final Future<void> Function(BuildContext)? openAccountAndIdentity;

  /// Present when the Host offers the route preference (domestic route, 0.7.2).
  final ScmRoutePort? scmRoute;

  @override
  Widget build(BuildContext context) {
    return GeneralSettingsMotion(
      preferences: preferences,
      builder: (context, motion) =>
          ValueListenableBuilder<AppPreferencesProjection>(
            valueListenable: preferences.projection,
            builder: (context, projection, _) {
              if (projection.isInitialLoading) {
                return LoadingContentProbe(
                  route: '/settings',
                  status: LoadingContentStatus.waiting,
                  child: _SettingsLoading(motion: motion),
                );
              }
              if (projection.phase == AppPreferencesPhase.unavailable &&
                  projection.confirmed == null) {
                return LoadingContentProbe(
                  route: '/settings',
                  status: LoadingContentStatus.unavailable,
                  child: _SettingsUnavailable(
                    messageKey: generalSettingsFailureKey(projection.failure),
                    onRetry: () => motion.run(preferences.retry),
                  ),
                );
              }
              return LoadingContentProbe(
                route: '/settings',
                status: LoadingContentStatus.data,
                items: 1,
                child: _GeneralSettingsContent(
                  preferences: preferences,
                  projection: projection,
                  motion: motion,
                  gameplayTime: gameplayTime,
                  localRecordsBuilder: localRecordsBuilder,
                  scmRoute: scmRoute,
                  openAccountAndIdentity: openAccountAndIdentity,
                ),
              );
            },
          ),
    );
  }
}

class _GeneralSettingsContent extends StatelessWidget {
  const _GeneralSettingsContent({
    required this.preferences,
    required this.projection,
    required this.motion,
    this.gameplayTime,
    this.localRecordsBuilder,
    this.scmRoute,
    this.openAccountAndIdentity,
  });

  final AppPreferencesPort preferences;
  final AppPreferencesProjection projection;
  final GeneralSettingsMotionState motion;
  final GameplayTimeController? gameplayTime;
  final Widget Function(bool? gameplayEnabled)? localRecordsBuilder;
  final ScmRoutePort? scmRoute;
  final Future<void> Function(BuildContext)? openAccountAndIdentity;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final effective = projection.effective;
    final enabled = projection.canEdit;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.space.xl,
        tokens.space.lg,
        tokens.space.xl,
        tokens.space.xxl,
      ),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tokens.density.contentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.text('settings.general.title'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              SizedBox(height: tokens.space.xs),
              Text(
                strings.text('settings.general.description'),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
              // Saving waits in a reserved one-line slot: inserting the line
              // on every save pushed all switches down and back (反馈 8).
              SizedBox(height: tokens.space.md),
              if (projection.phase == AppPreferencesPhase.loading)
                GeneralSettingsWaiting(
                  source: motion.source,
                  staticWait: motion.staticWait,
                )
              else
                ConstrainedBox(
                  key: const Key('general-settings-wait-slot'),
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.textScalerOf(context).scale(
                      (Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14) *
                          (Theme.of(context).textTheme.bodyMedium?.height ??
                              1.43),
                    ),
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child:
                        projection.operation == AppPreferencesOperation.saving
                        ? GeneralSettingsWaiting(
                            source: motion.source,
                            staticWait: motion.staticWait,
                            saving: true,
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              if (projection.failure case final failure?) ...[
                SizedBox(height: tokens.space.md),
                GeneralSettingsFailureBanner(
                  failure: failure,
                  messageKey: generalSettingsFailureKey(failure),
                  onRetry: projection.phase == AppPreferencesPhase.unavailable
                      ? () => motion.run(preferences.retry)
                      : null,
                ),
              ],
              SizedBox(height: tokens.space.lg),
              _SettingsPanel(
                icon: StarBridgeIconSemantic.generalData,
                title: strings.text('settings.general.language.title'),
                subtitle: strings.text('settings.general.language.description'),
                child: GeneralSettingsLanguageChoices(
                  value: effective.locale,
                  enabled: enabled,
                  onChanged: (value) =>
                      motion.run(() => preferences.setLocale(value)),
                ),
              ),
              SizedBox(height: tokens.space.md),
              _SettingsPanel(
                icon: StarBridgeIconSemantic.scene,
                title: strings.text('settings.general.appearance.title'),
                subtitle: strings.text(
                  'settings.general.appearance.description',
                ),
                child: Column(
                  children: [
                    GeneralSettingsAppearanceChoices(
                      value: effective.appearanceMode,
                      styleId: effective.designStyleId,
                      enabled: enabled,
                      onChanged: (value) => motion.run(
                        () => preferences.setAppearanceMode(value),
                      ),
                    ),
                    const ChatBubbleSetting(),
                    Divider(height: tokens.space.lg),
                    const GeneralSettingsSidebar(),
                    if (OfficialClientProfile.advancedInteractions) ...[
                      Divider(height: tokens.space.lg),
                      GeneralSettingsInteraction(
                        value: effective.interactionStyle,
                        enabled: enabled,
                        onChanged: (value) => motion.run(
                          () => preferences.setInteractionStyle(value),
                        ),
                      ),
                    ],
                    Divider(height: tokens.space.lg),
                    _SwitchSetting(
                      controlKey: const Key('general-organization-presence'),
                      titleKey: 'settings.general.organizationPresence.title',
                      descriptionKey:
                          'settings.general.organizationPresence.description',
                      value: effective.showOrganizationPresence,
                      enabled: enabled,
                      onChanged: (value) => motion.run(
                        () => preferences.setShowOrganizationPresence(value),
                      ),
                    ),
                    Divider(height: tokens.space.lg),
                    _HolidaySetting(
                      value: effective.holidayAppearance,
                      enabled: enabled,
                      onChanged: (value) => motion.run(
                        () => preferences.setHolidayAppearance(value),
                      ),
                    ),
                    Divider(height: tokens.space.lg),
                    _SwitchSetting(
                      controlKey: const Key('general-performance-mode'),
                      titleKey: 'settings.general.performance.title',
                      descriptionKey:
                          'settings.general.performance.description',
                      value: effective.performanceMode,
                      enabled: enabled,
                      onChanged: (value) => motion.run(
                        () => preferences.setPerformanceMode(value),
                      ),
                    ),
                    Divider(height: tokens.space.lg),
                    _MotionSetting(
                      value:
                          effective.motionPreference == MotionPreference.reduce,
                      enabled: enabled,
                      onChanged: (value) => motion.run(
                        () => preferences.setMotionPreference(
                          value
                              ? MotionPreference.reduce
                              : MotionPreference.followSystem,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: tokens.space.md),
              _SettingsPanel(
                icon: StarBridgeIconSemantic.settings,
                title: strings.text('settings.general.behavior.title'),
                subtitle: strings.text('settings.general.behavior.description'),
                child: GeneralSettingsBehavior(
                  trayLeftClick: effective.trayLeftClick,
                  onTrayLeftClickChanged: (target) =>
                      motion.run(() => preferences.setTrayLeftClick(target)),
                  value: effective.applicationBehavior,
                  enabled: enabled,
                  onChanged: (value) => motion.run(
                    () => preferences.setApplicationBehavior(value),
                  ),
                ),
              ),
              GuideSettingsSection(
                panel: (title, subtitle, child) => Padding(
                  padding: EdgeInsets.only(top: tokens.space.md),
                  child: _SettingsPanel(
                    icon: StarBridgeIconSemantic.settings,
                    title: title,
                    subtitle: subtitle,
                    child: child,
                  ),
                ),
              ),
              SizedBox(height: tokens.space.md),
              if (gameplayTime != null) ...[
                GameplayTimePanel(
                  controller: gameplayTime!,
                  onConfirmIdentity: openAccountAndIdentity,
                  localRecordsBuilder: localRecordsBuilder,
                ),
                SizedBox(height: tokens.space.md),
              ],
              if (scmRoute != null) ...[
                _SettingsPanel(
                  icon: StarBridgeIconSemantic.statusNetwork,
                  title: scmRouteCopy(context, 'panel'),
                  subtitle: scmRouteCopy(context, 'panelHint'),
                  child: ScmRouteSettings(port: scmRoute!),
                ),
                SizedBox(height: tokens.space.md),
              ],
              if (ProfileWallpaperScope.of(context) case final port?
                  when port.available) ...[
                _SettingsPanel(
                  icon: StarBridgeIconSemantic.statusNetwork,
                  title: strings.text('profile.wallpaper.settings'),
                  subtitle: strings.text('profile.wallpaper.settingsHint'),
                  child: ProfileWallpaperSettings(
                    // The app rebuilds the port object on every preferences
                    // save; remount only when the session or the capability
                    // actually changes (反馈 8 page jump; review P0).
                    key: ValueKey((port.generation, port.available)),
                    port: port,
                  ),
                ),
                SizedBox(height: tokens.space.md),
              ],
              const GeneralSettingsDataSections(),
              SizedBox(height: tokens.space.md),
              Text(
                strings.text('settings.general.deviceNotice'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final StarBridgeIconSemantic icon;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StarBridgeIcon(
                icon,
                size: tokens.icons.medium,
                color: tokens.colors.textSecondary,
              ),
              SizedBox(width: tokens.space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    SizedBox(height: tokens.space.xxs),
                    Text(
                      keepLastTwo(subtitle),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.space.md),
          child,
        ],
      ),
    );
  }
}

class _MotionSetting extends StatelessWidget {
  const _MotionSetting({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final Future<bool> Function(bool value) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.text('settings.general.motion.reduce'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SizedBox(height: tokens.space.xxs),
              Text(
                strings.text('settings.general.motion.reduceDescription'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        SizedBox(width: tokens.space.md),
        StarBridgeSwitch(
          controlKey: const Key('general-reduce-motion'),
          label: strings.text('settings.general.motion.reduce'),
          value: value,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}

/// A titled on/off row with a one-line description.
class _SwitchSetting extends StatelessWidget {
  const _SwitchSetting({
    required this.controlKey,
    required this.titleKey,
    required this.descriptionKey,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final Key controlKey;
  final String titleKey;
  final String descriptionKey;
  final bool value;
  final bool enabled;
  final Future<bool> Function(bool value) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.text(titleKey),
                style: Theme.of(context).textTheme.titleMedium,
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
        StarBridgeSwitch(
          controlKey: controlKey,
          label: strings.text(titleKey),
          value: value,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}

class _HolidaySetting extends StatelessWidget {
  const _HolidaySetting({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final Future<bool> Function(bool value) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.text('settings.general.holiday.title'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              SizedBox(height: tokens.space.xxs),
              Text(
                strings.text('settings.general.holiday.description'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        SizedBox(width: tokens.space.md),
        StarBridgeSwitch(
          controlKey: const Key('general-holiday-appearance'),
          label: strings.text('settings.general.holiday.title'),
          value: value,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}

class _SettingsLoading extends StatelessWidget {
  const _SettingsLoading({required this.motion});
  final GeneralSettingsMotionState motion;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(tokens.space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 300,
              child: GeneralSettingsWaiting(
                source: motion.source,
                staticWait: motion.staticWait,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsUnavailable extends StatelessWidget {
  const _SettingsUnavailable({required this.messageKey, required this.onRetry});

  final String messageKey;
  final Future<bool> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return SingleChildScrollView(
      padding: EdgeInsets.all(tokens.space.xl),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: StarBridgeSurface(
            role: SurfaceRole.raised,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StarBridgeIcon(
                  StarBridgeIconSemantic.warning,
                  size: tokens.icons.large,
                  color: tokens.colors.warning,
                ),
                SizedBox(height: tokens.space.md),
                Text(
                  strings.text('settings.general.unavailable.title'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SizedBox(height: tokens.space.xs),
                Text(strings.text(messageKey)),
                SizedBox(height: tokens.space.md),
                StarBridgeActionButton(
                  controlKey: const Key('general-settings-retry'),
                  onActivate: (_) => onRetry(),
                  child: Text(strings.text('settings.general.retry')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

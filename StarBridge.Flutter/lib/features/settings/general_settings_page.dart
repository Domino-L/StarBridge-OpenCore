import 'package:flutter/material.dart';

import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

import '../../app/localization/app_strings.dart';
import '../../app/preferences/app_preferences.dart';
import '../../app/preferences/app_preferences_port.dart';
import '../../app/preferences/app_preferences_projection.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import '../gameplay_time/gameplay_time_panel.dart';
import 'chat_bubble_setting.dart';
import 'user_background_setting.dart';
import 'general_settings_appearance.dart';
import 'general_settings_behavior.dart';
import 'general_settings_language.dart';
import 'general_settings_interaction.dart';
import 'settings_capability_row.dart';
import 'general_settings_sidebar.dart';
import '../../shared/guide/guide_settings_section.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'general_settings_failure_banner.dart';
import 'general_settings_motion.dart';
import 'scm_route_port.dart';
import 'scm_route_settings.dart';
import 'settings_models.dart';
import 'v2/settings_layout.dart';
import '../personal_profile/profile_wallpaper_packs.dart';
import '../personal_profile/profile_wallpaper_settings.dart';
import 'wallpaper_storage_row.dart';

/// The three preference-backed settings pages (0.7.4.2 settings v2):
/// 常规 ([SettingsSection.generalData]), 个性化 and 数据与记录. They share
/// one preferences projection, so loading, saving and failure look the same.
class GeneralSettingsPage extends StatelessWidget {
  const GeneralSettingsPage({
    required this.preferences,
    this.section = SettingsSection.generalData,
    this.firstUse = false,
    this.gameplayTime,
    this.localRecordsBuilder,
    this.scmRoute,
    this.openAccountAndIdentity,
    super.key,
  }) : assert(
         section == SettingsSection.generalData ||
             section == SettingsSection.personalization ||
             section == SettingsSection.dataRecords,
       );

  final AppPreferencesPort preferences;
  final SettingsSection section;
  final bool firstUse;
  final GameplayTimeController? gameplayTime;
  final Widget Function(bool? gameplayEnabled)? localRecordsBuilder;

  /// Opens Usage mode, where the installed game identity is reviewed.
  final Future<void> Function(BuildContext)? openAccountAndIdentity;

  /// Present when the Host offers the route preference (domestic route, 0.7.2).
  final ScmRoutePort? scmRoute;

  String get _route => switch (section) {
    SettingsSection.personalization => '/settings/personalization',
    SettingsSection.dataRecords => '/settings/data',
    _ => '/settings',
  };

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
                  route: _route,
                  status: LoadingContentStatus.waiting,
                  child: _SettingsLoading(motion: motion),
                );
              }
              if (projection.phase == AppPreferencesPhase.unavailable &&
                  projection.confirmed == null) {
                return LoadingContentProbe(
                  route: _route,
                  status: LoadingContentStatus.unavailable,
                  child: _SettingsUnavailable(
                    messageKey: generalSettingsFailureKey(projection.failure),
                    onRetry: () => motion.run(preferences.retry),
                  ),
                );
              }
              final page = _PreferencePage(
                preferences: preferences,
                projection: projection,
                motion: motion,
              );
              return LoadingContentProbe(
                route: _route,
                status: LoadingContentStatus.data,
                items: 1,
                child: switch (section) {
                  SettingsSection.personalization => page.personalization(
                    context,
                  ),
                  SettingsSection.dataRecords => page.dataRecords(
                    context,
                    gameplayTime: gameplayTime,
                    localRecordsBuilder: localRecordsBuilder,
                    openAccountAndIdentity: openAccountAndIdentity,
                  ),
                  _ => page.general(
                    context,
                    scmRoute: scmRoute,
                    firstUse: firstUse,
                  ),
                },
              );
            },
          ),
    );
  }
}

class _PreferencePage {
  const _PreferencePage({
    required this.preferences,
    required this.projection,
    required this.motion,
  });

  final AppPreferencesPort preferences;
  final AppPreferencesProjection projection;
  final GeneralSettingsMotionState motion;

  AppPreferences get _effective => projection.effective;
  bool get _enabled => projection.canEdit;

  Widget _layout(
    BuildContext context, {
    required String titleKey,
    required String descriptionKey,
    required List<Widget> groups,
  }) {
    final strings = AppStrings.of(context);
    return SettingsPageLayout(
      title: strings.text(titleKey),
      description: strings.text(descriptionKey),
      status: _StatusSlot(
        preferences: preferences,
        projection: projection,
        motion: motion,
      ),
      children: groups,
    );
  }

  Widget _switchRow(
    BuildContext context, {
    required String id,
    required String title,
    required String hint,
    required bool value,
    required Future<bool> Function() Function(bool value) save,
  }) => SettingsRow(
    id: id,
    title: title,
    hint: hint,
    enabled: _enabled,
    trailing: StarBridgeSwitch(
      controlKey: Key(id),
      label: title,
      value: value,
      onChanged: _enabled ? (next) => motion.run(save(next)) : null,
    ),
  );

  Widget general(
    BuildContext context, {
    ScmRoutePort? scmRoute,
    bool firstUse = false,
  }) {
    final strings = AppStrings.of(context);
    final effective = _effective;
    return _layout(
      context,
      titleKey: 'settings.generalData',
      descriptionKey: 'settings.v2.general.description',
      groups: [
        SettingsGroup(
          title: strings.text('settings.v2.group.language'),
          rows: [
            SettingsRow(
              id: 'general-language',
              title: strings.text('settings.general.language.title'),
              hint: strings.text('settings.v2.language.hint'),
              trailing: GeneralSettingsLanguageChoices(
                value: effective.locale,
                enabled: _enabled,
                onChanged: (value) =>
                    motion.run(() => preferences.setLocale(value)),
              ),
            ),
          ],
        ),
        if (firstUse) appearance(context),
        GeneralSettingsBehavior(
          trayLeftClick: effective.trayLeftClick,
          onTrayLeftClickChanged: (target) =>
              motion.run(() => preferences.setTrayLeftClick(target)),
          value: effective.applicationBehavior,
          enabled: _enabled,
          onChanged: (value) =>
              motion.run(() => preferences.setApplicationBehavior(value)),
        ),
        SettingsGroup(
          title: strings.text('settings.v2.group.sidebar'),
          rows: [
            const GeneralSettingsSidebar(),
            _switchRow(
              context,
              id: 'general-organization-presence',
              title: strings.text('settings.v2.organizationPresence.title'),
              hint: strings.text('settings.v2.organizationPresence.hint'),
              value: effective.showOrganizationPresence,
              save: (value) =>
                  () => preferences.setShowOrganizationPresence(value),
            ),
          ],
        ),
        if (scmRoute != null)
          SettingsGroup(
            title: strings.text('settings.v2.group.network'),
            rows: [ScmRouteSettings(port: scmRoute)],
          ),
        GuideSettingsSection(
          panel: (title, subtitle, child) => SettingsGroup(
            title: title,
            rows: [
              SettingsRow(id: 'guide-settings', title: subtitle, below: child),
            ],
          ),
        ),
        SettingsGroup(
          title: strings.text('settings.v2.group.overlay'),
          rows: [
            SettingsRow(
              id: 'general-overlay-link',
              title: strings.text('navigation.overlay'),
              hint: strings.text('settings.v2.overlay.hint'),
              trailing: const SettingsChevron(),
              onActivate:
                  Actions.maybeFind<OpenDestinationIntent>(context) == null
                  ? null
                  : (source) => runStarBridgeActivation(
                      source,
                      () => Actions.invoke(
                        context,
                        const OpenDestinationIntent('/overlay'),
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
  }

  Widget appearance(BuildContext context) {
    final strings = AppStrings.of(context);
    final effective = _effective;
    return SettingsGroup(
      title: strings.text('settings.v2.group.appearance'),
      rows: [
        SettingsRow(
          id: 'general-appearance-mode',
          title: strings.text('settings.v2.appearance.row'),
          hint: strings.text('settings.v2.appearance.hint'),
          below: GeneralSettingsAppearanceChoices(
            value: effective.appearanceMode,
            styleId: effective.designStyleId,
            enabled: _enabled,
            onChanged: (value) =>
                motion.run(() => preferences.setAppearanceMode(value)),
          ),
        ),
      ],
    );
  }

  Widget personalization(BuildContext context) {
    final strings = AppStrings.of(context);
    final effective = _effective;
    return _layout(
      context,
      titleKey: 'settings.personalization',
      descriptionKey: 'settings.v2.personalization.description',
      groups: [
        appearance(context),
        SettingsGroup(
          title: strings.text('settings.v2.group.background'),
          rows: const [UserBackgroundSetting()],
        ),
        SettingsGroup(
          title: strings.text('settings.v2.group.decor'),
          rows: [
            _switchRow(
              context,
              id: 'general-holiday-appearance',
              title: strings.text('settings.general.holiday.title'),
              hint: strings.text('settings.v2.holiday.hint'),
              value: effective.holidayAppearance,
              save: (value) =>
                  () => preferences.setHolidayAppearance(value),
            ),
            const ChatBubbleSetting(),
          ],
        ),
        SettingsGroup(
          title: strings.text('settings.v2.group.motion'),
          rows: [
            GeneralSettingsInteraction(
              value: effective.interactionStyle,
              enabled: _enabled,
              onChanged: (value) =>
                  motion.run(() => preferences.setInteractionStyle(value)),
            ),
            _switchRow(
              context,
              id: 'general-reduce-motion',
              title: strings.text('settings.general.motion.reduce'),
              hint: strings.text('settings.v2.reduceMotion.hint'),
              value: effective.motionPreference == MotionPreference.reduce,
              save: (value) =>
                  () => preferences.setMotionPreference(
                    value
                        ? MotionPreference.reduce
                        : MotionPreference.followSystem,
                  ),
            ),
            _switchRow(
              context,
              id: 'general-performance-mode',
              title: strings.text('settings.general.performance.title'),
              hint: strings.text('settings.v2.performance.hint'),
              value: effective.performanceMode,
              save: (value) =>
                  () => preferences.setPerformanceMode(value),
            ),
          ],
        ),
      ],
    );
  }

  Widget dataRecords(
    BuildContext context, {
    GameplayTimeController? gameplayTime,
    Widget Function(bool? gameplayEnabled)? localRecordsBuilder,
    Future<void> Function(BuildContext)? openAccountAndIdentity,
  }) {
    final strings = AppStrings.of(context);
    return _layout(
      context,
      titleKey: 'settings.dataRecords',
      descriptionKey: 'settings.v2.data.description',
      groups: [
        if (gameplayTime != null)
          GameplayTimePanel(
            controller: gameplayTime,
            onConfirmIdentity: openAccountAndIdentity,
            localRecordsBuilder: localRecordsBuilder,
          ),
        SettingsGroup(
          title: strings.text('settings.v2.group.localData'),
          rows: [
            const SettingsCapabilityRow(id: 'local-data-management'),
            const SettingsCapabilityRow(id: 'local-data-storage'),
            if (ProfileWallpaperScope.of(context) case final port? when port.available)
              WallpaperStorageRow(port: port, key: ValueKey(port.generation)),
          ],
        ),
        if (ProfileWallpaperScope.of(context) case final port?
            when port.available)
          ProfileWallpaperSettings(
            // The app rebuilds the port object on every preferences save;
            // remount only when the session or the capability actually
            // changes (反馈 8 page jump; review P0).
            key: ValueKey((port.generation, port.available)),
            port: port,
          ),
      ],
    );
  }
}

/// Saving waits in a reserved one-line slot: inserting the line on every
/// save pushed all switches down and back (反馈 8). Failures show under it.
class _StatusSlot extends StatelessWidget {
  const _StatusSlot({
    required this.preferences,
    required this.projection,
    required this.motion,
  });

  final AppPreferencesPort preferences;
  final AppPreferencesProjection projection;
  final GeneralSettingsMotionState motion;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final body = Theme.of(context).textTheme.bodyMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: tokens.space.xs),
        if (projection.phase == AppPreferencesPhase.loading)
          GeneralSettingsWaiting(
            source: motion.source,
            staticWait: motion.staticWait,
          )
        else
          ConstrainedBox(
            key: const Key('general-settings-wait-slot'),
            constraints: BoxConstraints(
              minHeight: MediaQuery.textScalerOf(context)
                  .scale((body?.fontSize ?? 14) * (body?.height ?? 1.43)),
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: projection.operation == AppPreferencesOperation.saving
                  ? GeneralSettingsWaiting(
                      source: motion.source,
                      staticWait: motion.staticWait,
                      saving: true,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        if (projection.failure case final failure?) ...[
          SizedBox(height: tokens.space.sm),
          GeneralSettingsFailureBanner(
            failure: failure,
            messageKey: generalSettingsFailureKey(failure),
            onRetry: projection.phase == AppPreferencesPhase.unavailable
                ? () => motion.run(preferences.retry)
                : null,
          ),
        ],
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
        child: SizedBox(
          width: 300,
          child: GeneralSettingsWaiting(
            source: motion.source,
            staticWait: motion.staticWait,
          ),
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

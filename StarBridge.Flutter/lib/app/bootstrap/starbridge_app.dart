import 'dart:async';

import '../../features/account/account_relay_features.dart';
import '../../features/account/account_safety_dialog.dart';
import '../../features/account/bridge_account_safety.dart';
import '../../features/common/sanction_notice.dart';

import 'dart:convert';

import '../composition/profile_auto_zone_host.dart';

import '../../features/settings/login_diagnostics_scope.dart';

import '../menu_overlay/menu_holiday.dart';
import '../../design_system/interaction/faded_name_tip.dart';

import 'package:flutter/material.dart';

import '../../features/account/account_models.dart';
import '../../features/account/sign_in_verification.dart';
import '../../features/communities/community_recent_opens.dart';
import '../../features/settings/notification_settings_common.dart';
import '../../features/personal_profile/bridge_profile_wallpaper_packs.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../features/personal_profile/profile_room_invite_scope.dart';
import '../../features/personal_profile/profile_wallpaper_packs.dart';
import '../../features/personal_profile/profile_wallpaper_unlock_notice.dart';

import '../../platform/window/menu_notice.dart';
import '../../design_system/styles/future_restraint_style.dart';
import '../../design_system/scrolling/starbridge_scroll_behavior.dart';

import '../../features/common/organization_logo_hints.dart';
import '../../features/common/user_interaction.dart';
import '../routing/chat_window_entry.dart';

import 'package:flutter/foundation.dart';

import '../presence/account_presence_scope.dart';

import 'package:flutter_localizations/flutter_localizations.dart';

import '../../design_system/appearance/appearance_layers.dart';
import '../../design_system/appearance/appearance_scope.dart';
import '../../design_system/appearance/holiday_calendar.dart';
import '../appearance/holiday_appearance_controller.dart';
import '../appearance/holiday_boundary_clock.dart';
import '../../design_system/style_registry.dart';
import '../../design_system/brand/brand_lockup.dart';
import '../../design_system/brand/brand_lockup_spec.dart';
import '../../design_system/theme/theme_builder.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../shared/inline_image_cache.dart';
import '../../shared/remote_image.dart';
import '../../shared/ships/scm_ship_thumbnail.dart';
import '../../shared/release/official_client_profile.dart';
import '../composition/account_menu_motion.dart';
import '../composition/chat_bubble_composition.dart';
import '../composition/app_composition.dart';
import '../composition/own_profile_card_composition.dart';
import '../composition/sign_in_verification_composition.dart';
import '../composition/guide_composition.dart';
import '../../shared/guide/guide_scope.dart';
import '../composition/message_groups_host.dart';
import '../composition/trade_chat_composition.dart';
import '../composition/app_activity_listener.dart';
import '../composition/room_session_listener.dart';
import '../composition/session_warmup_listener.dart';
import '../composition/authorization_upgrade_notice.dart';
import '../composition/local_notification_listener.dart';
import '../localization/app_strings.dart';
import '../runtime/frame_governor.dart';
import '../preferences/app_preferences.dart';
import '../preferences/app_preferences_projection.dart';
import '../preferences/user_background_preference.dart';
import '../runtime/example_scene_control.dart';
import '../runtime/handle_mismatch_flow.dart';
import '../runtime/startup_prompt_queue.dart';
import '../runtime/product_first_use_flow.dart';
import '../../features/onboarding/first_use_setup_entry.dart';
import '../shell/starbridge_shell.dart';
import '../../platform/window/taskbar_attention_binding.dart';
import '../routing/open_destination_intent.dart';
import '../startup/startup_loading_page.dart';
import '../startup/startup_session.dart';
import '../startup/startup_content_gate.dart';

class StarBridgeApp extends StatefulWidget {
  const StarBridgeApp({
    required this.composition,
    this.exampleSceneControl = const ExampleSceneControl.hidden(),
    this.taskbarAttentionScope,
    this.navigatorKey,
    this.navigatorObservers = const [],
    this.promptQueue,
    this.canPresentIdentityPrompt,
    this.navigationRequests,
    this.onRetryConnection,
    this.startupSession,
    this.onRetryStartup,
    this.usageTermsPending = false,
    this.onFirstUseOwnsDeviceChoices,
    this.holidayCalendar,
    this.now,
    this.initialHolidayPreview,
    this.userBackground,
    super.key,
  });

  final AppComposition composition;

  /// 节日日历；不传就用内置的那张表。测试会传假的。
  final HolidayCalendar? holidayCalendar;

  /// 本地时间的来源；不传就是系统时间。测试会传假的。
  final DateTime Function()? now;

  /// 启动时就进入某个节日的预览（调试和看效果用）；null 表示不预览。
  final String? initialHolidayPreview;

  /// 用户背景图的设置；不传就读写本机文件。测试会传自己的。
  final UserBackgroundPreference? userBackground;
  final TaskbarAttentionScope? taskbarAttentionScope;
  final ExampleSceneControl exampleSceneControl;
  final GlobalKey<NavigatorState>? navigatorKey;
  final List<NavigatorObserver> navigatorObservers;
  final StartupPromptQueue? promptQueue;
  final bool Function()? canPresentIdentityPrompt;
  final ValueListenable<OpenDestinationIntent?>? navigationRequests;
  final Future<void> Function()? onRetryConnection;
  final StartupSession? startupSession;
  final Future<void> Function()? onRetryStartup;
  final bool usageTermsPending;

  /// Lets the runtime host hold its standalone startup prompt while first-use
  /// setup will ask startup and close behaviour itself.
  final ValueChanged<bool>? onFirstUseOwnsDeviceChoices;

  @override
  State<StarBridgeApp> createState() => _StarBridgeAppState();
}

class _StarBridgeAppState extends State<StarBridgeApp>
    with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 睡眠唤醒、从后台回来：日期和时区可能都变了，重新判断一次节日。
    if (state == AppLifecycleState.resumed) _appearance?.wake();
  }

  final _userNavigation = UserPageNavigation();
  // One wallpaper port per Bridge session (review P1): the preferences
  // rebuild must not hand the scope a new port, or the unlock watcher resets
  // and drops an in-flight unlock. A new session gets a new port.
  BridgeProfileWallpaperPacks? _wallpaperPort;
  BridgeProfileWallpaperPacks? _wallpaperPortFor(BridgeClientSession? session) {
    if (session == null) return _wallpaperPort = null;
    final current = _wallpaperPort;
    if (current != null && identical(current.session, session)) return current;
    return _wallpaperPort = BridgeProfileWallpaperPacks(session);
  }

  final _recentOpens = CommunityRecentOpens(CommunityRecentOpens.deviceFile());
  String? _recentOpensOwner;
  VoidCallback? _stopRecentOpensGenerationObserver;

  void _watchRecentOpensAccount() {
    final composition = widget.composition;
    final presence = composition.manualPresence;
    final session = presence?.session;
    composition.account.projection.addListener(_syncRecentOpensAccount);
    presence?.source.addListener(_syncRecentOpensAccount);
    presence?.connectionMode.addListener(_syncRecentOpensAccount);
    if (session != null && !session.isClosed) {
      session.closedChanged.addListener(_syncRecentOpensAccount);
      _stopRecentOpensGenerationObserver = session.observeGenerationChanges(
        (_, _) => _syncRecentOpensAccount(),
      );
    }
    _syncRecentOpensAccount();
  }

  void _unwatchRecentOpensAccount(AppComposition composition) {
    final presence = composition.manualPresence;
    composition.account.projection.removeListener(_syncRecentOpensAccount);
    presence?.source.removeListener(_syncRecentOpensAccount);
    presence?.connectionMode.removeListener(_syncRecentOpensAccount);
    presence?.session.closedChanged.removeListener(_syncRecentOpensAccount);
    _stopRecentOpensGenerationObserver?.call();
    _stopRecentOpensGenerationObserver = null;
  }

  void _syncRecentOpensAccount() {
    final composition = widget.composition;
    final account = composition.account.projection.value;
    final presence = composition.manualPresence;
    final session = presence?.session;
    final scope = presence?.source.value.scope;
    String? owner;
    if (scope
        case (
          int generation,
          String environment,
          String authority,
          String subject,
        )
        when session != null &&
            !session.isClosed &&
            presence?.connectionMode.allowsOnlineTraffic == true &&
            account.isSignedIn &&
            account.operation != AccountOperation.signingOut &&
            generation == account.generation &&
            generation == session.activeGeneration) {
      owner = jsonEncode([environment, authority, subject]);
    }
    if (_recentOpensOwner == owner) return;
    _recentOpensOwner = owner;
    _recentOpens.bindAccount(owner);
  }

  final _inlineImages = InlineImageCache();
  VoidCallback? _releaseImages;
  void _bindImages() => _releaseImages = widget.composition.imageMaintenance
      .registerCache(_inlineImages);
  final _navigationRequests = ValueNotifier<OpenDestinationIntent?>(null);
  late final StartupPromptQueue _prompts;
  bool _appealOpen = false;

  Future<void> _openAppeal(BuildContext context) async {
    if (!mounted || !context.mounted || _appealOpen) return;
    final composition = widget.composition;
    _appealOpen = true;
    try {
      await showAccountSafetyDialog(
        context,
        BridgeAccountSafety(
          composition.firstUseSession,
          scmOnly: () =>
              relayAccountFeaturesBlocked(composition.account.projection),
        ),
      );
    } finally {
      _appealOpen = false;
    }
  }

  void _openWindowAppeal() {
    final overlay = _prompts.navigator?.overlay;
    if (overlay != null) unawaited(_openAppeal(overlay.context));
  }

  late HandleMismatchFlow _handleMismatch;
  ProductFirstUseFlow? _firstUse;
  void _forwardDestination() =>
      _navigationRequests.value = widget.navigationRequests?.value;
  bool _basePromptReady() =>
      mounted &&
      !widget.exampleSceneControl.active &&
      (widget.startupSession?.complete ?? true) &&
      (widget.canPresentIdentityPrompt?.call() ?? true);
  bool _identityReady() =>
      _basePromptReady() && !(_firstUse?.blocksOptionalPrompts ?? false);
  void _bindFirstUse() {
    _firstUse?.dispose();
    _firstUse = null;
    if (!OfficialClientProfile.firstUseGuide) {
      widget.onFirstUseOwnsDeviceChoices?.call(false);
      return;
    }
    final composition = widget.composition;
    _firstUse = ProductFirstUseFlow(
      composition: composition,
      queue: _prompts,
      ready: _basePromptReady,
      current: () =>
          mounted &&
          identical(widget.composition, composition) &&
          !widget.exampleSceneControl.active,
      onOwnsDeviceChoices: widget.onFirstUseOwnsDeviceChoices,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _firstUse?.wake());
  }

  void _wakeFirstUse() => _firstUse?.wake();
  GuideBinding? _guide;
  void _bindGuide() {
    _guide?.dispose();
    _guide = GuideBinding.compose(
      widget.composition,
      navigate: (route) =>
          _navigationRequests.value = OpenDestinationIntent(route),
    );
  }

  void _bindIdentity() {
    _handleMismatch = HandleMismatchFlow(
      module: widget.composition.handleMismatch,
      queue: _prompts,
      ready: _identityReady,
      onOpenAccount: () => _navigationRequests.value = OpenDestinationIntent(
        '/settings/account',
      ),
    );
  }

  Object? _mediaOwner;
  void _resetMediaOwner() {
    final account = widget.composition.account.projection.value;
    final owner = (
      account.generation,
      account.isSignedIn || account.isLegacyAccount,
    );
    if (_mediaOwner != owner) {
      _inlineImages.clear();
      _mediaOwner = owner;
    }
  }

  HolidayAppearanceController? _appearance;
  late final UserBackgroundPreference _background =
      widget.userBackground ??
      UserBackgroundPreference(UserBackgroundPreference.deviceFile());
  void _applyUserBackground() =>
      _appearance?.setUserBackground(_background.value);
  void _bindAppearance() {
    _appearance?.dispose();
    _appearance = HolidayAppearanceController(
      calendar: widget.holidayCalendar ?? BuiltInHolidayCalendar(),
      trackCountdown: true,
      preferences: widget.composition.preferences.projection,
      windowChrome: widget.composition.windowChrome,
      now: widget.now,
    );
    _appearance!.setUserBackground(_background.value);
    // 调试用：STARBRIDGE_HOLIDAY_PREVIEW=xmas 启动时直接进入预览，便于看外观。
    final forced = widget.initialHolidayPreview;
    if (forced != null && forced.isNotEmpty) {
      _appearance!.previewHoliday(forced);
      menuHolidayPreview = forced;
    } else {
      menuHolidayPreview = null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.composition.openSanctionAppeal = _openWindowAppeal;
    _background.addListener(_applyUserBackground);
    _bindImages();
    _prompts =
        widget.promptQueue ??
        StartupPromptQueue(quiet: widget.composition.globalQuiet);
    _bindAppearance();
    _bindFirstUse();
    _bindGuide();
    _bindIdentity();
    widget.navigationRequests?.addListener(_forwardDestination);
    widget.startupSession?.addListener(_handleMismatch.wake);
    widget.startupSession?.addListener(_wakeFirstUse);
    _forwardDestination();
    _watchRecentOpensAccount();
    widget.composition.account.projection.addListener(_resetMediaOwner);
    _resetMediaOwner();
    widget.composition.preferences.projection.addListener(_syncPerformanceMode);
    _syncPerformanceMode();
  }

  // The frame governor reads the user's performance mode from here.
  void _syncPerformanceMode() => performanceModePreference.value =
      widget.composition.preferences.projection.value.effective.performanceMode;

  @override
  void didUpdateWidget(covariant StarBridgeApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.promptQueue == null) {
      _prompts.quiet = widget.composition.globalQuiet;
    }
    if (oldWidget.navigationRequests != widget.navigationRequests) {
      oldWidget.navigationRequests?.removeListener(_forwardDestination);
      widget.navigationRequests?.addListener(_forwardDestination);
      _forwardDestination();
    }
    if (oldWidget.composition != widget.composition) {
      oldWidget.composition.openSanctionAppeal = null;
      widget.composition.openSanctionAppeal = _openWindowAppeal;
      _unwatchRecentOpensAccount(oldWidget.composition);
      _watchRecentOpensAccount();
      _releaseImages?.call();
      _bindAppearance();
      _bindFirstUse();
      _bindGuide();
      oldWidget.startupSession?.removeListener(_handleMismatch.wake);
      _handleMismatch.dispose();
      _bindIdentity();
      widget.startupSession?.addListener(_handleMismatch.wake);
      oldWidget.composition.account.projection.removeListener(_resetMediaOwner);
      widget.composition.account.projection.addListener(_resetMediaOwner);
      oldWidget.composition.preferences.projection.removeListener(
        _syncPerformanceMode,
      );
      widget.composition.preferences.projection.addListener(
        _syncPerformanceMode,
      );
      _syncPerformanceMode();
      _inlineImages.clear();
      _resetMediaOwner();
      _bindImages();
    }
    if (oldWidget.composition == widget.composition &&
        oldWidget.startupSession != widget.startupSession) {
      oldWidget.startupSession?.removeListener(_handleMismatch.wake);
      widget.startupSession?.addListener(_handleMismatch.wake);
    }
    if (oldWidget.startupSession != widget.startupSession) {
      oldWidget.startupSession?.removeListener(_wakeFirstUse);
      widget.startupSession?.addListener(_wakeFirstUse);
    }
    _firstUse?.wake();
    _handleMismatch.wake();
  }

  @override
  void dispose() {
    widget.composition.openSanctionAppeal = null;
    _unwatchRecentOpensAccount(widget.composition);
    _recentOpens.dispose();
    widget.navigationRequests?.removeListener(_forwardDestination);
    widget.startupSession?.removeListener(_handleMismatch.wake);
    widget.startupSession?.removeListener(_wakeFirstUse);
    _firstUse?.dispose();
    _guide?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _background.removeListener(_applyUserBackground);
    if (widget.userBackground == null) _background.dispose();
    _appearance?.dispose();
    _handleMismatch.dispose();
    if (widget.promptQueue == null) _prompts.dispose();
    _navigationRequests.dispose();
    widget.composition.account.projection.removeListener(_resetMediaOwner);
    widget.composition.preferences.projection.removeListener(
      _syncPerformanceMode,
    );
    _releaseImages?.call();
    _inlineImages.dispose();
    widget.composition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppPreferencesProjection>(
      valueListenable: widget.composition.preferences.projection,
      builder: (context, projection, _) =>
          ValueListenableBuilder<AppearanceLayers>(
            valueListenable: _appearance!.layers,
            builder: (context, layers, _) => HolidayCountdownScope(
              notifier: _appearance!.clock,
              child: _buildApp(context, projection, layers),
            ),
          ),
    );
  }

  Widget _buildApp(
    BuildContext context,
    AppPreferencesProjection projection,
    AppearanceLayers layers,
  ) {
    final preferences = projection.effective;
    // 节日生效时换颜色；平时原样。
    final standardTokens = StyleRegistry()
        .resolve(preferences.designStyleId, preferences.appearanceMode)
        .tokens;
    final baseTokens = layers.tokensFor(standardTokens);
    return UserBackgroundScope(
      preference: _background,
      child: AppearanceScope(
        layers: layers,
        child: AccountPresenceScope(
          account: widget.composition.account.projection,
          connection: widget.composition.manualPresence,
          resolveIssue: widget.composition.resolveIssueFromMenu,
          upgradeAuthorization: widget.composition.updateAuthorizationFromMenu,
          child: MaterialApp(
            scrollBehavior: const StarBridgeScrollBehavior(),
            navigatorKey: widget.navigatorKey,
            navigatorObservers: [
              ...widget.navigatorObservers,
              if (!widget.navigatorObservers.contains(_prompts)) _prompts,
            ],
            debugShowCheckedModeBanner: false,
            title: 'StarBridge',
            locale: preferences.locale,
            supportedLocales: AppStrings.runtimeSupportedLocales(),
            localizationsDelegates: const [
              AppStringsDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildStarBridgeTheme(
              baseTokens,
              preferences.locale,
              interactionSuite: interactionSuiteFromName(
                preferences.interactionStyle.name,
              ),
            ),
            builder: (context, child) {
              final systemReduced =
                  MediaQuery.maybeOf(context)?.disableAnimations ?? false;
              final userReduced =
                  preferences.motionPreference == MotionPreference.reduce;
              final resolvedTokens = baseTokens.withReducedMotion(
                systemReduced || userReduced,
              );
              final app = widget.composition.features.appScope(
                FadedNameTip(
                  child: FirstUseSetupEntry(
                    open: _firstUse?.supported == true ? _firstUse!.open : null,
                    manualEntryAvailable: _firstUse?.manualEntryAvailable,
                    child: AppActivityListener(
                      activity: widget.composition.appActivity,
                      child: AnimatedTheme(
                        key: const Key('starbridge-theme-transition'),
                        data: buildStarBridgeTheme(
                          resolvedTokens,
                          preferences.locale,
                          interactionSuite: interactionSuiteFromName(
                            preferences.interactionStyle.name,
                          ),
                        ),
                        duration: resolvedTokens.motion.surfaceEnter,
                        curve: resolvedTokens.motion.enterCurve,
                        child: ChatWindowScope(
                          chrome: widget.composition.shellChrome.projection,
                          openWindow: (intent) async {
                            await widget.composition.openChatWindow?.call(
                              intent,
                            );
                          },
                          child: UserInteractionScope(
                            navigation: _userNavigation,
                            port: widget.composition.userInteractions,
                            child: ProfileRoomInviteScope(
                              module: widget.composition.partyRooms,
                              child: InlineImageCacheScope(
                                cache: _inlineImages,
                                child: RemoteImageScope(
                                  loader: widget.composition.remoteImages,
                                  child: StarBridgeInteractionConfiguration(
                                    suite: interactionSuiteFromName(
                                      preferences.interactionStyle.name,
                                    ),
                                    reduceMotion: userReduced,
                                    child: OrganizationLogoHints(
                                      notifier: widget
                                          .composition
                                          .officialFleet
                                          .projection,
                                      resolve: (code) {
                                        final fleet = widget
                                            .composition
                                            .officialFleet
                                            .projection
                                            .value
                                            .fleet;
                                        return fleet != null &&
                                                fleet.sid.toUpperCase() == code
                                            ? fleet.displayLogoUrl
                                            : null;
                                      },
                                      child: GuideScope(
                                        hub: _guide?.hub,
                                        child: HolidayExemptThemeScope(
                                          data: layers.holidayActive
                                              ? buildStarBridgeTheme(
                                                  standardTokens
                                                      .withReducedMotion(
                                                        systemReduced ||
                                                            userReduced,
                                                      ),
                                                  preferences.locale,
                                                  interactionSuite:
                                                      interactionSuiteFromName(
                                                        preferences
                                                            .interactionStyle
                                                            .name,
                                                      ),
                                                )
                                              : null,
                                          child: ProfileWallpaperScope(
                                            port: _wallpaperPortFor(
                                              widget
                                                  .composition
                                                  .firstUseSession,
                                            ),
                                            child: BridgeShipThumbnailScope(
                                              session: widget
                                                  .composition
                                                  .firstUseSession,
                                              child: withTradeChat(
                                                widget.composition.tradeChat,
                                                RallyHotkeyScope(
                                                  notifier: widget
                                                      .composition
                                                      .notificationSettings
                                                      .projection,
                                                  child: AppChatBubbleSkins(
                                                    account: widget
                                                        .composition
                                                        .account
                                                        .projection,
                                                    session: widget
                                                        .composition
                                                        .firstUseSession,
                                                    // C7: Core groups in the messages page.
                                                    child: MessageGroupsHost(
                                                      session: widget
                                                          .composition
                                                          .firstUseSession,
                                                      child: child!,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              return CommunityRecentOpensScope(
                opens: _recentOpens,
                child: LoginDiagnosticsScope(
                  readReport:
                      widget.composition.applicationSupport.readLoginReport,
                  child: SignInVerificationScope(
                    prepare: composeSignInVerification(
                      widget.composition.firstUseSession,
                    ),
                    child: ProfileAutoZoneHost(
                      key: ObjectKey(widget.composition),
                      app: widget.composition,
                      child: SanctionActions(
                        open: _openAppeal,
                        child: composeOwnProfileCard(widget.composition, app),
                      ),
                    ),
                  ),
                ),
              );
            },
            home: widget.startupSession != null
                ? StartupContentGate(
                    session: widget.startupSession!,
                    account: widget.composition.account.projection,
                    preferencesConfirmed: projection.confirmed != null,
                    shell: (_) => _shell(),
                    loading: (_) => widget.startupSession!.nativeWindowActive
                        ? const ColoredBox(
                            color: FutureRestraintStyle.nativeLoadingBackdrop,
                          )
                        : StartupLoadingPage(
                            session: widget.startupSession!,
                            windowChrome: widget.composition.windowChrome,
                            preferencesConfirmed: projection.confirmed != null,
                            reduceMotion:
                                preferences.motionPreference ==
                                MotionPreference.reduce,
                            onRetry: widget.onRetryStartup!,
                          ),
                  )
                : projection.isInitialLoading
                ? const _PreferencesBootstrapSurface()
                : _shell(),
          ),
        ),
      ),
    );
  }

  Widget _shell() => widget.usageTermsPending
      ? const _UsageTermsPendingSurface()
      : SessionWarmupListener(
          composition: widget.composition,
          child: RoomSessionListener(
            module: widget.composition.partyRooms,
            child: LocalNotificationListener(
              events: widget.composition.notificationReminders,
              settings: widget.composition.notificationSettings,
              quiet: widget.composition.globalQuiet,
              menuOwnsNotices: () =>
                  switch (widget.composition.overlaySettings.menuPreview) {
                    MenuNoticeDeliveryOwner owner =>
                      owner.menuNoticeDeliveryActive,
                    _ => false,
                  },
              desktop: widget.composition.desktopNotifications,
              visibleConversationKey: () =>
                  widget.composition.friends.visibleConversationKey,
              child: AuthorizationUpgradeNotice(
                account: widget.composition.account,
                child: ProfileWallpaperUnlockNotice(
                  currentWallpaper: () => widget
                      .composition
                      .personalProfile
                      .projection
                      .value
                      .wallpaperId,
                  child: StarBridgeShell(
                    taskbarAttentionScope: widget.taskbarAttentionScope,
                    userNavigation: _userNavigation,
                    navigationRequests: _navigationRequests,
                    onHandleMismatch: _handleMismatch.open,
                    composition: widget.composition,
                    exampleSceneControl: widget.exampleSceneControl,
                    onRetryConnection: widget.onRetryConnection,
                  ),
                ),
              ),
            ),
          ),
        );
}

class _UsageTermsPendingSurface extends StatelessWidget {
  const _UsageTermsPendingSurface();

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    return Scaffold(
      key: const Key('usage-terms-pending'),
      body: Center(
        child: Text(
          locale.languageCode == 'en'
              ? 'Review the terms and notices before continuing.'
              : locale.scriptCode == 'Hant' ||
                    const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
              ? '請先確認使用條款與聲明。'
              : '请先确认使用条款与声明。',
        ),
      ),
    );
  }
}

class _PreferencesBootstrapSurface extends StatelessWidget {
  const _PreferencesBootstrapSurface();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: BrandLockup(scale: BrandLockupScale.display)),
    );
  }
}

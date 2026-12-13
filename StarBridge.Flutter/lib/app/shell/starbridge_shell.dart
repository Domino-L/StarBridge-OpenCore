import 'auxiliary_window_preparation.dart';
import '../../shared/guide/guide_scope.dart';
import 'shell_messages_navigation.dart';
import '../routing/chat_window_entry.dart';

import 'dart:async';

import '../diagnostics/loading_diagnostics.dart';
import '../diagnostics/loading_tour.dart';
import '../routing/user_page_navigation.dart';

import '../tray/tray_application_binding.dart';
import '../../platform/window/taskbar_attention_binding.dart';
import '../friends_window/friends_window_binding.dart';
import '../social_windows/social_window_binding.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_page_route.dart';
import '../../design_system/interaction/starbridge_snack_bar_content_region.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../composition/app_composition.dart';
import '../composition/official_fleet_rally_banner.dart';
import '../feature_registry.dart';
import '../runtime/example_scene_control.dart';
import '../routing/open_destination_intent.dart';
import '../../platform/host/desktop_notification_port.dart';
import 'shell_inbox_navigation.dart';
import 'shell_social_windows.dart';
import 'social_window_access.dart';
import 'shell_layout_mode.dart';
import 'trade_reminder_destination.dart';
import '../composition/announcement_reminder_destination.dart';
import 'shell_destination_shortcuts.dart';
import 'shell_focus_traversal.dart';
import 'shell_navigation_controller.dart';
import 'shell_tray_binding.dart';
import 'widgets/navigation_pane.dart';
import 'widgets/brand_home_button.dart';
import 'widgets/shell_workspace_frame.dart';
import 'widgets/shell_workspace_content.dart';
import 'widgets/shell_user_page_frame.dart';

class StarBridgeShell extends StatefulWidget {
  const StarBridgeShell({
    required this.composition,
    required this.exampleSceneControl,
    this.taskbarAttentionScope,
    this.onRetryConnection,
    this.onHandleMismatch,
    this.navigationRequests,
    this.userNavigation,
    this.windowPreparation,
    super.key,
  });

  final AppComposition composition;
  final TaskbarAttentionScope? taskbarAttentionScope;
  final ExampleSceneControl exampleSceneControl;
  final Future<void> Function()? onRetryConnection;
  final Future<void> Function()? onHandleMismatch;
  final ValueListenable<OpenDestinationIntent?>? navigationRequests;
  final UserPageNavigation? userNavigation;
  final AuxiliaryWindowPreparation? windowPreparation;

  @override
  State<StarBridgeShell> createState() => _StarBridgeShellState();
}

class _StarBridgeShellState extends State<StarBridgeShell> {
  late final ShellNavigationController _navigation;
  TrayApplicationBinding? _tray;
  TaskbarAttentionBinding? _taskbar;
  late final _taskbarScope =
      widget.taskbarAttentionScope ?? TaskbarAttentionScope();
  FriendsWindowBinding? _friendsWindow;
  late ShellMessagesNavigation _messagesNavigation;
  SocialWindowBinding? _messagesWindow, _notificationsWindow;
  VoidCallback? _unbindLoadingTour;
  GuideHub? _guideHub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _guideHub = GuideScope.maybeOf(context);
    _notificationsWindow?.guide = _guideHub;
    _friendsWindow?.guide = _guideHub;
  }

  void _bindSocialWindows() {
    _messagesWindow?.dispose();
    _notificationsWindow?.dispose();
    final composition = widget.composition;
    final windows = composeShellSocialWindows(
      composition: composition,
      context: context,
      mounted: () => mounted,
      openDestination: _openDestination,
      onOpeningFailed: _socialWindowUnavailable,
      openProfile: (builder) =>
          _openUserPage(context, builder, 'navigation.profile'),
    );
    _messagesWindow = windows.messages;
    _messagesNavigation = ShellMessagesNavigation(
      onOpeningFailed: _socialWindowUnavailable,
      mounted: () => mounted && identical(widget.composition, composition),
      window: () => _messagesWindow,
      available: () =>
          socialWindowDisabledReason(
            '/messages',
            composition.shellChrome.projection.value,
          ) ==
          null,
      openInbox: () =>
          _openSocialWindow(composition.features.byRoute('/messages')),
    );
    composition.openMessagesWindow = _messagesNavigation.openConversation;
    composition.openChatWindow = _openChatWindow;
    _notificationsWindow = windows.notifications;
    _notificationsWindow?.guide = _guideHub;
    composition.friends.detachedVisibleConversation = () =>
        _messagesWindow?.visibleConversationKey;
  }

  StreamSubscription<DesktopReminderActivation>? _notificationClicks;
  final _userNavigator = GlobalKey<NavigatorState>();
  // D611: windows are prepared on button hover/focus, never at startup.
  late final _windowPreparation =
      widget.windowPreparation ?? AuxiliaryWindowPreparation();
  final _workspaceAnchor = LayerLink();
  String? _userTitle;
  NavigationInteraction _titleInteraction = NavigationInteraction.keyboard;
  int _titleNavigationSerial = 0;

  // Presentation metadata only. Navigation remains owned by the existing
  // controller and leave guards; denied commands never change the title.
  void _recordTitleNavigation() {
    _titleNavigationSerial++;
    _titleInteraction = _navigation.lastInteraction;
  }
  final _userLeaves = <UserPageLeaveGuard>[];
  Future<bool> _confirmUserLeaves() async {
    for (final guard in _userLeaves.reversed.toList()) {
      if (guard.confirm != null && !await guard.confirm!()) return false;
      if (!mounted) return false;
    }
    return true;
  }
  Future<bool> _leaveAvatarDialog(BuildContext source) async {
    final route = ModalRoute.of(source);
    if (route is PopupRoute && route.isActive) {
      // Close the popup on the navigator it lives on: a panel or nested
      // navigator is not the root, and the root's top is not this popup.
      await route.navigator?.maybePop();
      if (route.isActive) return false;
    }
    return mounted;
  }
  Future<void> _openUserPage(
    BuildContext source,
    WidgetBuilder builder,
    String title,
  ) async {
    final owner = widget.composition,
        selected = _navigation.selected,
        depth = _userLeaves.length;
    bool current() =>
        mounted &&
        identical(owner, widget.composition) &&
        identical(selected, _navigation.selected) &&
        depth == _userLeaves.length;
    if (_selecting || !await _leaveAvatarDialog(source) || !mounted) return;
    if (!current()) return;
    final guard = _navigation.selected.confirmLeave;
    if (guard != null && !await guard(context)) return;
    if (!current() || !mounted) return;
    await _pushUserPage(builder, title);
  }
  Future<void> _pushUserPage(WidgetBuilder builder, String title) async {
    final previousTitle = _userTitle;
    final navigationSerial = _titleNavigationSerial;
    var handledBack = false;
    final leave = UserPageLeaveGuard();
    _userLeaves.add(leave);
    setState(() {
      _userTitle = title;
      _titleInteraction = currentNavigationInteraction;
    });
    late StarBridgePageRoute<void> pageRoute;
    var returning = false;
    Future<void> back(BuildContext pageContext, InteractionSource source) =>
        runStarBridgeActivation<void>(source, () async {
          if (returning || !mounted || !pageRoute.isCurrent) return;
          returning = true;
          try {
            if (leave.confirm != null && !await leave.confirm!()) return;
            if (pageContext.mounted && pageRoute.isCurrent) {
              handledBack = true;
              _titleInteraction = currentNavigationInteraction;
              Navigator.of(pageContext).pop();
            }
          } finally {
            returning = false;
          }
        });
    pageRoute = StarBridgePageRoute<void>.fromContext(
      context,
      settings: RouteSettings(
        name: title == 'navigation.profile'
            ? '/profile/visitor'
            : '/friends/message',
      ),
      builder: (pageContext) => buildShellUserPageFrame(
        pageContext,
        builder: builder,
        title: title,
        leave: leave,
        back: (source) => back(pageContext, source),
      ),
    );
    await _userNavigator.currentState!.push<void>(pageRoute);
    _userLeaves.remove(leave);
    if (mounted) {
      // A pop bypassing the explicit back command has no proved pointer source.
      // Main navigation may have supplied a newer source; do not overwrite it.
      if (!handledBack && navigationSerial == _titleNavigationSerial) {
        _titleInteraction = NavigationInteraction.keyboard;
      }
      setState(
        () => _userTitle = _userNavigator.currentState?.canPop() == true
            ? previousTitle
            : null,
      );
    }
  }
  Future<void> _openOwnPage(BuildContext source) async {
    if (!await _leaveAvatarDialog(source) || !mounted) return;
    await _select(
      widget.composition.features.byRoute('/profile'),
      currentStarBridgeActivationSource == InteractionSource.keyboard
          ? NavigationInteraction.keyboard
          : NavigationInteraction.pointer,
    );
  }
  @override
  void initState() {
    super.initState();
    widget.userNavigation?.open = _openUserPage;
    widget.userNavigation?.openSelf = _openOwnPage;
    _navigation = ShellNavigationController(
      initial: widget.composition.features.home,
    );
    _navigation.addListener(_recordTitleNavigation);
    _listenToNotifications();
    _bindTray();
    _bindSocialWindows();
    _bindFriendsWindow();
    widget.navigationRequests?.addListener(_openRequestedDestination);
    _unbindLoadingTour = LoadingDiagnostics.bindTour((route) async {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) {
        return LoadingTourSelection.blocked;
      }
      final destination = widget.composition.features.byRoute(route);
      var selected = false;
      await _select(
        destination,
        NavigationInteraction.pointer,
        onSelected: () => selected = true,
      );
      if (!mounted || !selected) return LoadingTourSelection.blocked;
      // Match the primary item's normal landing action after all leave guards.
      await destination.onPrimaryNavigation?.call();
      return LoadingTourSelection.workspace;
    });
  }
  void _openRequestedDestination() {
    final request = widget.navigationRequests?.value;
    if (!mounted || request == null) return;
    unawaited(_openDestination(request.route));
  }
  final _inboxNavigation = ShellInboxNavigation();
  Future<void> _openDestination(String route) {
    final composition = widget.composition;
    return _inboxNavigation.open(
      context,
      composition,
      route,
      isCurrent: () => mounted && identical(widget.composition, composition),
      isSelected: (destination) => identical(_navigation.selected, destination),
      selectionRevision: () => _navigation.revision,
      select: _select,
      onUnavailable: _reminderUnavailable,
    );
  }
  Future<void> _prepareWindow(FeatureDescriptor destination) =>
      _windowPreparation.prepare(
        destination.route,
        friends: () async => await _friendsWindow?.prepare() ?? false,
        notifications: () async =>
            await _notificationsWindow?.prepare() ?? false,
        messages: () async => await _messagesWindow?.prepare() ?? false,
      );
  void _bindTray() {
    _taskbar?.dispose();
    _taskbar = widget.composition.createTaskbarAttention(_taskbarScope);
    _tray?.dispose();
    _tray = createShellTrayBinding(
      composition: () => widget.composition,
      mounted: () => mounted,
      select: _select,
      selected: () => _navigation.selected,
    );
  }
  void _bindFriendsWindow() {
    _friendsWindow?.dispose();
    final composition = widget.composition;
    _friendsWindow = composeShellFriendsWindow(
      composition: composition,
      context: context,
      guide: _guideHub,
      mounted: () => mounted,
      openMessages: (current) async {
        if (current() && mounted) {
          await _openSocialWindow(composition.features.byRoute('/messages'));
        }
      },
      messages: () => _messagesWindow,
      onOpeningFailed: _socialWindowUnavailable,
      confirmUserLeaves: _confirmUserLeaves,
      selected: () => _navigation.selected,
      pushUserPage: _pushUserPage,
    );
  }
  void _listenToNotifications() {
    final Object? port = widget.composition.desktopNotifications;
    if (port is DesktopNotificationActivationPort) {
      _notificationClicks = port.activations.listen(
        (activation) => unawaited(_openReminder(port, activation)),
      );
    }
  }
  @override
  void didUpdateWidget(covariant StarBridgeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userNavigation != widget.userNavigation) {
      if (oldWidget.userNavigation?.open == _openUserPage) {
        oldWidget.userNavigation?.open = null;
      }
      if (oldWidget.userNavigation?.openSelf == _openOwnPage) {
        oldWidget.userNavigation?.openSelf = null;
      }
      widget.userNavigation?.open = _openUserPage;
      widget.userNavigation?.openSelf = _openOwnPage;
    }
    if (oldWidget.navigationRequests != widget.navigationRequests) {
      oldWidget.navigationRequests?.removeListener(_openRequestedDestination);
      widget.navigationRequests?.addListener(_openRequestedDestination);
    }
    if (oldWidget.composition != widget.composition) {
      oldWidget.composition.openMessagesWindow = null;
      oldWidget.composition.openChatWindow = null;
      _bindTray();
      _bindSocialWindows();
      _bindFriendsWindow();
    }
    if (oldWidget.composition.desktopNotifications !=
        widget.composition.desktopNotifications) {
      unawaited(_notificationClicks?.cancel());
      _notificationClicks = null;
      _listenToNotifications();
    }
  }
  // A reminder click lands on the workspace root of one destination.
  void _openFromReminder(FeatureDescriptor destination) {
    if (_isSocialWindow(destination)) {
      unawaited(_openSocialWindow(destination));
      return;
    }
    _userNavigator.currentState?.popUntil((route) => route.isFirst);
    _navigation.select(destination, interaction: NavigationInteraction.pointer);
  }
  Future<void> _openReminder(
    DesktopNotificationActivationPort port,
    DesktopReminderActivation activation,
  ) async {
    bool current() =>
        mounted &&
        identical(port, widget.composition.desktopNotifications) &&
        port.isCurrent(activation);
    if (_selecting || !current()) return;
    _selecting = true;
    try {
      if (!await _confirmUserLeaves() || !mounted) return;
      final guard = _navigation.selected.confirmLeave;
      if (guard != null && !await guard(context)) return;
      if (!current()) return;
      final target = await consumeReminderTarget(port, activation);
      final destination = target?.destination;
      if (destination == null) {
        _reminderUnavailable();
        return;
      }
      if (!current()) return;
      if (destination == 'communityAnnouncements' ||
          destination == 'officialFleetAnnouncements') {
        final page = await announcementReminderDestination(
          widget.composition,
          target!,
          current,
        );
        if (!current()) return;
        if (page == null) {
          _reminderUnavailable();
          return;
        }
        await _pushUserPage(
          (_) => page,
          'settings.notification.organization.announcement',
        );
        return;
      }
      if (destination == 'tradeChat') {
        await _openChatWindow(
          OpenChatWindowIntent(trade: true, tradeReference: target?.ref),
        );
        return;
      }
      final trade = tradeReminderDestination(
        widget.composition.features,
        destination,
        target,
      );
      if (trade != null) {
        _openFromReminder(trade);
        return;
      }
      if (destination == 'execHangar') {
        _openFromReminder(
          widget.composition.features.byRoute('/tools/exec-hangar'),
        );
        return;
      }
      if (destination == 'gameIdentity') {
        if (widget.composition.handleMismatch.notice == null ||
            widget.onHandleMismatch == null) {
          _reminderUnavailable();
        } else {
          unawaited(widget.onHandleMismatch!());
        }
        return;
      }
      final friends = destination == 'friendRequests'; // D574: in friends
      if (friends || destination == 'notificationInbox') {
        final route = friends ? '/friends' : '/notifications';
        await _openSocialWindow(widget.composition.features.byRoute(route));
        return;
      }
      if (destination == 'directMessages') {
        if (socialWindowDisabledReason('/messages', widget.composition.shellChrome.projection.value) != null) {
          await _openSocialWindow(widget.composition.features.byRoute('/messages'));
          return;
        }
        if (!await _messagesNavigation.openReminder(target?.ref) &&
            mounted &&
            socialWindowDisabledReason(
                  '/messages',
                  widget.composition.shellChrome.projection.value,
                ) ==
                null) {
          _socialWindowUnavailable();
        }
        return;
      }
      if (destination == 'groupChat') {
        await _openGroupChat(target?.ref);
        return;
      }
      if (destination == 'officialFleet') {
        _openFromReminder(widget.composition.features.byRoute('/fleet'));
        return;
      }
      if (destination == 'communities') {
        _openFromReminder(widget.composition.features.byRoute('/communities'));
        return;
      }
      if (destination == 'roomReminders' && target?.ref != null) {
        final source = widget.composition.officialFleet.rally
            .activeFleetForRally(target?.ref);
        final fleet = widget.composition.officialFleet.projection.value.fleet;
        if (source != null && fleet?.sourceRef == source) {
          final feature = widget.composition.features.byRoute('/fleet');
          feature.openSection?.call('activities:${source.split(':').last}');
          _openFromReminder(feature);
          return;
        }
      }
      final rooms = widget.composition.partyRooms;
      final ready =
          !rooms.homeShelfOnly && await rooms.refreshForNotification();
      if (!current()) return;
      if (!ready) {
        // D381: Core invitations and join requests live on the Core room page.
        if (rooms.homeShelfOnly) {
          _openFromReminder(widget.composition.features.byRoute('/rooms'));
        } else {
          _reminderUnavailable();
        }
        return;
      }
      await _openSocialWindow(
        widget.composition.features.byRoute('/notifications'),
      );
    } finally {
      _selecting = false;
    }
  }
  void _reminderUnavailable() {
    if (mounted) showShellReminderUnavailable(context);
  }
  @override
  void dispose() {
    widget.composition.openMessagesWindow = null;
    widget.composition.openChatWindow = null;
    _unbindLoadingTour?.call();
    _messagesWindow?.dispose();
    _notificationsWindow?.dispose();
    _friendsWindow?.dispose();
    if (widget.userNavigation?.open == _openUserPage) {
      widget.userNavigation?.open = null;
    }
    if (widget.userNavigation?.openSelf == _openOwnPage) {
      widget.userNavigation?.openSelf = null;
    }
    widget.navigationRequests?.removeListener(_openRequestedDestination);
    unawaited(_notificationClicks?.cancel());
    _tray?.dispose();
    _navigation.dispose();
    _taskbar?.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final composition = widget.composition;
    final features = composition.features;
    final chrome = composition.shellChrome.projection;
    final example = widget.exampleSceneControl;
    final rallyBanner = officialFleetRallyBanner(composition, _workspaceAnchor);
    void selectFromTopBar(FeatureDescriptor destination) =>
        unawaited(_select(destination, currentNavigationInteraction));
    void openPrivacy() => unawaited(
      _select(
        features.byRoute('/settings/privacy'),
        NavigationInteraction.pointer,
      ),
    );
    return ChatWindowScope(
      chrome: chrome,
      openWindow: _openChatWindow,
      child: shellDestinationShortcuts(
        openGroup: _openGroupChat,
        context: context,
        features: features,
        selectForSearch: (destination) async {
          var selected = false;
          await _select(
            destination,
            NavigationInteraction.keyboard,
            onSelected: () => selected = true,
          );
          return mounted && selected;
        },
        openDestination: _openDestination,
        child: ShellNavigationLayout(
          builder: (context, mode) {
            return StarBridgeSnackBarContentRegion(
              leftInset: mode.navigationWidth(context.tokens.density),
              child: Scaffold(
                body: ShellWindowFrame(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([_navigation, chrome]),
                    builder: (context, _) {
                      final projection = chrome.value;
                      final selected = _navigation.selected;
                      final collapse = NavigationCollapseScope.maybeOf(context);
                      final home = features.home;
                      return FocusTraversalGroup(
                        policy: ShellFocusTraversalPolicy(),
                        child: ShellWorkspaceContent(
                          composition: composition,
                          interaction: _titleInteraction,
                          selected: selected,
                          titleKey: _userTitle,
                          projection: projection,
                          mode: mode,
                          onSelect: selectFromTopBar,
                          onPrepareWindow: _prepareWindow,
                          onPrivacy: openPrivacy,
                          example: example,
                          onRetryConnection: widget.onRetryConnection,
                          onHandleMismatch: widget.onHandleMismatch,
                          workspaceAnchor: _workspaceAnchor,
                          userNavigator: _userNavigator,
                          navigation: _navigation,
                          rallyBanner: rallyBanner,
                          sidebarWidth: mode.navigationWidth(
                            context.tokens.density,
                          ),
                          brand: TopBarBrand(
                            mode: collapse?.openMode ?? mode,
                            selected: identical(_navigation.selected, home),
                            onPressed: () => unawaited(
                              _selectPrimary(
                                home,
                                NavigationInteraction.pointer,
                              ),
                            ),
                            onKeyboardPressed: () => unawaited(
                              _selectPrimary(
                                home,
                                NavigationInteraction.keyboard,
                              ),
                            ),
                            onDrag: () =>
                                unawaited(composition.windowChrome.beginDrag()),
                            onPointerInside: collapse?.onTopBarPointerInside,
                          ),
                          sidebar: StarBridgeNavigationPane(
                            registry: features,
                            onActivateWithSource:
                                (descriptor, interaction) async {
                                  await _select(descriptor, interaction);
                                  return mounted &&
                                      identical(
                                        _navigation.selected,
                                        descriptor,
                                      );
                                },
                            mode: mode,
                            onPrimaryInteractionFinished:
                                (descriptor, interaction) {
                                  if (mounted &&
                                      identical(
                                        _navigation.selected,
                                        descriptor,
                                      )) {
                                    setState(
                                      () => _navigation.recordInteraction(
                                        interaction,
                                      ),
                                    );
                                  }
                                },
                            selected: _navigation.selected,
                            interaction: _navigation.lastInteraction,
                            onSelect: (descriptor, interaction) => unawaited(
                              _selectPrimary(descriptor, interaction),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ).withRuntimePrompts(widget.composition.features),
    );
  }
  Future<void> _selectPrimary(
    FeatureDescriptor destination,
    NavigationInteraction interaction,
  ) => _select(
    destination,
    interaction,
    onSelected: _navigation.prepareExplicitOpen(destination, () => mounted),
  );
  Future<void> _openChatWindow(OpenChatWindowIntent intent) async {
    final composition = widget.composition;
    if (socialWindowDisabledReason('/messages', composition.shellChrome.projection.value) != null) return;
    if (intent.tradeReference case final reference? when composition.tradeChat?.unified == true) {
      if (!await composition.tradeChat!.openCounterparty(reference) && mounted) {
        _socialWindowUnavailable();
      }
      return;
    }
    await _messagesNavigation.open(intent);
  }
  Future<void> _openGroupChat(String? key) async {
    if (socialWindowDisabledReason(
          '/messages',
          widget.composition.shellChrome.projection.value,
        ) !=
        null) {
      await _openSocialWindow(widget.composition.features.byRoute('/messages'));
      return;
    }
    if (!await _messagesNavigation.openGroup(key) && mounted) {
      _socialWindowUnavailable();
    }
  }
  bool _selecting = false;
  bool _isSocialWindow(FeatureDescriptor descriptor) =>
      descriptor.id == 'friends' ||
      descriptor.route == '/notifications' ||
      descriptor.route == '/messages';
  Future<bool> _openSocialWindow(FeatureDescriptor descriptor) =>
      openShellSocialWindow(
        context: context,
        composition: widget.composition,
        descriptor: descriptor,
        mounted: () => mounted,
        friendsWindow: _friendsWindow,
        messagesWindow: _messagesWindow,
        notificationsWindow: _notificationsWindow,
        onOpeningFailed: _socialWindowUnavailable,
      );
  void _socialWindowUnavailable() {
    if (!mounted) return;
    showStarBridgeSnackBar(
      context,
      SnackBar(
        content: Text(AppStrings.of(context).text('socialWindow.unavailable')),
      ),
    );
  }
  Future<void> _select(
    FeatureDescriptor descriptor,
    NavigationInteraction interaction, {
    VoidCallback? onSelected,
    Future<bool> Function(BuildContext)? sameDestinationGuard,
    bool Function()? destinationCurrent,
  }) => runStarBridgeActivation(
    interaction == NavigationInteraction.keyboard ||
            currentStarBridgeActivationSource == InteractionSource.keyboard
        ? InteractionSource.keyboard
        : InteractionSource.pointer,
    () => _selectWithOrigin(
      descriptor,
      interaction,
      onSelected: onSelected,
      sameDestinationGuard: sameDestinationGuard,
      destinationCurrent: destinationCurrent,
    ),
  );
  Future<void> _selectWithOrigin(
    FeatureDescriptor descriptor,
    NavigationInteraction interaction, {
    VoidCallback? onSelected,
    Future<bool> Function(BuildContext)? sameDestinationGuard,
    bool Function()? destinationCurrent,
  }) async {
    if (_isSocialWindow(descriptor)) {
      if (destinationCurrent?.call() == false) return;
      await _openSocialWindow(descriptor);
      return;
    }
    if (_selecting) return;
    _selecting = true;
    try {
      if (!await _confirmUserLeaves() || !mounted) return;
      final same = identical(_navigation.selected, descriptor);
      final guard = same
          ? sameDestinationGuard
          : _navigation.selected.confirmLeave;
      if (guard != null && !await guard(context)) return;
      if (!mounted || destinationCurrent?.call() == false) return;
      if (same) {
        setState(() {
          _navigation.recordInteraction(
            currentStarBridgeActivationSource == InteractionSource.keyboard
                ? NavigationInteraction.keyboard
                : NavigationInteraction.pointer,
          );
          _recordTitleNavigation();
        });
        _userNavigator.currentState?.popUntil((route) => route.isFirst);
        onSelected?.call();
        return;
      }
      _userNavigator.currentState?.popUntil((route) => route.isFirst);
      _navigation.select(
        descriptor,
        interaction:
            currentStarBridgeActivationSource == InteractionSource.keyboard
            ? NavigationInteraction.keyboard
            : NavigationInteraction.pointer,
      );
      onSelected?.call();
    } finally {
      _selecting = false;
    }
  }
}

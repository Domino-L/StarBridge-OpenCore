import '../../shared/relay_services.dart';
import '../../shared/visible_surface.dart';
import 'community_initial_read_wait.dart';
import 'community_activity_section.dart';
import 'community_workspace_management_frame.dart';
import '../common/organization_workspace_frame.dart';

import 'dart:async';

import 'community_workspace_members.dart';
import 'community_workspace_information.dart';

import 'package:flutter/material.dart';

import '../../platform/bridge/activity_protocol.dart';
import 'community_bridge_transport.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../common/social_read_activity.dart';

import '../../platform/window/native_viewport_visibility.dart';

import 'community_workspace_controller.dart';
import 'community_activity_port.dart';
import 'community_workspace_session.dart';
import 'community_workspace_copy.dart';
import 'community_workspace_port.dart';
import 'community_settings_workspace.dart';
import 'community_visible_refresh.dart';
import 'community_workspace_visibility.dart';
import 'community_ownership_exit_port.dart';
import 'community_ownership_exit_dialog.dart';
import 'community_disband_port.dart';
import 'community_disband_dialog.dart';
import 'community_chat_port.dart';
import 'community_chat_panel.dart';
import 'community_chat_workspace.dart';
import 'community_ships_port.dart';
import 'community_ships_panel.dart';
import 'community_ships_copy.dart' show communityShipsCulture;
import 'community_section_stack.dart';
import 'community_section_navigation.dart';
import 'community_holo_workspace.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
export 'community_workspace_image.dart';

import 'community_workspace_activity.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../common/revocable_user_interaction_port.dart';

class CommunityWorkspaceView extends StatefulWidget {
  const CommunityWorkspaceView({
    required this.port,
    required this.targetRef,
    this.organizationKey,
    this.logo,
    this.activityOpen,
    this.consumeActivityDestination,
    this.opening,
    this.session,
    this.actions,
    this.onGovernanceChanged,
    this.onNameConfirmed,
    this.onFocused,
    this.holo = false,
    super.key,
  });

  /// The main fleet's holo shell for joined communities (user 2026-10-23).
  final bool holo;
  final CommunityWorkspacePort port;
  final String targetRef;

  /// Stable directory identity, distinct from the short-lived access reference.
  final String? organizationKey;
  final String? logo; // Joined-list logo, shown until the workspace logo loads.
  final int? activityOpen;
  final bool Function(int)? consumeActivityDestination;
  final ActivityOpening? opening;
  final CommunityWorkspaceSession? session;
  final Widget? actions;
  final Future<void> Function()? onGovernanceChanged;
  final void Function(String code, String name)? onNameConfirmed;
  final void Function(String code)? onFocused;
  @override
  State<CommunityWorkspaceView> createState() => CommunityWorkspaceViewState();
}

class CommunityWorkspaceViewState extends State<CommunityWorkspaceView>
    with
        VisibleSurface<CommunityWorkspaceView>,
        CommunityVisibleRefresh<CommunityWorkspaceView>,
        CommunityWorkspaceVisibility<CommunityWorkspaceView>,
        CommunitySectionSelection {
  @override
  late CommunityWorkspaceController model;
  late SocialReadActivityBinding _readActivity;
  ValueGetter<InteractionSource>? _membershipSource;
  int _membershipRevision = 0;
  bool _ownsModel = true;
  final search = TextEditingController();
  bool _leaving = false, _refreshingMembership = false;
  bool _automaticRenewalAttempted = false;
  String get _organization => widget.organizationKey ?? model.targetRef;
  StarBridgeDialogRoute<void>? _detailsRoute;
  StarBridgeDialogRoute<bool>? _ownershipRoute, _disbandRoute;
  final _memberRoutes = <StarBridgeDialogRoute<bool>>{};
  void _retireMemberRoutes() {
    for (final route in _memberRoutes.toList()) {
      retireStarBridgeDialog(route);
    }
  }

  Future<bool?> _openMemberDialog(WidgetBuilder builder) async {
    StarBridgeDialogRoute<bool>? opened;
    try {
      return await showStarBridgeDialog<bool>(
        context,
        barrierDismissible: false,
        builder: builder,
        onRouteCreated: (route) {
          opened = route;
          _memberRoutes.add(route);
        },
      );
    } finally {
      _memberRoutes.remove(opened);
    }
  }

  final _chatKey = GlobalKey<CommunityChatPanelState>();
  final _settingsKey = GlobalKey<CommunitySettingsWorkspaceState>();
  Timer? _sectionPreparation;

  void _scheduleSectionPreparation() {
    if (!mounted ||
        _sectionPreparation != null ||
        !model.needsSectionPreparation) {
      return;
    }
    _sectionPreparation = Timer(const Duration(milliseconds: 500), () {
      _sectionPreparation = null;
      if (!mounted) return;
      if (isCommunityVisible &&
          workspaceSection != 'manage' &&
          !_refreshingMembership &&
          !_leaving) {
        unawaited(model.prepareNextSection(communityShipsCulture(context)));
      }
      _scheduleSectionPreparation();
    });
  }

  @override
  Future<void> refreshVisibleCommunity() async {
    if (RelayService.organizations.blocked || _refreshingMembership || _leaving) return;
    // Reuse the existing account-scoped page and media; never rebind the
    // directory or ask about drafts for a background metadata read.
    if (model.error == 'identityUnavailable' || model.error == 'notAllowed') {
      return;
    }
    await model.refreshFromActivity();
  }

  @override
  Stream<void>? get communityChanges => widget.port is CommunityActivityPort
      ? (widget.port as CommunityActivityPort).workspaceChanges
      : null;
  @override
  bool get communityEventsHealthy =>
      widget.port is CommunityActivityPort &&
      (widget.port as CommunityActivityPort).activityHealthy;

  @override
  Future<bool> confirmLeave() async =>
      await (_settingsKey.currentState?.confirmLeave() ??
          _chatKey.currentState?.confirmLeave() ??
          Future.value(true));

  Future<void> _refreshWorkspace() => runStarBridgeActivation(
    captureStarBridgeActivationSource()(),
    _refreshWorkspaceWithOrigin,
  );

  Future<void> _refreshWorkspaceWithOrigin() async {
    if (RelayService.organizations.blocked || _refreshingMembership || _leaving) return;
    final previous = model;
    final previousTarget = widget.targetRef;
    final source = captureStarBridgeActivationSource();
    _membershipSource = source;
    _membershipRevision++;
    setState(() => _refreshingMembership = true);
    try {
      // Rebinding can discard a chat draft; retain the existing leave guard.
      if (!await confirmLeave() || !mounted || model != previous) return;
      final refresh = widget.onGovernanceChanged;
      if (refresh != null) {
        // The directory rechecks current membership and account revision before
        // issuing a new reference. Never replay a mutation or relax Host expiry.
        await refresh();
        await WidgetsBinding.instance.endOfFrame;
      }
      if (mounted &&
          model == previous &&
          widget.targetRef == previousTarget &&
          !model.busy) {
        await model.load();
      }
    } catch (_) {
      // A failed rebind keeps the existing error/retry UI. Never replay writes.
    } finally {
      if (identical(_membershipSource, source)) _membershipSource = null;
      if (mounted) setState(() => _refreshingMembership = false);
    }
  }

  final _assignmentInvalidations = StreamController<void>.broadcast();
  bool _headerExpanded = false;
  InteractionSource? _sectionSource;
  int _sectionSourceRevision = 0;
  @override
  void setSectionSource(InteractionSource source) {
    _sectionSource = source;
    final revision = ++_sectionSourceRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && revision == _sectionSourceRevision) _sectionSource = null;
    });
  }

  String t(String key) => workspaceText(context, key);
  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    sectionOpening = null;
    sectionNavigation++;
    _sectionSource = null;
    _sectionSourceRevision++;
    _ownsModel = widget.session == null;
    model =
        widget.session?.obtain(
          widget.port,
          widget.targetRef,
          widget.organizationKey,
        ) ??
        CommunityWorkspaceController(widget.port, widget.targetRef);
    search.text = model.query;
    workspaceSection = model.selectedSection;
    openedActivitySerial = null;
    acceptActivityDestination();
    _readActivity = SocialReadActivityBinding(
      model,
      () => model.showProgress,
      initialRead:
          !model.busy && model.workspace == null && model.error == null,
      phaseIdentity: () => model.readEpoch,
    );
    // Joining an existing request is not the action that initiated it.
    if (model.showProgress) {
      _readActivity.source = InteractionSource.programmatic;
    }
    model.addListener(_changed);
    presentWorkspace(model);
    unawaited(model.enter(widget.targetRef));
    // A retained failure can need reference renewal before any listener fires.
    if (model.error == 'refreshRequired') _changed();
    _scheduleSectionPreparation();
  }

  void _changed() {
    _scheduleSectionPreparation();
    if (model.workspace == null) {
      _dismissDetails();
      // A rejected workspace refresh can revoke the visible authority without
      // a separate account invalidation event. Old member previews may not
      // survive that loss, even if their own controller has not reread yet.
      _retireMemberRoutes();
    }
    if (model.error == 'identityUnavailable') {
      search.clear();
      _retireMemberRoutes();
      retireStarBridgeDialog(_ownershipRoute);
      retireStarBridgeDialog(_disbandRoute);
    }
    if (mounted) setState(() {});
    if (mounted &&
        model.workspace == null &&
        model.error == 'refreshRequired' &&
        !_automaticRenewalAttempted &&
        !_refreshingMembership &&
        widget.onGovernanceChanged != null) {
      _automaticRenewalAttempted = true;
      final current = model;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && model == current && model.error == 'refreshRequired') {
          unawaited(_refreshWorkspace());
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant CommunityWorkspaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activityOpen != oldWidget.activityOpen &&
        oldWidget.organizationKey == widget.organizationKey) {
      acceptActivityDestination();
    }
    if (oldWidget.session != widget.session ||
        oldWidget.port != widget.port ||
        oldWidget.targetRef != widget.targetRef ||
        oldWidget.organizationKey != widget.organizationKey) {
      if (oldWidget.port != widget.port ||
          oldWidget.organizationKey != widget.organizationKey) {
        _automaticRenewalAttempted = false;
      }
      _assignmentInvalidations.add(null);
      _retireMemberRoutes();
      retireStarBridgeDialog(_ownershipRoute);
      retireStarBridgeDialog(_disbandRoute);
      final sameOrganization =
          oldWidget.port == widget.port &&
          widget.organizationKey != null &&
          oldWidget.organizationKey == widget.organizationKey;
      if (oldWidget.session == widget.session &&
          sameOrganization &&
          model.workspace != null &&
          model.error == null) {
        if (workspaceSection != 'ships' && workspaceSection != 'broadcast') {
          workspaceSection = 'members';
        }
        model.selectedSection = workspaceSection;
        _dismissDetails();
        unawaited(model.renewReference(widget.targetRef));
        return;
      }
      _readActivity.dispose();
      model.removeListener(_changed);
      model.setMemberListHovered(false);
      if (_ownsModel) model.dispose();
      search.clear();
      // Keep the ship tab on reference renewal, never on organization switches.
      // Chat and management retain their existing reset/confirmation semantics.
      if (!sameOrganization || workspaceSection != 'ships') {
        workspaceSection = 'members';
      }
      _dismissDetails();
      _start();
    }
  }

  @override
  void dispose() {
    presentWorkspace(null);
    _sectionPreparation?.cancel();
    _retireMemberRoutes();
    _dismissDetails();
    retireStarBridgeDialog(_ownershipRoute);
    retireStarBridgeDialog(_disbandRoute);
    _assignmentInvalidations.add(null);
    unawaited(_assignmentInvalidations.close());
    _readActivity.dispose();
    model.removeListener(_changed);
    model.setMemberListHovered(false);
    if (_ownsModel) model.dispose();
    search.dispose();
    super.dispose();
  }

  void _dismissDetails() {
    final route = _detailsRoute;
    _detailsRoute = null;
    retireStarBridgeDialog(route);
  }

  Future<void> _openDetails(Widget details) async {
    if (_detailsRoute != null || model.workspace == null) return;
    StarBridgeDialogRoute<void>? opened;
    await showStarBridgeDialog<void>(
      context,
      useRootNavigator: false,
      builder: (context) => StarBridgeAlertDialog(
        key: const Key('community-details-dialog'),
        title: workspaceText(context, 'details'),
        maxWidth: 760,
        content: SizedBox(width: 760, child: details),
        actions: [
          StarBridgeDialogAction(
            label: workspaceText(context, 'refresh'),
            kind: StarBridgeActionKind.primary,
            controlKey: const Key('community-details-refresh'),
            onActivate: (source) {
              dismissStarBridgeDialog(context, source: source);
              unawaited(_refreshWorkspace());
            },
          ),
          StarBridgeDialogAction.close(
            label: MaterialLocalizations.of(context).closeButtonLabel,
            controlKey: const Key('community-workspace-details-close'),
          ),
        ],
      ),
      onRouteCreated: (route) => _detailsRoute = opened = route,
    );
    if (identical(_detailsRoute, opened)) _detailsRoute = null;
  }

  Future<void> _leaveWithSuccessor() async {
    final current = model;
    final port = widget.port;
    final target = model.targetRef;
    if (RelayService.organizations.blocked || _leaving ||
        port is! CommunityOwnershipExitPort ||
        !(port as CommunityOwnershipExitPort).ownershipExitAvailable ||
        current.workspace?.access['isOwner'] != true) {
      return;
    }
    setState(() => _leaving = true);
    try {
      await showStarBridgeDialog<bool>(
        context,
        barrierDismissible: false,
        builder: (_) => CommunityOwnershipExitDialog(
          port: port as CommunityOwnershipExitPort,
          workspacePort: port,
          targetRef: target,
          contextInvalidations: _assignmentInvalidations.stream,
        ),
        onRouteCreated: (route) => _ownershipRoute = route,
      );
      _ownershipRoute = null;
      if (!mounted ||
          model != current ||
          current.error == 'identityUnavailable') {
        return;
      }
      await current.load();
      // A successful exit makes the member workspace forbidden. Still refresh
      // both directory and joined shortcuts; a null workspace is not failure.
      if (mounted &&
          model == current &&
          current.error != 'identityUnavailable') {
        await widget.onGovernanceChanged?.call();
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _disband() async {
    final current = model;
    final port = widget.port;
    final target = model.targetRef;
    if (RelayService.organizations.blocked || _leaving ||
        port is! CommunityDisbandPort ||
        !(port as CommunityDisbandPort).disbandAvailable ||
        current.workspace?.access['isOwner'] != true) {
      return;
    }
    setState(() => _leaving = true);
    try {
      await showStarBridgeDialog<bool>(
        context,
        barrierDismissible: false,
        builder: (_) => CommunityDisbandDialog(
          port: port as CommunityDisbandPort,
          targetRef: target,
          contextInvalidations: _assignmentInvalidations.stream,
        ),
        onRouteCreated: (route) => _disbandRoute = route,
      );
      _disbandRoute = null;
      if (!mounted ||
          model != current ||
          current.error == 'identityUnavailable') {
        return;
      }
      await current.load();
      // Removal makes the workspace unavailable. Refresh membership shortcuts
      // even then, and also reread after an uncertain response without retrying.
      if (mounted &&
          model == current &&
          current.error != 'identityUnavailable') {
        await widget.onGovernanceChanged?.call();
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _copy(String value, {bool all = false}) async {
    if (value.trim().isEmpty) return;
    final current = model;
    final currentWorkspace = model.workspace;
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: value.trim()));
      message = all ? 'copiedAll' : 'copied';
    } catch (_) {
      message = 'contactCopyFailed';
    }
    if (mounted && model == current && model.workspace == currentWorkspace) {
      ScaffoldMessenger.of(context).showSnackBar(
        starBridgeTimedSnackBar(
          tone: message == 'contactCopyFailed'
              ? ActionTone.danger
              : ActionTone.success,
          content: Text(t(message)),
        ),
      );
    }
  }

  // 0.7.4 TODO 83: profile pages opened here withdraw on member data loss.
  @override
  Widget build(BuildContext context) => RevocableUserInteractionScope(
    revocations: model.memberDataRevocations,
    child: _buildWithActivity(context),
  );

  Widget _buildWithActivity(BuildContext context) {
    final port = widget.port;
    if (port is! CommunityBridgeTransport) return _buildWorkspaceView(context);
    return ListenableBuilder(
      listenable: ActivityProtocol.of(
        (port as CommunityBridgeTransport).session,
      ),
      builder: (context, _) => _buildWorkspaceView(context),
    );
  }

  Widget _buildWorkspaceView(BuildContext context) {
    // Only visible workspaces announce navigation, never prefetch or hidden tabs.
    final code = model.workspace?.code;
    if (code != null &&
        TickerMode.valuesOf(context).enabled &&
        NativeViewportScope.isActive(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            TickerMode.valuesOf(context).enabled &&
            NativeViewportScope.isActive(context) &&
            model.workspace?.code == code) {
          widget.onFocused?.call(code);
        }
      });
    }
    return ExcludeFocus(
      excluding: model.renewingReference && model.workspace != null,
      child: AbsorbPointer(
        key: const ValueKey('community-reference-guard'),
        absorbing: model.renewingReference && model.workspace != null,
        child: _buildWorkspace(context),
      ),
    );
  }

  Widget _buildWorkspace(BuildContext context) {
    final workspace = model.workspace;
    if ((model.busy || _refreshingMembership) && workspace == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CommunityInitialReadWait.workspace(
              key: ValueKey((
                model,
                model.busy ? _readActivity.revision : _membershipRevision,
                _refreshingMembership,
              )),
              source: model.busy
                  ? _readActivity.source
                  : _membershipSource?.call() ?? InteractionSource.programmatic,
              opening: model.busy && _readActivity.opening,
              label: t(_refreshingMembership ? 'renewing' : 'loading'),
            ),
            const SizedBox(height: 12),
            ExcludeSemantics(
              child: Text(t(_refreshingMembership ? 'renewing' : 'loading')),
            ),
          ],
        ),
      );
    }
    if (workspace == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(t(model.error ?? 'unavailable'), textAlign: TextAlign.center),
            if (model.error == 'refreshRequired' &&
                    widget.onGovernanceChanged != null ||
                !const {
                  'identityUnavailable',
                  'notAllowed',
                  'refreshRequired',
                }.contains(model.error))
              StarBridgeActionButton(
                kind: StarBridgeActionKind.quiet,
                controlKey: const Key('community-workspace-retry'),
                onActivate: RelayService.organizations.blocked ? null : (_) => _refreshWorkspace(),
                child: Text(t('refresh')),
              ),
          ],
        ),
      );
    }
    final canOpenChat =
        widget.port is CommunityChatPort &&
        (widget.port as CommunityChatPort).chatAvailable;
    final canOpenShips =
        widget.port is CommunityShipsPort &&
        (widget.port as CommunityShipsPort).shipsAvailable;
    final canOpenActivity = communityActivityAvailable(widget.port);
    final section =
        (workspaceSection == 'chat' && !canOpenChat) ||
            (workspaceSection == 'ships' && !canOpenShips) ||
            (workspaceSection == 'broadcast' && !canOpenActivity)
        ? 'members'
        : workspaceSection;
    final information = CommunityWorkspaceInformation(
      context: context,
      model: model,
      workspace: workspace,
      copy: _copy,
    );
    final memberViews = CommunityWorkspaceMembers(
      context: context,
      currentModel: () => model,
      isMounted: () => mounted,
      port: widget.port,
      organizationKey: widget.organizationKey,
      search: search,
      contextInvalidations: _assignmentInvalidations.stream,
      openDialog: _openMemberDialog,
      onGovernanceChanged: () async => await widget.onGovernanceChanged?.call(),
      refreshingIndicator: communityMemberRefreshProgress(
        model,
        _readActivity,
        t('loading'),
      ),
    );
    final manageView = communityWorkspaceManagement(
      context,
      port: widget.port,
      workspace: workspace,
      model: model,
      settingsKey: _settingsKey,
      members: memberViews.management(),
      requestedTab: settingsRequest,
      contextInvalidations: _assignmentInvalidations.stream,
      onNameConfirmed: widget.onNameConfirmed,
      busy: _leaving || RelayService.organizations.blocked,
      onMembers: () => selectWorkspaceSection('members'),
      onRefresh: _refreshWorkspace,
      progress: _refreshProgress(),
      onOwnershipExit: _leaveWithSuccessor,
      onDisband: _disband,
    );
    final sections = communityWorkspaceSections(
      chat: canOpenChat,
      ships: canOpenShips,
      // Everyone has their own settings here; what they may manage decides
      // which sections show inside (user 2026-10-31).
      manage: true,
      announcements: canOpenActivity,
    );
    final navigation = CommunitySectionNavigation(
      skewed: true,
      chatUnreadCount: model.chatUnreadCount,
      sections: sections,
      selected: section,
      onSelected: selectWorkspaceSection,
      changeSource: _sectionSource,
    );
    Widget frame(Widget header, {bool tabs = true}) {
      return OrganizationWorkspaceFrame(
        key: const Key('community-internal-workspace'),
        header: header,
        navigation: tabs ? navigation : null,
        actions: tabs ? widget.actions : null,
        feedback: [
          _refreshProgress(),
          if (model.error != null)
            Row(
              children: [
                Expanded(child: Text(t('refreshFailed'))),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.quiet,
                  controlKey: const Key('community-workspace-refresh-error'),
                  onActivate: RelayService.organizations.blocked || model.busy ? null : (_) => model.load(),
                  child: Text(t('refresh')),
                ),
              ],
            ),
        ],
        body: CommunitySectionStack(
          key: ValueKey((widget.port, _organization)),
          selected: section,
          sections: {
            if (canOpenChat)
              'chat': (_) => CommunityChatWorkspace(
                key: ValueKey('chat-workspace:$_organization'),
                port: widget.port,
                targetRef: model.targetRef,
                avatars: model.avatars,
                onAllMembers: () => selectWorkspaceSection('members'),
                chat: CommunityChatPanel(
                  key: _chatKey,
                  controller: model.chat,
                  avatars: model.avatars,
                  mentionMembers: () => model.workspace?.members ?? const [],
                  port: widget.port as CommunityChatPort,
                  targetRef: model.targetRef,
                  name: workspace.name,
                  onBack: () => setState(() {
                    workspaceSection = 'members';
                    model.selectedSection = 'members';
                  }),
                  onBackSource: (source) => setState(() {
                    setSectionSource(source);
                    workspaceSection = 'members';
                    model.selectedSection = 'members';
                  }),
                ),
              ),
            if (canOpenShips)
              'ships': (_) => CommunityShipsPanel(
                key: ValueKey('ships:${model.targetRef}'),
                controller: model.ships,
                avatars: model.avatars,
                port: widget.port as CommunityShipsPort,
                targetRef: model.targetRef,
                name: workspace.name,
                onRefreshMembership: _refreshWorkspace,
                onBack: () => setState(() {
                  workspaceSection = 'members';
                  model.selectedSection = 'members';
                }),
              ),
            if (canOpenActivity)
              'broadcast': (_) => CommunityActivitySection(
                key: ValueKey('activity:$_organization'),
                port: widget.port,
                model: model,
                opening: sectionOpening ?? widget.opening,
              ),
            'members': (_) => memberViews.build(),
          },
        ),
      );
    }

    if (widget.holo) {
      return CommunityHoloWorkspace(
        port: widget.port,
        model: model,
        workspace: workspace,
        section: section,
        sections: sections,
        onSection: selectWorkspaceSection,
        tabs: navigation,
        actions: widget.actions,
        onRefresh: _refreshWorkspace,
        onDetails: _openDetails,
        information: information,
        activityOpen: openedActivitySerial,
        organizationKey: widget.organizationKey,
        listLogo: widget.logo,
        body: (context, {required tabsInBar}) => section == 'manage'
            ? manageView
            : frame(const SizedBox.shrink(), tabs: !tabsInBar),
      );
    }
    if (section == 'manage') return manageView;
    return frame(
      information.header(
        port: widget.port,
        expanded: _headerExpanded,
        onToggleExpansion: () =>
            setState(() => _headerExpanded = !_headerExpanded),
        onRefresh: _refreshWorkspace,
        onDetails: _openDetails,
      ),
    );
  }

  Widget _refreshProgress() =>
      communityRefreshProgress(model, _readActivity, t('loading'));
}

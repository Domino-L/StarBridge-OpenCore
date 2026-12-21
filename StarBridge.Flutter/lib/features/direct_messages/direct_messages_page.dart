import '../../design_system/icons/standard_icon.dart';

import 'dart:async';

import '../../shared/auxiliary_window_memory.dart';

import '../../platform/window/native_viewport_visibility.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/trade_chat_slot.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';

import 'package:flutter/rendering.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'direct_message_conversation_tag.dart';
import 'direct_conversation_target.dart';
import 'direct_messages_module.dart';
import 'direct_message_directory.dart';
import 'direct_messages_directory_pane.dart';
import 'message_groups_view.dart';
import '../social_spaces/message_groups.dart';
import 'direct_message_read_retry.dart';
import 'direct_message_identity_notice.dart';
import 'chat_avatar.dart';
import '../common/user_avatar_menu.dart';
import '../common/user_interaction.dart';
import '../common/social_identity_text.dart';
import '../common/chat_reconnect_recovery.dart';
import 'chat_connection_notice.dart';
import 'direct_message_history_list.dart';
import 'direct_message_composer.dart';
import 'direct_message_reply.dart';
import 'communication_time_formatter.dart';
import '../common/social_read_activity.dart';
import '../communities/community_invitation_send_copy.dart';

class DirectMessagesPage extends StatefulWidget {
  const DirectMessagesPage({
    required this.createPort,
    required this.onBack,
    this.initialConversation,
    this.showTrade = false,
    this.windowTargetVersion,
    this.sharedModule,
    this.openCommunityInvite,
    this.sendCommunityInvite,
    this.communityInviteAvailable,
    this.openProfile,
    super.key,
  });
  final DirectMessagesPort Function() createPort;
  final VoidCallback onBack;
  final Conversation? initialConversation;
  final bool showTrade;
  final int? windowTargetVersion;
  final DirectMessagesModule? sharedModule;
  final void Function(Conversation)? openProfile;
  final Future<void> Function(BuildContext, String)? openCommunityInvite;
  final Future<void> Function(BuildContext, DirectMessagesModule)?
  sendCommunityInvite;

  /// Whether the invitation entry is offered right now; it follows the account
  /// (a SCM-only account cannot deliver invitations to private chats).
  final ValueListenable<bool>? communityInviteAvailable;
  @override
  State<DirectMessagesPage> createState() => _DirectMessagesPageState();
}

class _DirectMessagesPageState extends State<DirectMessagesPage>
    with WidgetsBindingObserver {
  final _messageKeys = <String, GlobalKey>{};

  /// B1: reads only the existing activity health; none means never shown.
  /// After a real interruption visible reception reads once more (TODO 77).
  bool? _healthy() => module.port is DirectMessageActivityHealthPort
      ? (module.port as DirectMessageActivityHealthPort).activityHealthy
      : null;
  late final _connection = ChatConnectionNotice(
    healthy: _healthy,
    onRestored: module.connectionRestored,
  );
  late final _reread = ChatReconnectRecovery.waking(
    _healthy,
    () => _receiveLease.wake(),
  );
  String? _viewportRef;
  bool _readScheduled = false;
  bool _openingInvite = false;
  String _search = '';
  final _searchController = TextEditingController();
  Future<void> openInvitation(String code) async {
    final open = widget.openCommunityInvite;
    if (_openingInvite || open == null) return;
    setState(() => _openingInvite = true);
    try {
      await open(context, code);
    } finally {
      if (mounted) setState(() => _openingInvite = false);
    }
  }

  void _scheduleRead() {
    if (!mounted || _readScheduled) return;
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (!_receiveVisible()) return;
      var through = 0;
      for (final message in module.messages.where((m) => m.incoming)) {
        final element = _messageKeys[message.id]?.currentContext;
        final box = element?.findRenderObject();
        final viewport = element
            ?.findAncestorRenderObjectOfType<RenderViewport>();
        if (box is! RenderBox ||
            viewport == null ||
            !box.attached ||
            !box.hasSize) {
          continue;
        }
        final bounds = box.localToGlobal(Offset.zero) & box.size;
        final visible = viewport.localToGlobal(Offset.zero) & viewport.size;
        if (bounds.overlaps(visible) &&
            bounds.intersect(visible).height >= 16 &&
            message.sequence > through) {
          through = message.sequence;
        }
      }
      if (through > 0) unawaited(module.markVisibleRead(through));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncRetryVisibility();
    if (state == AppLifecycleState.resumed) {
      _receiveLease.wake();
      _scheduleRead();
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  late final DirectMessagesModule module;
  late final DirectMessageReplyState _reply;
  late final _accountAccess = DirectMessageAccountAccess(module);
  late final SocialReadActivityBinding _readActivity;
  late final bool Function() _viewportCurrent;
  late final ScrollController scroll;
  void _rememberScroll() {
    if (scroll.hasClients) module.scrollOffset = scroll.offset;
  }

  Timer? _timeRefresh;
  late final DirectMessageReceiveLease _receiveLease;
  late final DirectMessageReadRetryView _retryView;
  bool _receiveVisible() => _viewportCurrent() && directMessageAppResumed();

  UserPageLeaveGuard? _pageLeave;
  StarBridgeDialogRoute<bool>? _leaveRoute;
  // 0.7.2 G9: 交易消息, offered by the composition through [TradeChatSlot].
  bool _trade = false;
  AuxiliaryWindowMemory? _windowMemory;
  Listenable? _tradeRequests;
  void _syncRetryVisibility() => _retryView.setVisible(
    _receiveVisible() && (!_trade || _tradeRequests == null),
  );
  void _showTrade(bool trade) {
    setState(() => _trade = trade);
    _syncRetryVisibility();
  }

  void _tradeRequested() {
    if (mounted && !_trade) _showTrade(true);
  }

  Widget _groupSwitch(TradeChatSlot slot) => TradeChatGroupSwitch(
    trade: _trade,
    unread: slot.unread,
    onChanged: _showTrade,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final memory = AuxiliaryWindowScope.maybeOf(context);
    if (!identical(memory, _windowMemory)) {
      _windowMemory?.remove(this);
      _windowMemory = memory;
      _trade = widget.showTrade || memory?.values['tradeTab'] == true;
      memory?.readers[this] = () => memory.values['tradeTab'] = _trade;
      memory?.blockers[this] = () =>
          _searchController.text.isNotEmpty || _reply.replying != null;
    }
    _accountAccess.bind(context);
    final requests = TradeChatSlot.maybeOf(context)?.requests;
    if (!identical(requests, _tradeRequests)) {
      _tradeRequests?.removeListener(_tradeRequested);
      _tradeRequests = requests?..addListener(_tradeRequested);
    }
    _syncRetryVisibility();
    final guard = UserPageLeaveScope.maybeOf(context);
    if (identical(guard, _pageLeave)) return;
    _pageLeave?.confirm = null;
    _pageLeave = guard;
    guard?.confirm = leaveDraft;
  }

  @override
  void initState() {
    super.initState();
    module = widget.sharedModule ?? DirectMessagesModule(widget.createPort());
    _reply = DirectMessageReplyState(module);
    unawaited(_reply.refresh());
    _readActivity = SocialReadActivityBinding(
      module,
      () => module.busy || module.directoryRefreshing,
      initialRead: !module.loaded,
    );
    _viewportCurrent = () =>
        mounted &&
        NativeViewportScope.isActive(context) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    module.isViewportCurrent = _viewportCurrent;
    _connection.start();
    _reread.start();
    scroll = ScrollController(initialScrollOffset: module.scrollOffset);
    scroll.addListener(_rememberScroll);
    WidgetsBinding.instance.addObserver(this);
    scroll.addListener(_scheduleRead);
    _timeRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _retryView = module.observeReadRetryView();
    _receiveLease = module.observeVisibleReception(_receiveVisible);
    final initial = widget.initialConversation;
    if (initial != null) {
      _scheduleInitial(initial);
    } else if (!module.loaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(module.refresh());
      });
    }
  }

  @override
  void didUpdateWidget(covariant DirectMessagesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showTrade != oldWidget.showTrade ||
        widget.windowTargetVersion != oldWidget.windowTargetVersion) {
      _trade = widget.showTrade;
    }
    final initial = widget.initialConversation;
    if (initial != null && !identical(initial, oldWidget.initialConversation)) {
      _trade = false;
      _syncRetryVisibility();
      _scheduleInitial(initial);
    }
  }

  bool _openingInitial = false;
  bool _isSelectedConversation(Conversation row) =>
      sameDirectConversation(module.selected, row);
  void _scheduleInitial(Conversation initial) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          _openingInitial ||
          !identical(widget.initialConversation, initial)) {
        return;
      }
      _openingInitial = true;
      try {
        final groups = MessageGroupsScope.maybeOf(context);
        if (groups?.selected != null &&
            !await (groups!.confirmLeave?.call() ?? Future.value(true))) {
          return;
        }
        if (!_isSelectedConversation(initial) && !await leaveDraft()) return;
        if (mounted && identical(widget.initialConversation, initial)) {
          groups?.close();
          if (scroll.hasClients && !_isSelectedConversation(initial)) {
            scroll.jumpTo(0);
          }
          if (!_isSelectedConversation(initial)) {
            await module.openFriend(initial);
          }
          if (mounted &&
              _isSelectedConversation(initial) &&
              identical(widget.initialConversation, initial) &&
              initial.orderContext != null) {
            _reply.cancel();
            module.setOrderContext(initial.orderContext);
          }
        }
      } finally {
        _openingInitial = false;
        final latest = widget.initialConversation;
        if (mounted && latest != null && !identical(latest, initial)) {
          _scheduleInitial(latest);
          WidgetsBinding.instance.scheduleFrame();
        }
      }
    });
  }

  @override
  void dispose() {
    _windowMemory?.remove(this);
    _accountAccess.dispose();
    _tradeRequests?.removeListener(_tradeRequested);
    _readActivity.dispose();
    retireStarBridgeDialog(_leaveRoute);
    if (identical(module.isViewportCurrent, _viewportCurrent)) {
      module.isViewportCurrent = null;
    }
    _pageLeave?.confirm = null;
    WidgetsBinding.instance.removeObserver(this);
    scroll.removeListener(_scheduleRead);
    _timeRefresh?.cancel();
    _connection.dispose();
    _reread.dispose();
    _retryView.dispose();
    _receiveLease.dispose();
    _reply.dispose();
    if (widget.sharedModule == null) module.dispose();
    scroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String t(String key) => AppStrings.of(context).text('direct.$key');
  String time(DateTime value) {
    return communicationTime(value, AppStrings.of(context).locale);
  }

  Future<void> open(Conversation row) => runStarBridgeActivation<void>(
    currentStarBridgeActivationSource,
    () async {
      final groups = MessageGroupsScope.maybeOf(context);
      if (_isSelectedConversation(row) && groups?.selected == null) return;
      if (!await leaveDraft()) return;
      groups?.close();
      if (scroll.hasClients) scroll.jumpTo(0);
      await module.open(row);
    },
  );

  Future<void> send() async {
    if (!module.readyToSend) return;
    await module.send(replyToMessageId: _reply.consume());
    // A2: the message is already in the list; show the newest end.
    if (mounted && scroll.hasClients) scroll.jumpTo(0);
  }
  Future<bool> leaveDraft() async {
    if (!mounted || _leaveRoute != null) return false;
    if (!module.hasDraft) return true;
    final selectedRef = module.selected?.ref;
    final draftRevision = module.draftRevision;
    bool current() =>
        mounted &&
        module.selected?.ref == selectedRef &&
        module.draftRevision == draftRevision;
    void check() {
      if (!current()) retireStarBridgeDialog(_leaveRoute);
    }
    module.addListener(check);
    try {
      final result = await showStarBridgeDialog<bool>(
        context,
        onRouteCreated: (route) => _leaveRoute = route,
        builder: (context) {
          String text(String key) => AppStrings.of(context).text('direct.$key');
          return StarBridgeDialogOwnerGuard(
            isCurrent: current,
            child: AlertDialog(
              title: Text(text('send.leaveTitle')),
              content: Text(text('send.leaveBody')),
              actions: [
                StarBridgeActionButton(
                  controlKey: const ValueKey('chat-leave-keep'),
                  kind: StarBridgeActionKind.secondary,
                  onActivate: (source) => dismissStarBridgeDialog(
                    context,
                    source: source,
                    result: false,
                  ),
                  child: Text(text('send.keep')),
                ),
                StarBridgeActionButton(
                  controlKey: const ValueKey('chat-leave-discard'),
                  kind: StarBridgeActionKind.secondary,
                  onActivate: (source) => dismissStarBridgeDialog(
                    context,
                    source: source,
                    result: true,
                  ),
                  child: Text(text('send.discard')),
                ),
              ],
            ),
          );
        },
      );
      return result == true && current();
    } finally {
      module.removeListener(check);
      _leaveRoute = null;
    }
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      module,
      _reply,
      ?widget.communityInviteAvailable,
    ]),
    builder: (context, _) => _loadingContent(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (module.busy || module.directoryRefreshing)
            SocialReadActivity(
              key: ValueKey(_readActivity.revision),
              source: _readActivity.source,
              opening: _readActivity.opening,
              label: t('loading'),
            ),
          if (module.directoryError != null)
            Padding(
              key: const ValueKey('chat-directory-sync-failed'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                module.lastDirectorySyncUtc == null
                    ? t('syncFailed')
                    : t('syncFailedAt').replaceAll(
                        '{time}',
                        communicationTime(
                          module.lastDirectorySyncUtc!,
                          AppStrings.of(context).locale,
                        ),
                      ),
                style: TextStyle(color: context.tokens.colors.warning),
              ),
            ),
          if (module.error != null) DirectMessageErrorNotice(module: module),
          if (module.readError != null)
            Text(
              t('readFailed'),
              style: TextStyle(color: context.tokens.colors.warning),
            ),
          Expanded(
            child: _trade && TradeChatSlot.maybeOf(context) != null
                ? TradeChatSlot.maybeOf(context)!.build(
                    context,
                    _groupSwitch(TradeChatSlot.maybeOf(context)!),
                    module.viewerAvatar,
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth < 680) {
                        return module.selected == null &&
                                MessageGroupsScope.maybeOf(context)?.selected ==
                                    null
                            ? directoryPane()
                            : history(narrow: true);
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: constraints.maxWidth < 900 ? 248 : 280,
                            child: directoryPane(),
                          ),
                          const VerticalDivider(width: 1, thickness: 1),
                          Expanded(child: history()),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
  Widget _loadingContent(Widget child) {
    final metrics = LoadingMetrics.current;
    if (metrics == null || metrics.stopped) return child;
    final items = module.selected == null
        ? module.visible
              .where(
                (row) =>
                    _search.isEmpty ||
                    row.name.toLowerCase().contains(_search) ||
                    row.gameId.toLowerCase().contains(_search),
              )
              .length
        : module.messages.length;
    return LoadingContentProbe(
      route: 'window:messages',
      status: module.busy
          ? (items == 0
                ? LoadingContentStatus.waiting
                : LoadingContentStatus.partial)
          : module.error != null
          ? (items == 0
                ? LoadingContentStatus.failed
                : LoadingContentStatus.partial)
          : !module.loaded
          ? LoadingContentStatus.unavailable
          : module.selected != null && module.historySyncError != null
          ? (items == 0
                ? LoadingContentStatus.failed
                : LoadingContentStatus.partial)
          : module.directoryError != null && items > 0
          ? LoadingContentStatus.partial
          : items == 0
          ? LoadingContentStatus.empty
          : LoadingContentStatus.data,
      items: items,
      child: child,
    );
  }
  Widget directoryPane() => DirectMessagesDirectoryPane(
    module: module,
    searchController: _searchController,
    onSearch: (value) => setState(() => _search = value.trim().toLowerCase()),
    onBack: widget.onBack,
    leaveDraft: leaveDraft,
    directory: directory(),
    tradeSwitch: switch (TradeChatSlot.maybeOf(context)) {
      final slot? => _groupSwitch(slot),
      null => null,
    },
    // C7: groups live here too (全部 / 好友 / 群 / 交易).
    filters: switch (MessageGroupsScope.maybeOf(context)) {
      final groups? => MessageGroupsFilterBar(
        groups: groups,
        module: module,
        leaveDraft: leaveDraft,
      ),
      null => null,
    },
  );
  Widget directory() {
    final groups = MessageGroupsScope.maybeOf(context);
    return DirectMessageDirectory(
      module: module,
      search: _search,
      onOpen: open,
      onOpenProfile: widget.openProfile,
      include: groups == null ? (widget.showTrade ? (row) => row.state == 'trade' : null) : (row) => groups.includes(row.state),
      extra: groups == null
          ? const []
          : messageGroupRows(
              context,
              groups,
              leaveDraft: leaveDraft,
              leaveConversation: () {
                if (module.selected != null) module.back();
              },
            ),
    );
  }
  Widget history({bool narrow = false}) {
    final groups = MessageGroupsScope.maybeOf(context);
    if (groups != null && groups.selected != null) {
      return messageGroupConversation(groups, narrow: narrow);
    }
    final target = module.selected;
    if (target == null) return Center(child: Text(t('select')));
    if (_viewportRef != target.ref) {
      _viewportRef = target.ref;
      _messageKeys.clear();
    }
    _scheduleRead();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (narrow)
                StarBridgeIconAction(
                  controlKey: const ValueKey('chat-back-list'),
                  label: t('backList'),
                  onActivate: (source) => unawaited(
                    runStarBridgeActivation<void>(source, () async {
                      if (await leaveDraft()) module.back();
                    }),
                  ),
                  icon: const StandardIcon(
                    StandardIconSemantic.arrowBack,
                    size: 18,
                  ),
                ),
              ChatAvatar(
                onViewProfile: widget.openProfile == null
                    ? null
                    : () => widget.openProfile!(target),
                label: target.name,
                listPresenceKey: switch (conversationPresence(
                  target.state,
                  target.presence,
                )) {
                  final presence? => 'presence.$presence',
                  _ => null,
                },
                source: target.avatar,
                size: 30,
                target: UserTarget(
                  'conversation',
                  target.ref,
                  query: target.gameId,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // D554/D565: the name opens the same profile as the
                    // avatar beside it.
                    UserAvatarMenu(
                      key: const ValueKey('direct-header-name-link'),
                      name: target.name,
                      listPresenceKey: switch (conversationPresence(
                        target.state,
                        target.presence,
                      )) {
                        final presence? => 'presence.$presence',
                        _ => null,
                      },
                      onViewProfile: widget.openProfile == null
                          ? null
                          : () => widget.openProfile!(target),
                      target: UserTarget(
                        'conversation',
                        target.ref,
                        query: target.gameId,
                      ),
                      child: SocialIdentityText(
                        callsign: target.name,
                        gameId: target.gameId,
                        callsignStyle: Theme.of(context).textTheme.titleMedium,
                        gameIdColor: context.tokens.colors.textSecondary,
                      ),
                    ),
                    if (conversationPresence(target.state, target.presence)
                        case final presence?)
                      directMessagePresenceLabel(
                        context,
                        presence,
                        lastOnlineDays: target.lastOnlineDays,
                      )
                    else if (target.state == 'friend' &&
                        target.lastOnlineDays != null)
                      directMessageLastOnlineLabel(
                        context,
                        target.lastOnlineDays!,
                      ),
                    if (directConversationTag(module.state) case final tag?)
                      Text(
                        t(tag),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              StarBridgeIconAction(
                controlKey: const ValueKey('chat-refresh-history'),
                label: t(module.hasNewer ? 'moreNew' : 'refreshMessages'),
                onActivate: module.busy || module.authorizationExpired
                    ? null
                    : (_) => module.load(newer: true),
                icon: const StandardIcon(
                  StandardIconSemantic.refresh,
                  size: 18,
                ),
              ),
              StarBridgeIconAction(
                controlKey: const ValueKey('chat-latest'),
                label: t('latest'),
                onActivate: module.busy || module.authorizationExpired
                    ? null
                    : (_) {
                        if (scroll.hasClients) scroll.jumpTo(0);
                        unawaited(module.load());
                      },
                icon: const StandardIcon(
                  StandardIconSemantic.arrowDownward,
                  size: 18,
                ),
              ),
            ],
          ),
          if (!const {'friend', 'accepted', 'trade'}.contains(module.state))
            Text(
              t('state.${module.state}'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (!module.supportsSending)
            Text(t('readOnly'), style: Theme.of(context).textTheme.bodySmall),
          if (module.error == null && module.historySyncError != null)
            Semantics(
              key: const ValueKey('chat-history-sync-failed'),
              liveRegion: true,
              child: Text(
                t(
                  module.historySyncError == 'limit'
                      ? 'error.limit'
                      : 'historySyncFailed',
                ),
                style: TextStyle(color: context.tokens.colors.warning),
              ),
            ),
          const Divider(height: 16),
          ChatReconnectLine(_connection),
          Expanded(
            child: DirectMessageHistoryList(
              module: module,
              target: target,
              scroll: scroll,
              messageKeys: _messageKeys,
              time: time,
              openProfile: widget.openProfile == null
                  ? null
                  : () => widget.openProfile!(target),
              body: (message) => DirectMessageBody(
                message: message,
                peer: target.name,
                openingInvite: _openingInvite,
                onOpenInvitation: widget.openCommunityInvite == null
                    ? null
                    : (code) => unawaited(openInvitation(code)),
                onReply:
                    _reply.available &&
                        (!module.supportsTradeContext ||
                            module.canSend ||
                            message.tradeContext != null)
                    ? () => _reply.start(message)
                    : null,
                onOpenReply: _reply.openFor(context, message, _messageKeys),
                highlighted: _reply.highlighted == message.id,
                onViewProfile: widget.openProfile == null
                    ? null
                    : () => widget.openProfile!(target),
              ),
            ),
          ),
          DirectMessageComposer(
            module,
            reply: DirectMessageReplyStrip(_reply, peer: target.name),
            onSend: () => unawaited(send()),
            connection: _connection,
          ),
          if (widget.sendCommunityInvite != null &&
              !module.supportsTradeContext &&
              (widget.communityInviteAvailable?.value ?? true))
            Align(
              alignment: Alignment.centerLeft,
              child: StarBridgeActionButton(
                controlKey: const ValueKey('chat-send-organization-invitation'),
                kind: StarBridgeActionKind.quiet,
                onActivate: _openingInvite || !module.canSend || module.busy
                    ? null
                    : (source) => unawaited(
                        runStarBridgeActivation<void>(source, () async {
                          setState(() => _openingInvite = true);
                          try {
                            await widget.sendCommunityInvite!(context, module);
                          } finally {
                            if (mounted) setState(() => _openingInvite = false);
                          }
                        }),
                      ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const StandardIcon(StandardIconSemantic.groupAdd),
                    const SizedBox(width: 8),
                    Text(invitationSendText(context, 'sendTitle')),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

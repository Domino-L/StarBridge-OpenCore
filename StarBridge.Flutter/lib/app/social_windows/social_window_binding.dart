// dart format width=100
import '../../shared/relay_services.dart';
import 'window_generation.dart';
import 'window_notification.dart';
import 'social_window_transport.dart';
import 'window_draft_authority.dart';
import 'window_draft_flush_binding.dart';
import 'window_message_send.dart';
import 'window_message_history.dart';
import 'window_reply_capability.dart';
import 'window_message_groups.dart';
import '../../features/social_spaces/bridge_social_spaces.dart';

import 'dart:async';

import 'social_window_ports.dart' show protectedRelayedTradeChatRead;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../features/marketplace/marketplace_chat_controller.dart';
import '../../features/marketplace/marketplace_port.dart';
import '../../features/notifications/notification_inbox_controller.dart';
import '../../features/notifications/notification_activity_route.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../shared/guide/guide_scope.dart';
import '../diagnostics/loading_diagnostics.dart';
import '../diagnostics/loading_tour.dart';
import '../routing/room_invitation_destination.dart';
import 'social_window_codec.dart';
import 'social_window_guide_relay.dart';
import '../preferences/app_preferences_port.dart';
import 'window_presentation.dart';
import 'window_opening_source.dart';
import 'window_health_publisher.dart';
import 'window_opening_metrics.dart';
import 'window_partner_bubble.dart';
import 'window_chat_bubbles.dart';
import 'window_idle_reclaim.dart';
import '../../features/chat_bubble_appearance/chat_bubble_equipment.dart';

/// Primary-engine authority. Secondary engines never receive credentials,
/// a BridgeClientSession, or an arbitrary Host request capability.
class SocialWindowBinding {
  final WindowDraftAuthority _drafts;
  WindowDraftFlushBinding? _draftFlush;
  final _generation = WindowGeneration();
  void _syncGeneration() => _generation.followAccount(_opening, account?.value, scope);
  late final _idleReclaim = WindowIdleReclaim(channel);
  SocialWindowBinding({
    required this.kind,
    required this.messages,
    required this.inbox,
    required this.navigate,
    this.onOpeningFailed,
    this.openFriendsWindow,
    this.openChatWindow,
    this.openInvite,
    this.openOrder,
    this.sendInvite,
    this.sendInviteAvailable,
    this.sendInviteChanges,
    this.pointsShopAvailable,
    this.pointsShopChanges,
    this.openProfile,
    this.preferences,
    this.tradeChat,
    this.account,
    this.resolveIssue,
    this.bubble,
    this.partnerBubble,
    this.groups,
    this.receiptsAllowed,
    this.receiptChanges,
    WindowDraftAuthority? drafts,
    GuideHub? guide,
    MethodChannel? channel,
  }) : _drafts = drafts ?? WindowDraftAuthority(),
       channel = channel ?? MethodChannel('starbridge/$kind-primary') {
    if (kind == 'messages' && groups != null) {
      _groupHints = WindowGroupHints(groups!, pulse);
    }
    this.channel.setMethodCallHandler(_receive);
    _draftFlush = bindWindowDraftFlush(kind, this.channel, _drafts, _generation);
    this.guide = guide;
    _watchBubble();
    if (kind == 'messages' && tradeChat != null) {
      _tradePushSub = tradeChat!.port.chatPushes.listen((push) {
        _tradePushes.add({'serial': ++_tradeSerial, 'push': push});
        if (_tradePushes.length > 20) _tradePushes.removeAt(0);
        // A burst of pushes costs one snapshot, not one each (DL-138).
        _tradePulse ??= Timer(const Duration(milliseconds: 50), () {
          _tradePulse = null;
          pulse();
        });
      });
      tradeChat!.requests.addListener(pulse);
    }
    _invalidations = directMessageInvalidations(messages).listen(
      (event) => switch (event) {
        DirectMessageInvalidation.identityLost => _loseIdentity(),
        DirectMessageInvalidation.identityRefused => _refuseIdentity(),
        DirectMessageInvalidation.refresh => invalidate(),
      },
    );
    if (messages is DirectMessageActivityPort) {
      _activity = (messages as DirectMessageActivityPort).changes.listen((_) => pulse());
    }
    inbox.addListener(pulse);
    if(kind=='notifications') relayServices.addListener(pulse);
    if (kind == 'messages' && messages is DirectMessageReceptionPort) {
      _reception = (messages as DirectMessageReceptionPort).observeVisibleReception(
        () => !_disposed && _visible && _active,
      );
    }
    preferences?.projection.addListener(pulse);
    if (kind == 'messages') {
      account?.addListener(_followAccount);
      _followAccount();
    }
    account?.addListener(pulse);
    sendInviteChanges?.addListener(pulse);
    pointsShopChanges?.addListener(pulse);
    receiptChanges?.addListener(pulse);
    _unregisterTour = LoadingDiagnostics.registerTourWindow(
      kind,
      LoadingTourWindow(open: open, close: () => _notify('detach')),
    );
  }
  final String kind;
  late final _loading = WindowOpeningMetrics(kind);
  final bool Function()? receiptsAllowed;
  final Listenable? receiptChanges;
  bool get _allowReceipts => receiptsAllowed?.call() ?? true;
  final BridgeSocialSpaces? groups;
  WindowGroupHints? _groupHints;
  String? _groupTarget, _section;
  bool _groupRequested = false;
  late final _guideRelay = SocialWindowGuideRelay(enabled: kind == 'notifications', pulse: pulse);
  set guide(GuideHub? hub) => _guideRelay.guide = hub;
  final VoidCallback? onOpeningFailed;
  final Future<void> Function()? openFriendsWindow;
  final Future<void> Function()? openChatWindow;
  final AppPreferencesPort? preferences;

  /// The primary window's equipped chat bubble; only its selection is sent.
  final ChatBubbleEquipment? Function()? bubble;
  ChatBubbleEquipment? _bubbleWatched;
  void _watchBubble() {
    final current = kind == 'messages' && !_disposed ? bubble?.call() : null;
    if (identical(current, _bubbleWatched)) return;
    _bubbleWatched?.removeListener(pulse);
    _bubbleWatched = current?..addListener(pulse);
  }

  // A sign-in can replace the equipment; each snapshot follows the current one.
  ({String? itemId, Object? version})? get _bubbleSelection {
    _watchBubble();
    return _bubbleWatched?.selection;
  }

  /// D393/D400: resolve partner equipment here; send only its selection.
  final Future<({String? itemId, Object? version})?> Function(String ref)? partnerBubble;
  late final _partner = WindowPartnerBubble(_generation, partnerBubble, pulse);
  void _followPartner() => _partner.follow(
    kind == 'messages' && !_disposed
        ? _visibleTradeRef ?? _visibleRef ?? _target?.ref
        : null,
    _epoch,
  );
  Map<String, Object?>? get _partnerBubble {
    _followPartner();
    return _partner.snapshot;
  }

  final ValueListenable<AccountProjection>? account;
  final VoidCallback? resolveIssue;
  bool get _canResolveIssue =>
      kind == 'messages' &&
      resolveIssue != null &&
      account?.value.sessionState == AccountSessionState.reauthorizationRequired &&
      account!.value.canLogin;
  final DirectMessagesPort messages;
  final NotificationInboxController inbox;
  final Future<void> Function(String) navigate;
  final Future<void> Function(String)? openInvite;
  final Future<void> Function(String)? openOrder;
  final Future<void> Function(Conversation)? sendInvite;

  /// Whether the invitation entry is offered right now; it follows the account
  /// (a SCM-only account cannot deliver invitations to private chats).
  final bool Function()? sendInviteAvailable;
  final Listenable? sendInviteChanges;
  final bool Function()? pointsShopAvailable;
  final Listenable? pointsShopChanges;
  bool get _sendInviteShown => sendInvite != null && (sendInviteAvailable?.call() ?? true);
  final Future<void> Function(Conversation)? openProfile;
  final MarketplaceChatController? tradeChat;
  StreamSubscription<Map<String, Object?>>? _tradePushSub;
  Timer? _tradePulse;
  final _tradePushes = <Map<String, Object?>>[];
  int _tradeSerial = 0;
  final Map<String, Conversation> _known = {};
  bool _active = false;
  void Function()? _unregisterTour;
  String? _visibleRef;
  String? _visibleTradeRef;
  int _tradeReadRevision = 0;
  String? get visibleConversationKey =>
      _active && _visible ? _known[_visibleRef]?.conversationKey : null;
  final MethodChannel channel;
  StreamSubscription<void>? _invalidations, _activity;
  bool _disposed = false, _visible = false, _openingNow = false;
  int _opening = 0, _revision = 0, _epoch = 0, _targetVersion = 0;
  DirectMessageReceiveLease? _reception;
  late final _health = WindowHealthPublisher(
    enabled: kind == 'messages' && messages is DirectMessageActivityHealthPort,
    current: () => !_disposed && _visible && _active,
    healthy: () =>
        messages is DirectMessageActivityHealthPort &&
        (messages as DirectMessageActivityHealthPort).activityHealthy,
    publish: () {
      _syncGeneration();
      unawaited(_notify('activityHealth', _healthPacket));
    },
  );
  Map<String, Object?> get _healthPacket => _health.packet(_opening, scope);
  String _openingSource = 'programmatic';
  final String _instance = DateTime.now().microsecondsSinceEpoch.toString();
  Conversation? _target;
  String get scope => '$_instance:$_epoch';
  Map<String, Object?> get snapshot => {
    'opening': _opening,
    'revision': _revision,
    'openingSource': _openingSource,
    if (preferences != null)
      'frame': encodeWindowFrame(preferences!.projection.value.effective, kind),
    if (kind == 'messages') ...{'activityScope': scope, 'activityHealth': _healthPacket},
    if (preferences != null)
      'presentation': encodeWindowPresentation(preferences!.projection.value.effective),
    'view': jsonEncode({
      'scope': scope,
      'drafts': kind == 'messages' && _drafts.owner(account?.value) != null,
      if(kind=='notifications') ...relayServices.packet,
      if (kind == 'notifications') 'windowsNotice': _guideRelay.snapshot,
      if (kind == 'notifications') 'pointsShopAvailable': pointsShopAvailable?.call() ?? false,
      if (kind == 'notifications') 'activitiesVisible': inbox.activitiesVisible,
      if (kind == 'notifications') 'scheduleNoticesVisible': inbox.scheduleNoticesVisible,
      'targetVersion': _targetVersion,
      'groups': groups?.available == true && !_accountBlocked,
      if (kind == 'messages') 'allowReceipts': _allowReceipts,
      'groupRevision': _groupHints?.revision,
      'groupGeneration': groups?.session.activeGeneration,
      'groupTarget': _groupTarget,
      'section': _section,
      'groupRequested': _groupRequested,
      'identityLosses': _identityLosses,
      'identityRefusals': _identityRefusals,
      if (account != null)
        'account': {
          'state': account!.value.sessionState.name,
          'notOpened': account!.value.compatibility.relayAccountFeaturesUnavailable,
          'resolveIssue': _canResolveIssue,
        },
      'openInvite': openInvite != null,
      'sendInvite': _sendInviteShown,
      'openProfile': openProfile != null,
      if (_target != null) 'target': encodeConversation(_target!),
      'supportsSending':
          messages is DirectMessageSender && (messages as DirectMessageSender).supportsSending,
      'replyCapable': messages is DirectMessageReplyPort,
      'coreEnabled': directMessagesUseCore(messages),
      'supportsTradeContext':
          messages is DirectMessageTradePort &&
          (messages as DirectMessageTradePort).supportsTradeContext,
      'supportsRead':
          messages is DirectReadReceiptPort &&
          (messages as DirectReadReceiptPort).supportsReadReceipts,
      if (kind == 'messages') ...{
        'bubble': WindowChatBubbles.encode(_bubbleSelection),
        'partnerBubble': _partnerBubble,
      },
      'viewerAvatar': messages is DirectViewerAvatarPort
          ? (messages as DirectViewerAvatarPort).viewerAvatar
          : null,
      if (kind == 'messages' && tradeChat != null && !tradeChat!.unified) ...{
        'tradeChat': true,
        'tradePushes': _tradePushes,
        if (tradeChat!.pendingRef case final ref?)
          'tradeRequest': {
            'serial': tradeChat!.requests.value,
            'ref': ref,
            if (tradeChat!.attachment case final attach?) ...{
              'orderNumber': attach.orderNumber,
              'label': attach.label,
            },
          },
      },
    }),
  };

  /// D561: prepare a hidden engine without showing, focusing or snapshotting.

  Future<bool> prepare() async {
    if (_disposed) return false;
    _idleReclaim.pause();
    final sent = _generation.stamp;
    try {
      return await _generation.guarded(() => channel.invokeMethod<bool>('prepare')) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      if (_generation.isCurrent(sent) && !_disposed && !_visible) {
        _idleReclaim.resume();
      }
    }
  }

  Future<bool> open({
    Conversation? target,
    String? groupTarget,
    bool group = false,
    bool trade = false,
    String? tradeReference,
  }) async {
    if (_disposed) return false;
    _idleReclaim.cancel();
    if (trade || group || groupTarget != null || target != null) {
      _groupRequested = target == null && (group || groupTarget != null);
      _groupTarget = _groupRequested ? groupTarget : null;
      _section = trade && !_groupRequested && target == null ? 'trade' : null;
      _target = target;
      if (target != null) _known[target.ref] = target;
      _targetVersion++;
    }
    if (trade) {
      if (tradeReference != null) {
        tradeChat?.requestOpen(tradeReference);
      } else if (tradeChat?.pendingRef == null) {
        tradeChat?.requestShow();
      }
    }
    if (_openingNow) {
      pulse();
      return true;
    }
    _openingNow = true;
    final starting = !_visible;
    if (starting) {
      _openingSource = captureWindowOpeningSource().name;
      _opening++;
      _syncGeneration();
      _loading.record(LoadingAuxiliaryPhase.request, _opening);
      _visible = true;
    }
    final sent = _generation.stamp;
    try {
      final request = _pendingTradeRequest;
      final shown =
          await _generation.guarded(() => channel.invokeMethod<bool>('show', snapshot)) == true;
      if (!shown) _visible = false;
      if (shown) _tradeRequestDelivered(request);
      if (shown && starting) {
        _loading.record(LoadingAuxiliaryPhase.shown, _opening);
      }
      return shown;
    } on WindowStaleResult {
      return false;
    } on PlatformException {
      _visible = false;
      return false;
    } on MissingPluginException {
      _visible = false;
      return false;
    } finally {
      _openingNow = false;
      if (_generation.isCurrent(sent)) {
        _health.sync();
      }
    }
  }

  void invalidate() {
    if (_disposed) return;
    _epoch++;
    _syncGeneration();
    _guideRelay.invalidate();
    _known.clear();
    _visibleRef = null;
    _visibleTradeRef = null;
    _target = null;
    _groupTarget = null;
    _groupRequested = false;
    _targetVersion++;
    messages.cancel();
    pulse();
  }

  int _identityLosses = 0, _identityRefusals = 0;

  /// R2: identity loss survives dropped snapshots, clears targets/known refs
  /// and refuses message RPCs until the account can prove its identity again.
  bool _accountBlocked = false;
  void _followAccount() {
    if (_drafts.follow(account?.value)) invalidate();
    _syncGeneration();
    final state = account?.value.sessionState;
    final blocked =
        state == AccountSessionState.reauthorizationRequired ||
        state == AccountSessionState.signedOut;
    if (blocked == _accountBlocked) return;
    _accountBlocked = blocked;
    if (blocked) _loseIdentity();
  }

  void _refuseIdentity() {
    if (_disposed) return;
    _identityRefusals++;
    pulse();
  }

  void _loseIdentity() {
    if (_disposed) return;
    _identityLosses++;
    _known.clear();
    _visibleRef = null;
    _visibleTradeRef = null;
    _target = null;
    _groupTarget = null;
    _groupRequested = false;
    _targetVersion++;
    pulse();
  }

  void pulse() {
    if (_disposed) return;
    _health.advance();
    _revision++;
    if (_opening > 0) unawaited(_sendSnapshot());
  }

  Future<void> _sendSnapshot() async {
    final request = _pendingTradeRequest;
    if (await sendSocialWindowSnapshot(_generation, channel, snapshot)) {
      _tradeRequestDelivered(request);
    }
  }

  (int, String)? get _pendingTradeRequest => switch (tradeChat?.pendingRef) {
    final ref? => (tradeChat!.requests.value, ref),
    _ => null,
  };
  void _tradeRequestDelivered((int, String)? request) {
    if (_disposed || !_visible || request == null) return;
    if (_pendingTradeRequest == request) tradeChat!.takeRequest();
  }

  Future<void> _notify(String method, [Object? value]) =>
      notifySocialWindow(_generation, channel, method, value);
  Future<Object?> _receive(MethodCall call) =>
      windowReadResponse(() => _generation.guarded(() => _handle(call)));
  Future<Object?> _handle(MethodCall call) async {
    final a = call.arguments;
    if (_disposed || a is! Map || a['opening'] != _opening) {
      throw PlatformException(code: 'window.stale');
    }
    if (call.method == 'contentShown') {
      _loading.record(LoadingAuxiliaryPhase.contentPainted, _opening);
      return true;
    }
    if (call.method == 'openingFailed') {
      if (!_visible) return false;
      _tradeReadRevision++;
      _visible = false;
      _active = false;
      _health.sync();
      onOpeningFailed?.call();
      return true;
    }
    if (call.method == 'hidden') {
      try {
        _drafts.flush();
      } finally {
        _idleReclaim.hidden();
        _tradeReadRevision++;
        _visible = false;
        _active = false;
        _health.sync();
      }
      return true;
    }
    if (call.method == 'engineCreated') {
      final from = a['beginWallUs'], to = a['endWallUs'], surface = _loading.surface;
      if (from is int && to is int && surface != null) {
        LoadingMetrics.current?.auxiliaryEngine(surface, from, to);
      }
      return true;
    }
    if (call.method == 'viewportActive') {
      if (_active != (a['active'] == true)) _tradeReadRevision++;
      _active = a['active'] == true;
      _health.sync();
      return true;
    }
    final op = a['op'];
    // Hidden engines still flush before native reclaim destroys them.
    if (call.method == 'rpc' &&
        kind == 'messages' &&
        a['scope'] == scope &&
        _drafts.acceptsFromWindow(op, _visible)) {
      return _drafts.handle(op, a, account?.value);
    }
    // R2/R3: refuse blocked/retired reads even if their retirement snapshot
    // was dropped. Other stale requests still receive window.stale.
    if (call.method == 'rpc' &&
        _visible &&
        kind == 'messages' &&
        (_accountBlocked || a['scope'] != scope) &&
        const {
          'directory',
          'history',
          'send',
          'sendTrade',
          'sendReply',
          'repliesAvailable',
          'markRead',
        }.contains(op)) {
      throw PlatformException(code: 'messages.read.identity_lost');
    }
    if (call.method != 'rpc' || !_visible || a['scope'] != scope) {
      throw PlatformException(code: 'window.stale');
    }
    final epoch = _epoch;
    Object? result;
    if(op=='serviceUpdate' && kind=='notifications'){relayServices.requested?.call();return true;}
    if (op == 'windowsNotice') {
      final result = await _generation.guarded(() => _guideRelay.act(a['args']));
      if (_disposed ||
          epoch != _epoch ||
          a['scope'] != scope ||
          a['opening'] != _opening ||
          !_visible) {
        throw PlatformException(code: 'window.stale');
      }
      return result;
    }
    if (op == 'viewport') {
      final tradeRef = a['tradeRef'] as String?;
      if (_visibleTradeRef != tradeRef) _tradeReadRevision++;
      _visibleTradeRef = tradeRef;
      _visibleRef = a['ref'] is String && _known.containsKey(a['ref']) ? a['ref'] as String : null;
      _followPartner();
      return true;
    }
    final route = a['route'];
    final activity = op == 'navigate' && kind == 'notifications' && route is String
        ? resolveActivityInboxRoute(inbox.items, route)
        : null;
    if (op == 'openChatWindow' && kind == 'notifications' && openChatWindow != null) {
      await _generation.guarded(openChatWindow!);
      result = true;
    } else if (op == 'navigate' &&
        (activity != null ||
            const [
              // The popup's 登录 opens account settings in the main window.
              '/settings/account',
              '/profile',
              '/rooms',
              '/rooms/invitations',
              '/communities',
              '/overlay',
              '/account-safety',
              '/points-shop',
              '/marketplace?section=trades',
            ].contains(a['route']) ||
            a['route'] is String && isRoomInvitationDestination(a['route'] as String))) {
      await _generation.guarded(() => navigate(activity ?? route as String));
      result = true;
    } else if (kind == 'messages' &&
        op == 'openOrder' &&
        openOrder != null &&
        a['reference'] is String &&
        RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(a['reference'] as String)) {
      await _generation.guarded(() => openOrder!(a['reference'] as String));
      result = true;
    } else if (kind == 'messages' && op == 'openFriendsWindow' && openFriendsWindow != null) {
      await _generation.guarded(() => openFriendsWindow!());
      result = true;
    } else if (kind == 'messages' &&
        op == 'profile' &&
        openProfile != null &&
        _known[a['ref']] != null) {
      await _generation.guarded(() => openProfile!(_known[a['ref']]!));
      result = true;
    } else if (kind == 'messages' && op == 'resolveIssue' && _canResolveIssue) {
      resolveIssue!();
      result = true;
    } else if (kind == 'messages' &&
        op == 'openInvite' &&
        openInvite != null &&
        a['code'] is String &&
        RegExp(r'^[A-Za-z0-9_-]{6,40}$').hasMatch(a['code'] as String)) {
      await _generation.guarded(() => openInvite!(a['code'] as String));
      result = true;
    } else if (kind == 'messages' &&
        op == 'sendInvite' &&
        _sendInviteShown &&
        _known[a['ref']] != null) {
      await _generation.guarded(() => sendInvite!(_known[a['ref']]!));
      result = true;
    } else if (kind == 'notifications') {
      if (op == 'refresh') {
        final automatic = a['reuseFresh'] == true;
        // DL-138: automatic refresh shows fresh cached rows while updating;
        // explicit refresh waits for its read.
        if (automatic && inbox.ready && inbox.error == null) {
          unawaited(_generation.guarded(() => inbox.refresh(reuseFresh: true)));
        } else {
          await _generation.guarded(() => inbox.refresh(reuseFresh: automatic));
        }
      } else if (op == 'loadMore') {
        await _generation.guarded(() => inbox.loadMore());
      } else if (op == 'markRead' && a['refs'] is List && (a['refs'] as List).length <= 5000) {
        final refs = (a['refs'] as List).whereType<String>().toSet();
        await _generation.guarded(
          () => inbox.markRead(
            inbox.items
                .where((item) => refs.contains(item.readKey) || refs.contains(item.reference))
                .toList(),
          ),
        );
      } else {
        throw PlatformException(code: 'window.invalid');
      }
      result = {
        'items': inbox.items.map(encodeInbox).toList(),
        'ready': inbox.ready,
        'scmHasMore': inbox.scmHasMore,
        'scmPartial': inbox.scmPartial,
        'scmHistoryLimit': inbox.scmHistoryLimit,
        'skippedItems': inbox.skippedItems,
        'error': inbox.error,
      };
    } else if (kind == 'messages' &&
        op == 'trade' &&
        tradeChat != null &&
        // 解除拉黑 from a conversation is the one records operation relayed.
        (a['records'] == true
            ? a['operation'] == 'unblock' && tradeChat!.port is MarketplaceRecordsPort
            : windowTradeOperations.contains(a['operation'])) &&
        (a['input'] == null || a['input'] is Map)) {
      final input = Map<String, Object?>.from(a['input'] as Map? ?? const {});
      final chat = tradeChat!;
      final port = chat.port;
      final operation = a['records'] == true ? null : a['operation'] as String;
      final revision = _tradeReadRevision;
      bool admitted() =>
          !_disposed &&
          _visible &&
          _active &&
          epoch == _epoch &&
          a['scope'] == scope &&
          revision == _tradeReadRevision &&
          input['ref'] is String &&
          input['ref'] == _visibleTradeRef;
      final applyConversations = operation == 'conversations'
          ? chat.captureRelayedConversations()
          : null;
      final applyRead = operation == 'read' && input['ref'] is String
          ? chat.captureRead(input['ref'] as String)
          : null;
      final applyUnread = operation == 'unread' ? chat.captureUnreadQuery() : null;
      try {
        result = operation == 'displayed'
            ? chat.activity.acceptDisplay(
                input,
                () => !_accountBlocked && admitted(),
                source: (scope, a['opening']),
              )
            : operation == null
            ? await _generation.guarded(
                () => (port as MarketplaceRecordsPort).records('unblock', input),
              )
            : operation == 'read'
            ? await _generation.guarded(() => protectedRelayedTradeChatRead(chat, input, admitted))
            : await _generation.guarded(() => port.chat(operation, input));
      } on MarketplaceTradeError catch (failure) {
        throw PlatformException(code: failure.code);
      }
      if (result case MarketRow data when data['rows'] is List) {
        applyConversations?.call(data);
      }
      if (result case {'confirmed': true}) applyRead?.call();
      if (result case {'count': final num count}) {
        applyUnread?.call(count.toInt());
      }
    } else if (kind == 'messages' && op == 'groups' && groups != null && !_accountBlocked) {
      if (a['operation'] == 'markRead' && !_allowReceipts) {
        throw PlatformException(code: 'window.stale');
      }
      result = await relayWindowGroup(
        groups!,
        a,
        windowGeneration: _generation,
        current: () => !_disposed && epoch == _epoch && a['scope'] == scope,
      );
    } else if (op == 'repliesAvailable') {
      result = await windowRepliesAvailable(messages, generation: _generation);
    } else if (op == 'directory') {
      final reader = messages;
      final rows = a['published'] == true && reader is DirectMessageDirectoryUpdatesPort
          ? await _generation.guarded(
              () => (reader as DirectMessageDirectoryUpdatesPort).receiveDirectory(),
            )
          : await _generation.guarded(() => reader.directory());
      if (epoch == _epoch) {
        for (final row in rows) {
          _known[row.ref] = row;
        }
      }
      result = rows.map(encodeConversation).toList();
    } else {
      final ref = a['ref'];
      if (ref is! String || ref.isEmpty || ref.length > 256) {
        throw PlatformException(code: 'window.invalid');
      }
      if (op == 'history' && validWindowHistory(a)) {
        result = await readWindowHistory(messages, ref, a, generation: _generation);
      } else if (const ['send', 'sendTrade', 'sendReply'].contains(op) &&
          messages is DirectMessageSender &&
          a['text'] is String &&
          (a['text'] as String).trim().isNotEmpty &&
          (a['text'] as String).length <= 1000 &&
          a['id'] is String &&
          RegExp(r'^[a-f0-9]{32}$').hasMatch(a['id'] as String)) {
        result = await sendWindowMessage(messages, ref, a, generation: _generation);
      } else if (op == 'markRead' &&
          messages is DirectReadReceiptPort &&
          a['through'] is int &&
          (a['through'] as int) > 0) {
        if (!_allowReceipts) throw PlatformException(code: 'window.stale');
        final read = await _generation.guarded(
          () => (messages as DirectReadReceiptPort).markRead(ref, a['through'] as int),
        );
        result = {'through': read.through, 'unread': read.unread};
      } else {
        throw PlatformException(code: 'window.invalid');
      }
    }
    if (_disposed || epoch != _epoch || a['scope'] != scope) {
      throw PlatformException(code: 'window.stale');
    }
    return result;
  }

  void dispose() {
    if (_disposed) return;
    _draftFlush?.dispose();
    try {
      _drafts.flush();
    } finally {
      _guideRelay.dispose();
      _partner.dispose();
      _idleReclaim.dispose();
      _groupHints?.dispose();
      _disposed = true;
      _bubbleWatched?.removeListener(pulse);
      _bubbleWatched = null;
      _unregisterTour?.call();
      _health.dispose();
      _reception?.dispose();
      _visible = false;
      _epoch++;
      _syncGeneration();
      channel.setMethodCallHandler(null);
      inbox.removeListener(pulse);
    relayServices.removeListener(pulse);
      tradeChat?.requests.removeListener(pulse);
      unawaited(_tradePushSub?.cancel());
      _tradePulse?.cancel();
      preferences?.projection.removeListener(pulse);
      account?.removeListener(pulse);
      account?.removeListener(_followAccount);
      sendInviteChanges?.removeListener(pulse);
      pointsShopChanges?.removeListener(pulse);
      receiptChanges?.removeListener(pulse);
      unawaited(_activity?.cancel());
      unawaited(_invalidations?.cancel());
      unawaited(messages.close());
      unawaited(_notify('detach'));
    }
  }
}

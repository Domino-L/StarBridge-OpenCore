import '../../shared/relay_services.dart';
import '../../features/common/sanction_notice.dart';
import '../../features/common/chat_receipt_scope.dart';
import '../routing/chat_window_entry.dart';
import 'window_generation.dart';
import 'window_drafts.dart';
import '../../shared/conversation_drafts.dart';
import 'chat_window_title.dart';
import 'window_message_groups.dart';
import '../../features/social_spaces/message_groups.dart';
import '../../shared/trade_chat_slot.dart';
import '../../shared/guide/guide_windows_notice.dart';
import '../../shared/auxiliary_window_memory.dart';
import '../../design_system/interaction/faded_name_tip.dart';

import 'dart:async';

import '../../shared/draft_flush.dart';

import 'dart:io';

import '../diagnostics/loading_diagnostics.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../design_system/scrolling/starbridge_scroll_behavior.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../localization/app_strings.dart';
import 'window_presentation.dart';
import 'window_opening_source.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../features/common/social_read_activity.dart';
import '../../features/marketplace/marketplace_chat_read_state.dart';
import '../routing/open_destination_intent.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../../features/direct_messages/chat_window_list_style.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../features/direct_messages/direct_messages_page.dart';
import '../../features/marketplace/marketplace_chat_controller.dart';
import '../composition/trade_chat_composition.dart';
import '../../features/notifications/notification_inbox_page.dart';
import '../../features/points_shop/points_scope.dart';
import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_message_identity_notice.dart';
import 'social_window_codec.dart';
import 'social_window_frame.dart';
import 'social_window_ports.dart';
import 'window_chat_bubbles.dart';
import '../runtime/frame_governor.dart';

void runSocialWindow(String kind) {
  final surface = switch (kind) {
    'messages' => LoadingAuxiliarySurface.messages,
    'notifications' => LoadingAuxiliarySurface.notifications,
    _ => null,
  };
  if (surface == null) {
    StarBridgeBinding.ensureInitialized(FrameSurface.messages);
    runApp(SocialWindowApp(kind: kind));
    return;
  }
  LoadingDiagnostics.runAuxiliary(
    Platform.environment,
    surface,
    () => runApp(SocialWindowApp(kind: kind)),
  );
}

class SocialWindowApp extends StatefulWidget {
  const SocialWindowApp({required this.kind, super.key});
  final String kind;
  @override
  State<SocialWindowApp> createState() => _SocialWindowAppState();
}

class _SocialWindowAppState extends State<SocialWindowApp> {
  final _generation = WindowGeneration();
  final _memory = AuxiliaryWindowMemory();
  final _bubbles = WindowChatBubbles();
  late final MethodChannel channel = MethodChannel(
    'starbridge/${widget.kind}-surface',
  );
  Map _view = const {};
  WindowPresentation _presentation = const WindowPresentation();
  InteractionSource _openingSource = InteractionSource.programmatic;
  int _opening = 0, _revision = -1, _targetVersion = -1;
  bool _active = false, _maximized = false, _failed = false;
  bool _hasSnapshot = false;
  bool _noticeSending = false;
  int _noticeRequest = 0;

  Future<void> _noticeAction(String op) async {
    if (_noticeSending || (_view['windowsNotice'] as Map?)?['busy'] == true) {
      return;
    }
    final serial = ++_noticeRequest;
    _noticeSending = true;
    try {
      await _request(_view['scope'] as String, 'windowsNotice', {
        'args': {'op': op},
      });
    } on Object {
      // The primary snapshot owns the result; retired replies do not alter it.
    }
    if (!mounted || serial != _noticeRequest) return;
    _noticeSending = false;
  }

  Widget? get _windowsNotice => _view['windowsNotice'] is Map
      ? GuideWindowsNoticeCardView(
          on: (_view['windowsNotice'] as Map)['on'] == true,
          busy: (_view['windowsNotice'] as Map)['busy'] == true,
          failed: (_view['windowsNotice'] as Map)['failed'] == true,
          onEnable: () => unawaited(_noticeAction('enable')),
          onLater: () => unawaited(_noticeAction('later')),
          onClose: () => unawaited(_noticeAction('close')),
        )
      : null;
  WindowMessagesPort? _port;
  WindowDrafts? _drafts;
  WindowMessageGroups? _groups;
  DirectMessagesModule? _messages;
  WindowInboxController? _inbox;
  // 0.7.2 G9: 交易消息 through the primary engine.
  WindowTradeChatPort? _tradePort;
  MarketplaceChatController? _trade;
  int _tradeRequest = 0;
  Conversation? _target;
  String? _reportedRef;
  String? _reportedTradeRef;
  String? _reportedTitle;

  /// The chat window title names the open conversation and the unread total
  /// (ChatFlash074); the native window shows it on the taskbar thumbnail.
  void _reportTitle() {
    final messages = _messages;
    if (widget.kind != 'messages' || messages == null || !mounted) return;
    final title = chatWindowTitle(
      AppStrings.resolve(_presentation.locale),
      selected: messages.selected,
      // Every conversation, not just the current tab (R1 P2-2): the same
      // total as the unread badge.
      rows: messages.rows,
    );
    if (title == _reportedTitle) return;
    _reportedTitle = title;
    unawaited(
      _generation
          .guarded(() => channel.invokeMethod<void>('title', title))
          .catchError((Object _) {}),
    );
  }

  void _reportViewport() {
    _reportTitle();
    final ref = _messages?.selected?.ref;
    final tradeRef = _trade?.readVisible == true ? _trade?.openRef : null;
    if (ref == _reportedRef && tradeRef == _reportedTradeRef) return;
    _reportedRef = ref;
    _reportedTradeRef = tradeRef;
    unawaited(
      _request(_view['scope'] as String, 'viewport', {
        'ref': ref,
        'tradeRef': tradeRef,
      }).catchError((_) => null),
    );
  }

  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      if (call.method == 'flushDrafts') {
        await _generation.guarded(
          () => flushDraftStores([() async => _drafts?.flush()]),
        );
        return true;
      }
      if (call.method == 'captureIdleState') {
        _memory.values['scope'] = _view['scope'];
        _memory.values['targetVersion'] = _targetVersion;
        _memory.values['conversation'] = _messages?.selected == null
            ? null
            : (encodeConversation(_messages!.selected!)
                ..remove('orderContext'));
        _memory.values['tradeRef'] = _trade?.openRef;
        _memory.values['groupKey'] = _groups?.groups.selected?.ref.key;
        _memory.values['groupFilter'] = _groups?.groups.filter.name;
        final captured = _memory.capture();
        try {
          await _generation.guarded(() async {
            await flushDraftStores([
              () async => _drafts?.flush(),
            ], timeout: const Duration(seconds: 3));
          });
        } catch (_) {
          return {'canReclaim': false};
        }
        captured['canReclaim'] =
            captured['canReclaim'] == true &&
            !(_drafts == null
                ? (_messages?.hasUnsentInput ?? false)
                : (_messages?.outbox.hasUnconfirmed ?? false)) &&
            !(_trade?.outgoing.isNotEmpty ?? false) &&
            (_trade?.attachment == null ||
                (_drafts != null &&
                    _memory.capturesDraft('trade:${_trade?.openRef}')));
        return captured;
      }
      if (call.method == 'snapshot') _accept(call.arguments);
      if (call.method == 'activityHealth') {
        _port?.acceptActivityHealth(call.arguments);
      }
      if (call.method == 'windowState' && mounted && call.arguments is bool) {
        setState(() => _maximized = call.arguments as bool);
      }
      if (call.method == 'viewportActive' &&
          mounted &&
          call.arguments is bool) {
        setState(() => _active = call.arguments as bool);
        if (!_active) {
          unawaited(_drafts?.flush().catchError((Object _) {}));
        }
        if (_active) {
          _pulse();
          _groups?.refresh();
        }
      }
    });
    unawaited(_ready());
  }

  Future<void> _ready() async {
    try {
      _accept(
        await _generation.guarded(() => channel.invokeMethod<Object?>('ready')),
      );
    } on WindowStaleResult {
      return;
    } catch (_) {
      if (mounted && !_hasSnapshot) setState(() => _failed = true);
    }
  }

  Future<Object?> _request(
    String scope,
    String op,
    Map<String, Object?> args,
  ) async {
    if (!mounted || scope != _view['scope']) {
      throw PlatformException(code: 'window.stale');
    }
    final result = await _generation.guarded(
      () => channel.invokeMethod<Object?>('rpc', {
        ...args,
        'op': op,
        'scope': scope,
        'opening': _opening,
      }),
    );
    if (!mounted || scope != _view['scope']) {
      throw PlatformException(code: 'window.stale');
    }
    return result;
  }

  void _accept(Object? payload) {
    if (!mounted ||
        payload is! Map ||
        payload['opening'] is! int ||
        payload['revision'] is! int ||
        payload['view'] is! String) {
      return;
    }
    final opening = payload['opening'] as int,
        revision = payload['revision'] as int;
    if (opening < _opening || (opening == _opening && revision < _revision)) {
      return;
    }
    final view = jsonDecode(payload['view'] as String);
    if (view is! Map || view['scope'] is! String) return;
    if (!_hasSnapshot) {
      _memory.restore(payload['retainedState']);
      if (_memory.values['scope'] != view['scope']) _memory.values.clear();
      if (_memory.values['targetVersion'] != view['targetVersion']) {
        _memory.values.remove('tradeTab');
        _memory.values.remove('tradeRef');
      }
    }
    final newOpening = opening > _opening;
    if (newOpening && opening > 0) {
      final surface = switch (widget.kind) {
        'messages' => LoadingAuxiliarySurface.messages,
        'notifications' => LoadingAuxiliarySurface.notifications,
        _ => null,
      };
      if (surface != null) {
        LoadingMetrics.current?.route(surface.route);
        LoadingMetrics.current?.auxiliaryOpening(
          surface,
          LoadingAuxiliaryPhase.snapshot,
          opening,
        );
      }
    }
    _generation.update(
      opening: opening,
      state: view['account'] is Map ? view['account']['state'] : null,
      scope: view['scope'],
    );
    final changed = view['scope'] != _view['scope'];
    final groupChanged = view['groupRevision'] != _view['groupRevision'];
    final groupRetired =
        _hasSnapshot &&
        (view['identityLosses'] != _view['identityLosses'] ||
            _groups != null &&
                _groups!.session.activeGeneration != view['groupGeneration']);
    if (changed && _hasSnapshot) _memory.values.clear();
    setState(() {
      if (changed || newOpening) {
        _noticeRequest++;
        _noticeSending = false;
      }
      if (opening != _opening) {
        _openingSource = decodeWindowOpeningSource(payload['openingSource']);
      }
      _opening = opening;
      _revision = revision;
      _view = view;
      if(widget.kind=='notifications') relayServices.acceptWindow(view,()=>unawaited(_request(view['scope'] as String,'serviceUpdate',{})));
      _presentation = WindowPresentation.decode(payload['presentation']);
      // This engine has its own frame governor: follow the user's setting.
      performanceModePreference.value = _presentation.performanceMode;
      // A language change renames the window too (R1 P3).
      scheduleMicrotask(_reportTitle);
      _failed = false;
      if (groupRetired) {
        _groups?.dispose();
        _groups = null;
      }
      if (changed) {
        _groups?.dispose();
        _groups = null;
        _messages?.dispose();
        _inbox?.dispose();
        _trade?.dispose();
        unawaited(_tradePort?.close());
        _messages = null;
        _inbox = null;
        _trade = null;
        _tradePort = null;
        _tradeRequest = 0;
        _target = null;
        _targetVersion = -1;
        _reportedRef = null;
        _reportedTradeRef = null;
        final scope = view['scope'] as String;
        Future<Object?> request(String op, Map<String, Object?> args) =>
            _request(scope, op, args);
        if (widget.kind == 'messages') {
          _port = WindowMessagesPort(
            request,
            () => _view,
            generation: _generation,
          );
          _drafts = view['drafts'] == true
              ? WindowDrafts(request, _generation)
              : null;
          _messages = DirectMessagesModule(_port!, drafts: _drafts);
          _messages!.addListener(_reportViewport);
          if (view['tradeChat'] == true) {
            _tradePort = WindowTradeChatPort(request, generation: _generation);
            _trade = MarketplaceChatController(_tradePort!);
            _trade!.addListener(_reportViewport);
            if (_memory.values['tradeRef'] case final String ref) {
              _trade!.requestOpen(ref);
            }
          }
        } else {
          _inbox = WindowInboxController(request, generation: _generation);
        }
      }
      if (widget.kind == 'messages' &&
          (view['groups'] == true) != (_groups != null)) {
        _groups?.dispose();
        _groups = null;
        if (view['groups'] == true) {
          final scope = view['scope'] as String;
          _groups = WindowMessageGroups(
            (op, args) => _request(scope, op, args),
            view['groupGeneration'] as int? ?? 0,
            windowGeneration: _generation,
          );
          _targetVersion = -1;
        }
      }
      if (_targetVersion != view['targetVersion']) {
        _targetVersion = view['targetVersion'] as int? ?? 0;
        final restoringTarget =
            !_hasSnapshot && _memory.values['targetVersion'] == _targetVersion;
        _target = view['target'] is Map
            ? decodeConversation(view['target'] as Map)
            : null;
        if (!_hasSnapshot &&
            _memory.values['targetVersion'] == _targetVersion &&
            _memory.values.containsKey('conversation')) {
          final conversation = _memory.values['conversation'];
          _target = conversation is Map
              ? decodeConversation(conversation)
              : null;
        }
        final groupKey =
            !_hasSnapshot && _memory.values['targetVersion'] == _targetVersion
            ? _memory.values['groupKey']
            : view['groupTarget'];
        if (_target != null && !restoringTarget) {
          _memory.values['tradeTab'] = false;
        }
        if (view['section'] == 'trade' && !restoringTarget) {
          _groups?.groups.close();
          if (_messages?.selected != null) _messages!.back();
          _groups?.groups.setFilter(MessagesFilter.trade);
          _memory.values['tradeTab'] = true;
        }
        if ((groupKey is String || view['groupRequested'] == true) &&
            (!restoringTarget || _memory.values['tradeTab'] != true)) {
          _memory.values['tradeTab'] = false;
          _groups?.openTarget(groupKey as String?);
        }
        if (!_hasSnapshot &&
            _memory.values['targetVersion'] == _targetVersion) {
          final filter = MessagesFilter.values
              .where((v) => v.name == _memory.values['groupFilter'])
              .firstOrNull;
          if (filter != null) _groups?.groups.setFilter(filter);
        }
      }
      _hasSnapshot = true;
    });
    _inbox?.acceptActivityGate(
      view['activitiesVisible'] == true,
      schedules: view['scheduleNoticesVisible'] == true,
    );
    _tradePort?.accept(view['tradePushes']);
    if (view['tradeRequest']
        case {'serial': final int serial, 'ref': final String ref}
        when serial > _tradeRequest &&
            _trade != null &&
            view['groupRequested'] != true &&
            view['target'] is! Map) {
      _tradeRequest = serial;
      final request = view['tradeRequest'] as Map;
      _memory.values['tradeTab'] = true;
      _trade!.requestOpen(
        ref,
        attach: request['orderNumber'] is String && request['label'] is String
            ? MarketChatAttachment(
                request['orderNumber'] as String,
                request['label'] as String,
              )
            : null,
      );
    }
    _port?.bindActivityWindow(_opening, view['scope'] as String);
    _port?.acceptActivityHealth(payload['activityHealth']);
    // The equipped bubble follows the account scope; only the selection arrives.
    if (_bubbles.accept(
          view['account'] is Map ? view['scope'] : null,
          view['bubble'],
          view['partnerBubble'],
        ) &&
        mounted) {
      setState(() {});
    }
    final account = view['account'];
    if (account is Map) {
      _trade?.updateAccountPhase(
        tradeChatAccountPhase(
          AccountSessionState.values
              .where((state) => state.name == account['state'])
              .firstOrNull,
        ),
      );
      _messages?.updateAccountAccess(
        signedOut: account['state'] == AccountSessionState.signedOut.name,
        authorizationExpired:
            account['state'] ==
            AccountSessionState.reauthorizationRequired.name,
      );
    }
    final identityChanged =
        _port?.acceptIdentity(
          view['identityLosses'],
          view['identityRefusals'],
        ) ??
        false;
    _port?.acceptAccount(account);
    if (groupChanged && !changed) _groups?.refresh();
    if (!changed && !identityChanged) _pulse();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && opening == _opening) {
        unawaited(_notify('painted', {'opening': opening}));
      }
    });
    // An identical view still needs a new opening's painted acknowledgement,
    // including while the secondary engine's lifecycle disables normal frames.
    if (newOpening) SchedulerBinding.instance.scheduleForcedFrame();
  }

  /// Identity notices in this window follow the primary's account facts
  /// (0.7.4 TODO 29); without them the page would keep confirming.
  Widget _identity(Widget content) {
    final page = ChatReceiptScope(
      allowed: () => _view['allowReceipts'] == true,
      child: content,
    );
    final account = _view['account'];
    if (account is! Map) return page;
    final scope = _view['scope'] as String;
    final state = AccountSessionState.values
        .where((value) => value.name == account['state'])
        .firstOrNull;
    return DirectIdentityScope(
      state: state,
      notOpened: account['notOpened'] == true,
      resolveIssue:
          state == AccountSessionState.reauthorizationRequired &&
              account['resolveIssue'] == true
          ? () => unawaited(
              _request(scope, 'resolveIssue', {}).catchError((_) => null),
            )
          : null,
      child: page,
    );
  }

  Widget _withWindowOrders(Widget child) => UnifiedDirectOrderSlot(
    open: (_, reference) async {
      await _request(_view['scope'] as String, 'openOrder', {
        'reference': reference,
      });
    },
    child: child,
  );

  void _pulse() {
    if (!_active) return;
    final messages = _messages;
    if (messages != null && !messages.loaded && !messages.busy) {
      // 0.7.4 TODO 29: after an identity loss wait for the polling backoff,
      // as the main window does; reading on every snapshot looped.
      if (messages.error != 'identity_unavailable') {
        unawaited(messages.refresh());
      }
      return;
    }
    if (_port != null && !_port!.activity.isClosed) _port!.activity.add(null);
    if (_active && _inbox != null && !_inbox!.busy) {
      unawaited(_inbox!.refresh(reuseFresh: true));
    }
  }

  Future<void> _notify(String method, Object? args) async {
    try {
      await _generation.guarded(() => channel.invokeMethod<void>(method, args));
    } on PlatformException {
      /* No replay. */
    } on MissingPluginException {
      /* Widget tests. */
    }
  }

  Future<void> _navigate(String route) async {
    try {
      await _request(_view['scope'] as String, 'navigate', {'route': route});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _openFriendsWindow() {
    unawaited(_showFriendsWindow());
  }

  Future<void> _showFriendsWindow() async {
    final scope = _view['scope'] as String;
    try {
      await _generation.guarded(
        () => flushDraftStores([() async => _drafts?.flush()]),
      );
      await _generation.guarded(() => _request(scope, 'openFriendsWindow', {}));
    } on WindowStaleResult {
      // A retired account/opening must not change the current window.
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _generation.close();
    _groups?.dispose();
    _bubbles.dispose();
    channel.setMethodCallHandler(null);
    _messages?.dispose();
    _inbox?.dispose();
    _trade?.dispose();
    unawaited(_tradePort?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: (context, child) => AuxiliaryWindowScope(
      memory: _memory,
      child: SanctionActions(
        open: (_) => unawaited(_navigate('/account-safety')),
        child: _drafts != null
            ? ConversationDraftScope(
                drafts: _drafts!,
                child: _windowChild(child!),
              )
            : _windowChild(child!),
      ),
    ),
    scrollBehavior: const StarBridgeScrollBehavior(),
    debugShowCheckedModeBanner: false,
    locale: _presentation.locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: _presentation.theme,
    home: Builder(
      builder: (context) => starBridgeInitialReadViewport(
        context,
        source: _openingSource,
        child: SocialWindowFrame(
          title: AppStrings.of(context).text(
            widget.kind == 'messages'
                ? 'socialWindow.chatTitle'
                : 'navigation.notifications',
          ),
          maximized: _maximized,
          control: (c) => unawaited(_notify('windowControl', c)),
          popup: widget.kind == 'notifications',
          child: ChatWindowScope(
            reasonKey: (_view['account'] as Map?)?['state'] == 'signedIn'
                ? null
                : 'socialWindow.chatSignInRequired',
            openWindow: (_) async {
              await _request(_view['scope'] as String, 'openChatWindow', {});
            },
            child: Actions(
              actions: {
                OpenChatWindowIntent: CallbackAction<OpenChatWindowIntent>(
                  onInvoke: (_) {
                    if ((_view['account'] as Map?)?['state'] == 'signedIn') {
                      unawaited(
                        _request(
                          _view['scope'] as String,
                          'openChatWindow',
                          {},
                        ),
                      );
                    }
                    return null;
                  },
                ),
                OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                  onInvoke: (i) {
                    if (widget.kind == 'messages' && i.route == '/friends') {
                      _openFriendsWindow();
                    } else {
                      unawaited(_navigate(i.route));
                    }
                    return null;
                  },
                ),
              },
              child: NativeViewportScope(
                active: _active,
                child: TickerMode(
                  enabled: _active,
                  child: Column(
                    children: [
                      if (_failed)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            AppStrings.of(context)
                                .text('socialWindow.actionFailed'),
                          ),
                        ),
                      Expanded(
                        child: _messages != null
                            ? _identity(
                                MessageGroupsScope(
                                  groups: _groups?.groups,
                                  child: _withWindowOrders(
                                    withTradeChat(
                                      _trade,
                                      DirectMessagesPage(
                                        key: ValueKey(_view['scope']),
                                        createPort: () => _port!,
                                        sharedModule: _messages,
                                        showTrade:
                                            _memory.values['tradeTab'] == true,
                                        windowTargetVersion: _targetVersion,
                                        openProfile:
                                            _view['openProfile'] == true
                                            ? (target) {
                                                unawaited(
                                                  _request(
                                                    _view['scope'] as String,
                                                    'profile',
                                                    {'ref': target.ref},
                                                  ).catchError((_) => null),
                                                );
                                              }
                                            : null,
                                        initialConversation: _target,
                                        openCommunityInvite:
                                            _view['openInvite'] == true
                                            ? (_, code) async {
                                                await _request(
                                                  _view['scope'] as String,
                                                  'openInvite',
                                                  {'code': code},
                                                );
                                              }
                                            : null,
                                        sendCommunityInvite:
                                            _view['sendInvite'] == true
                                            ? (_, chat) async {
                                                final ref = chat.selected?.ref;
                                                if (ref != null) {
                                                  await _request(
                                                    _view['scope'] as String,
                                                    'sendInvite',
                                                    {'ref': ref},
                                                  );
                                                }
                                              }
                                            : null,
                                        onBack: _openFriendsWindow,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : _inbox != null
                            ? PointsShopAvailabilityScope(
                                available: _view['pointsShopAvailable'] == true,
                                child: NotificationInboxPage(
                                  key: ValueKey(_view['scope']),
                                  controller: _inbox!,
                                  windowsNotice: _windowsNotice,
                                  openSafety: () =>
                                      unawaited(_navigate('/account-safety')),
                                ),
                              )
                            : Center(
                                child: SocialReadActivity(
                                  source: InteractionSource.programmatic,
                                  opening: false,
                                  label: AppStrings.of(context)
                                      .text('direct.loading'),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Widget _windowChild(Widget child) => FadedNameTip(
    child: StarBridgeInteractionConfiguration(
      suite: _presentation.interactionSuite,
      reduceMotion: _presentation.reduceMotion,
      child: widget.kind == 'messages'
          ? _bubbles.wrap(ChatWindowListStyle(child: child))
          : child,
    ),
  );
}

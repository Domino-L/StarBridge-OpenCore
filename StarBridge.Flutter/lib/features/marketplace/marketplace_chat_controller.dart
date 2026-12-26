// dart format width=120
import '../../shared/discarded_async_result.dart';

import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/widgets.dart';

import 'marketplace_chat_thread_log.dart';
import 'marketplace_chat_focus.dart';
import 'marketplace_chat_activity.dart';
import 'marketplace_chat_outgoing.dart';
import 'marketplace_chat_operations.dart';
import 'marketplace_chat_read_state.dart';
import 'marketplace_chat_unread.dart';
import 'marketplace_chat_total_retry.dart';
import 'marketplace_chat_refresh.dart';
import 'marketplace_chat_recovery.dart';
import 'marketplace_chat_sending.dart';
import 'marketplace_chat_contacts.dart';
import 'marketplace_read_round.dart';
import 'marketplace_chat_page.dart';
import 'marketplace_chat_periodic.dart';
import 'marketplace_port.dart';
import 'marketplace_trades_controller.dart' show marketplaceAppBinding;
export 'marketplace_chat_outgoing.dart' show MarketChatAttachment, MarketChatOutgoing;

/// SCM conversations, paged history, sends and read marks; pushes merge at once.
class MarketplaceChatController extends ChangeNotifier
    with MarketplaceChatSending, MarketplaceChatContacts, WidgetsBindingObserver {
  MarketplaceChatController(this.port, {this.onUnifiedOpen}) {
    _pushes = port.chatPushes.listen(_onPush);
  }
  @override
  final MarketplaceChatPort port;
  @override
  final bool Function(MarketRow, MarketChatAttachment?)? onUnifiedOpen;
  bool get unified => onUnifiedOpen != null;
  late final StreamSubscription<MarketRow> _pushes;
  Timer? _reconcile, _periodic;
  static const reconciliationInterval = Duration(seconds: 120);
  static const maxCatchUpPages = 10;
  bool _visible = false, _foreground = true, _autoBlocked = false;
  bool _refreshing = false, _resyncQueued = false, _catchUpQueued = false;
  bool _recoverInRound = false, _periodicNewestQueued = false;
  int? _historyBefore;
  ({int? before})? _failedHistory;
  final _logs = TradeChatThreadLogs();
  int _interrupt = 0;
  bool _wasHidden = false;
  final _focus = TradeChatFocus();
  late final activity = TradeChatActivity(
    focus: _focus,
    unread: _unread,
    reference: () => openRef,
    visible: () => readVisible,
    row: () => openConversation,
    messages: () => thread,
    port: port,
    read: (ref) => _focusAndRead(ref, authorize: true),
    changed: _notify,
  );
  late final _recovery = TradeChatRecoveryReads(() => !_disposed && !_autoBlocked);
  Completer<void>? _listDone;
  String? get focusReadError => _focus.error;
  int _threadGeneration = 0;
  TradeChatThreadLog? get _log => _logs[openRef];
  int? get gapStartId => _log?.gapStartId;
  Set<int> get gapStartIds => _log?.gapStartIds ?? const {};
  bool get hasHiddenEarlierRows => _log?.hasHiddenEarlierRows ?? false;
  bool get hasGap => _log?.hasGap ?? false;
  WidgetsBinding? _lifecycle;
  void attachLifecycle(WidgetsBinding binding) {
    if (identical(_lifecycle, binding)) return;
    _lifecycle?.removeObserver(this);
    _lifecycle = binding;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  bool get readVisible => !_disposed && _visible && _foreground;
  void setVisible(bool value) {
    attachLifecycle(WidgetsBinding.instance);
    if (!value) activity.leaving();
    final returned = value && _wasHidden;
    _wasHidden = !value;
    if (returned) _markStale();
    _visible = value;
    _totalRetry.setActive(readVisible);
    _notify();
    _ensurePeriodic();
    if (value && _foreground && (returned || hasGap)) {
      unawaited(_refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) activity.leaving();
    final returned = !_foreground && state == AppLifecycleState.resumed;
    if (returned) _markStale();
    _foreground = state == AppLifecycleState.resumed;
    _totalRetry.setActive(_foreground && !_wasHidden);
    _notify();
    _ensurePeriodic();
    if (returned) unawaited(_visible ? _refresh() : _totalRetry.retry(wake: true));
  }

  void _ensurePeriodic() {
    if (_disposed || !_visible || !_foreground || _autoBlocked) {
      _periodic?.cancel();
      _periodic = null;
      return;
    }
    _periodic ??= tradeChatPeriodicTimer(
      interval: reconciliationInterval,
      active: () => _visible && _foreground,
      repair: () => (_log?.stale ?? false) || hasGap || threadRecovering || threadFailed || focusReadError != null,
      refresh: (limit) => _refresh(periodic: true, pageLimit: limit),
      repairLimit: maxCatchUpPages,
    );
  }

  void _authorizationFailure(Object e) {
    if (TradeChatReadState.isRecovering(e, _accountPhase)) return;
    if (isTradeChatAuthorizationFailure(e)) {
      _autoBlocked = true;
      _reconcile?.cancel();
      _ensurePeriodic();
    }
  }

  bool _pushedDuringLoad = false;
  int? serverUnread;
  final _unread = TradeChatUnreadLedger();
  late final _totalRetry = TradeChatTotalRetry(
    () => _unread.refresh(loadUnread),
    () => _recovery.allowRetry() && _foreground,
  );
  @override
  List<MarketRow> conversations = const [];
  bool loading = false;
  final _listRead = TradeChatReadState(), _threadRead = TradeChatReadState();
  TradeChatAccountPhase _accountPhase = TradeChatAccountPhase.unknown;
  bool get failed => _listRead.reason(_accountPhase) == TradeChatReadReason.failed;
  bool get recovering => _listRead.reason(_accountPhase) == TradeChatReadReason.recovering;
  String? get error => _listRead.code;
  bool get threadFailed => _threadRead.reason(_accountPhase) == TradeChatReadReason.failed;
  String? get threadError => _threadRead.code;
  bool get threadRecovering => _threadRead.reason(_accountPhase) == TradeChatReadReason.recovering;
  void updateAccountPhase(TradeChatAccountPhase phase) {
    if (_disposed || phase == _accountPhase) return;
    if (phase == TradeChatAccountPhase.recovering || phase == TradeChatAccountPhase.confirming) {
      _markStale();
    }
    _accountPhase = phase;
    if (_recovery.update(phase) && !_autoBlocked) {
      if (_refreshing) {
        _recoverInRound = true;
      } else {
        unawaited(_refresh());
      }
    }
    _notify();
  }

  void _markStale() {
    _interrupt++;
    _logs.markStale();
    _focus.stale();
  }

  @override
  String? openRef;
  String? partnerBubbleItem;

  /// The order to attach, bound to the conversation it was picked for; it
  /// never rides along to another one (CX-HALL-FIX2-REVIEW P2).
  MarketChatAttachment? _attachment;
  String? _attachmentRef;
  MarketChatAttachment? get attachment =>
      _attachmentRef == null || _attachmentRef == openRef || _attachmentRef == pendingRef ? _attachment : null;
  set attachment(MarketChatAttachment? value) {
    _attachment = value;
    _attachmentRef = value == null ? null : openRef;
  }

  /// Set by the trading hall: recently opened orders for 附上订单, and 在 SCM 打开.
  List<MarketChatAttachment> Function()? recentOrders;
  VoidCallback? openScm;
  Future<void> Function(BuildContext, String)? openOrderDetail;

  /// A conversation another surface asked to show (交易单「私信对方」,
  /// 订单详情「联系卖家」). The messages page switches to 交易消息 when this
  /// changes and the trade-chat view opens [pendingRef] once.
  final requests = ValueNotifier<int>(0);
  String? pendingRef;
  List<MarketRow> get thread => _log?.messages ?? const [];
  @override
  Iterable<MarketRow> get sendHistory => thread;
  List<({int? gapStartId, List<MarketRow> messages})> get threadSegments => _log?.segments ?? const [];
  bool get threadUnconfirmed => _log?.covered.isEmpty ?? false;
  bool threadLoading = false;
  bool get threadEnd => _log?.uiEnd ?? false;
  bool get canAutoLoadOlder => !threadLoading && (_log?.canAutoLoadOlder ?? true);
  bool _disposed = false;
  int _epoch = 0;
  bool get supported => port.chatSupported;
  int get unread => _unread.displayTotal(serverUnread, conversations);
  ({bool pending, bool timer}) get totalConfirmation => _totalRetry.state;
  static const maxLength = 150;
  final _seen = TradeChatSeenMessages();
  void _onPush(MarketRow push) {
    if (_disposed || unified) return;
    switch (push['kind']) {
      case 'message':
        final reference = push['ref'];
        final message = push['message'];
        if (reference is! String || message is! Map) return;
        _merge(reference, message.cast<String, Object?>(), push['name']);
      case 'unread':
        _unread.pushed();
        serverUnread = switch ((push['count'] as num?)?.toInt()) {
          final c? => max(0, c),
          _ => null,
        };
        if (serverUnread != null) _totalRetry.cancel();
        _notify();
      default:
        if (loading) _pushedDuringLoad = true;
        unawaited(_refresh(freeze: push['kind'] == 'resync'));
    }
  }

  /// Shows one message now in the thread; only a newer message replaces the
  /// conversation summary and moves it to the top. Each message counts once; my own
  /// (sent here or synced from another session) never adds unread, and a
  /// pending send is confirmed only by its own reply (SCM spec §6.3).
  void _merge(String reference, MarketRow message, Object? name) {
    final id = TradeChatThreadLog.id(message);
    final open = reference == openRef;
    final log = _logs.obtain(reference, keep: openRef);
    final duplicate = id > 0 && log.contains(id);
    // A refreshed list can omit our private summary ID. Keep the cached
    // newest row as the tie-breaker before adding this incoming message.
    final cachedNewest = log.messages.fold<MarketRow?>(
      null,
      (newest, row) => newest == null || compareTradeChatMessages(row, newest) > 0 ? row : newest,
    );
    log.merge(message);
    if (open) unawaited(reconcileSendHistory([message]));
    if (duplicate) {
      _notify();
      return;
    }
    if (!_seen.remember(id)) return;
    final mine = message['mine'] == true;
    final index = conversations.indexWhere((row) => row['ref'] == reference);
    final previous = index >= 0 ? conversations[index] : null;
    final newer =
        previous == null ||
        (previous['lastMessage'] == null && previous['lastTime'] == null) ||
        compareTradeChatMessages(message, {
              'time': previous['lastTime'],
              'id': previous['_lastMessageId'] ?? cachedNewest?['id'],
            }) >
            0;
    final unreadBefore = TradeChatUnreadLedger.rawCount(previous);
    final row = <String, Object?>{
      ...?previous,
      'ref': reference,
      if (previous == null) ...{'name': name, '_provisional': true},
      if (newer) ...{'lastMessage': message['content'], 'lastTime': message['time'], '_lastMessageId': id},
      '_rawUnread': mine || message['read'] == true ? unreadBefore : unreadBefore + 1,
    };
    conversations = [
      if (newer) row,
      for (var i = 0; i < conversations.length; i++)
        if (i != index) conversations[i] else if (!newer) row,
    ];
    if (loading) _pushedDuringLoad = true;
    if (previous == null) _scheduleReconcile();
    if (!mine && message['read'] != true) {
      _unread.messageReceived(reference, id: id);
      if (serverUnread != null) serverUnread = serverUnread! + 1;
      unawaited(_unread.refresh(loadUnread));
      if (open) _focus.messageMerged();
    }
    _notify();
  }

  void _scheduleReconcile() {
    _reconcile?.cancel();
    _reconcile = Timer(const Duration(seconds: 2), () {
      if (!_disposed && !_autoBlocked && _foreground) {
        unawaited(loadConversations(automatic: true));
      }
    });
  }

  @override
  MarketRow? get openConversation {
    for (final row in conversations) {
      if (row['ref'] == openRef) return row;
    }
    return null;
  }

  /// 在 SCM 打开: the open conversation on the SCM site (the Host turns the
  /// reference into SCM's own link). A Host without that answers
  /// invalid_request; then the SCM home page opens as before.
  Future<void> openInScm() => openTradeChatInScm(port, openRef, openScm);

  /// [unread] as a listenable, for the 交易消息 group and other badges.
  final unreadValue = ValueNotifier<int>(0);
  void _notify() {
    if (_disposed) return;
    conversations = _unread.displayRows(conversations, readVisible ? openRef : null);
    unreadValue.value = unread;
    notifyListeners();
  }

  Future<void> loadUnread({MarketplaceReadRound? round}) async {
    if (unified) return;
    if (marketplaceAppBinding() case final binding?) attachLifecycle(binding);
    final retry = _totalRetry.revision;
    final query = _captureUnreadQuery();
    try {
      await readTradeChatTotal(
        _recovery,
        round,
        () => port.chat('unread'),
        query.apply,
        confirmLate: round == null && _totalRetry.state.pending,
      );
      _totalRetry.failed(retry); // Invalid/superseded totals cannot settle it.
    } on Object catch (e) {
      if (e is DiscardedAsyncResult) return;
      if (!query.currentFailure(e)) return;
      _authorizationFailure(e);
      _totalRetry.failed(retry);
    }
  }

  /// A push, a confirmed read or a newer total query can supersede this query.
  ValueChanged<int> captureUnreadQuery() => _captureUnreadQuery().apply;
  ({ValueChanged<int> apply, bool Function(Object) currentFailure}) _captureUnreadQuery() {
    final epoch = _epoch;
    return captureTradeChatTotalQuery(_unread, _recovery, () => !_disposed && epoch == _epoch, (count) {
      serverUnread = max(0, count);
      _totalRetry.cancel();
      _notify();
    }, loadUnread);
  }

  ValueChanged<MarketRow> captureRelayedConversations() {
    final epoch = _epoch, started = _unread.listLoadStarted();
    return (data) {
      if (_disposed || epoch != _epoch) return;
      conversations = _unread.listRows(chatRows(data), conversations, started);
      _notify();
    };
  }

  VoidCallback captureRead(String reference) {
    final epoch = _epoch;
    final received = _unread.received(reference);
    final through = (_logs[reference]?.messages ?? const <MarketRow>[]).fold<int>(
      0,
      (id, row) => max(id, TradeChatThreadLog.id(row)),
    );
    return () {
      if (_disposed || epoch != _epoch) return;
      if (received == _unread.received(reference)) {
        _unread.readConfirmed(reference, through: through);
        final (rows, _) = TradeChatUnreadLedger.clearRow(conversations, reference);
        conversations = rows;
      }
      _notify();
      _totalRetry.begin();
      // The read owns this first query even after leaving; only retries pause.
      unawaited(_unread.refresh(loadUnread));
    };
  }

  @override
  Future<void> loadConversations({bool automatic = false, MarketplaceReadRound? round}) async {
    if (loading) {
      await _listDone?.future;
      return;
    }
    if (automatic && _autoBlocked) return;
    if (!automatic) {
      _autoBlocked = false;
      unawaited(_totalRetry.retry(wake: true));
    }
    final done = _listDone = Completer<void>();
    final epoch = _epoch, started = _unread.listLoadStarted();
    loading = true;
    _listRead.clear();
    _pushedDuringLoad = false;
    _notify();
    var discarded = false;
    try {
      final data = await _recovery.read(round, () => port.chat('conversations'));
      if (_disposed || epoch != _epoch) return;
      conversations = _unread.listRows(chatRows(data), conversations, started);
      _ensurePeriodic();
      _listRead.clear();
      if (_pushedDuringLoad) _scheduleReconcile();
    } on Object catch (e) {
      if (e is DiscardedAsyncResult) {
        discarded = true;
        return;
      }
      if (_disposed || epoch != _epoch) return;
      _listRead.fail(e);
      _authorizationFailure(e);
    } finally {
      if (!done.isCompleted) done.complete();
      if (!_disposed && epoch == _epoch) {
        loading = false;
        _listDone = null;
        if (!discarded) _notify();
      }
    }
  }

  /// Opens the newest page and subscribes; opening never authorizes a read.
  Future<void> open(String reference) async {
    if (openRef != reference) activity.leaving();
    if (openRef != null && openRef != reference) {
      unawaited(quietTradeChatWork(() => _focus.serialize(() => port.chat('focus'))));
    }
    if (_attachmentRef != null && _attachmentRef != reference) {
      attachment = null;
    }
    _threadGeneration++;
    _failedHistory = null;
    _focus.reset(opening: true);
    threadLoading = false;
    _catchUpQueued = _periodicNewestQueued = false;
    _autoBlocked = false;
    _logs.obtain(reference);
    switchChatSendOwner(reference);
    if (openRef != reference) partnerBubbleItem = null;
    openRef = reference;
    _markStale();
    _notify();
    await _loadThread(reconcile: true);
    if (!_disposed && !_autoBlocked) _ensurePeriodic();
  }

  Future<void> _focusAndRead(String reference, {bool authorize = false}) {
    final generation = _threadGeneration, interrupt = _interrupt;
    return _focus.run(
      authorize: authorize,
      eligible: () =>
          !_disposed &&
          !_autoBlocked &&
          focusReadError == null &&
          openRef == reference &&
          generation == _threadGeneration &&
          interrupt == _interrupt &&
          _visible &&
          _foreground,
      recovery: _recovery,
      focus: () => _totalRetry.subscribed(() => port.chat('focus', {'ref': reference})),
      focusFailed: (e) {
        if (e is DiscardedAsyncResult) return true;
        if (_focusReadRefused(e)) return true;
        _authorizationFailure(e);
        return TradeChatReadState.isRecovering(e, _accountPhase) || isTradeChatAuthorizationFailure(e);
      },
      row: () => _unread.readRow(openConversation),
      read: (admitted) => _markRead(reference, admitted),
    );
  }

  bool _focusReadRefused(Object error) {
    if (!_focus.refused(error)) return false;
    _notify();
    return true;
  }

  Future<bool> _markRead(String reference, bool Function() admitted) async {
    final epoch = _epoch, apply = captureRead(reference);
    final generation = _threadGeneration;
    try {
      final result = await _recovery.read(
        null,
        () => _focus.readOnce(
          (_epoch, reference),
          () =>
              _unread.protectWrite(reference, () => admittedTradeChatRead(port, {'ref': reference}, admitted), _notify),
        ),
      );
      if (result['confirmed'] == true) apply();
      return result['confirmed'] == true;
    } on Object catch (e) {
      if (e is DiscardedAsyncResult) return false;
      if (!_disposed && epoch == _epoch && generation == _threadGeneration) {
        if (_focusReadRefused(e)) return false;
        _authorizationFailure(e);
      }
      return false;
    }
  }

  Future<void> close() async {
    if (openRef == null) return;
    activity.leaving();
    // Only the closing conversation's own order; one already picked for a
    // pending conversation (交易单「私信对方」) survives.
    if (_attachmentRef == openRef) attachment = null;
    _threadGeneration++;
    _failedHistory = null;
    _focus.reset();
    threadLoading = false;
    _catchUpQueued = false;
    switchChatSendOwner(null);
    _periodicNewestQueued = false;
    openRef = null;
    partnerBubbleItem = null;
    _notify();
    await quietTradeChatWork(() => _focus.serialize(() => port.chat('focus')));
  }

  Future<void> loadOlder({bool automatic = false}) async {
    if (automatic && !canAutoLoadOlder) return;
    if (threadLoading || threadEnd && !hasGap && !(_log?.stale ?? true)) return;
    await _loadThread();
  }

  Future<void> retryHistory() async {
    _autoBlocked = false;
    final owner = captureChatSendOwner(), reference = openRef;
    await retryPendingDrafts();
    if (!owner() || openRef != reference) return;
    await _loadThread(reconcile: true, retry: _failedHistory);
    _ensurePeriodic();
  }

  Future<void> _loadThread({
    bool reconcile = false,
    int pageLimit = maxCatchUpPages,
    MarketplaceReadRound? sharedRound,
    bool periodic = false,
    bool newestOnly = false,
    ({int? before})? retry,
  }) async {
    final reference = openRef, log = _log;
    if (reference == null || log == null || _disposed || _autoBlocked) return;
    if (threadLoading) {
      if (periodic) {
        if (_historyBefore != null) _periodicNewestQueued = true;
      } else if (reconcile) {
        _catchUpQueued = true;
      }
      return;
    }
    final epoch = _epoch, generation = _threadGeneration;
    final interrupt = _interrupt;
    bool owner() => !_disposed && epoch == _epoch && generation == _threadGeneration && openRef == reference;
    bool current() => owner() && interrupt == _interrupt;
    _catchUpQueued = false;
    threadLoading = true;
    _threadRead.clear();
    _notify();
    final round = sharedRound ?? MarketplaceReadRound();
    var discarded = false;
    final plan = periodic && !newestOnly ? _focus.periodicPages(log) : null;
    var newestApplied = false;
    try {
      for (var i = 0; i < (plan?.length ?? (reconcile ? pageLimit : 1)); i++) {
        if (reconcile && !_foreground || periodic && !_visible) return;
        final cursor = i == 0 && retry != null
            ? retry.before
            : newestOnly
            ? null
            : plan != null
            ? plan[i]
            : log.historyCursor(reconcile);
        // An empty first snapshot may race the first push or send receipt.
        final allowEmptyLatest = log.messages.isEmpty && log.covered.isEmpty;
        _historyBefore = cursor;
        final data = await _recovery.read(round, () => port.chat('history', {'ref': reference, 'before': ?cursor}));
        if (!current()) return;
        final rows = chatRows(data);
        log.apply(rows, before: cursor, allowEmptyLatest: allowEmptyLatest);
        final item = data['partnerBubbleItem'];
        if (cursor == null) partnerBubbleItem = item is String ? item : null;
        _failedHistory = null;
        log.periodic.applied(cursor, rows.isEmpty);
        if (log.periodic.paused) log.autoLoadPaused = true;
        await reconcileSendHistory(rows);
        if (!current()) return;
        for (final row in rows) {
          _seen.remember(TradeChatThreadLog.id(row));
        }
        if (cursor == null) {
          newestApplied = true;
          _focus.newestApplied();
          if (periodic) await _focusAndRead(reference);
          if (!current()) return;
        }
        if (rows.isEmpty || !reconcile || newestOnly || plan == null && !log.hasGap) {
          break;
        }
      }
    } on Object catch (e) {
      if (e is DiscardedAsyncResult) {
        discarded = true;
        return;
      }
      if (!current()) return;
      _failedHistory = (before: _historyBefore);
      _authorizationFailure(e);
      _threadRead.fail(e);
      if (round.expired) _catchUpQueued = false;
    } finally {
      if (sharedRound == null) round.close();
      if (owner()) {
        threadLoading = false;
        if (!discarded) _notify();
        final newest = _periodicNewestQueued && !_catchUpQueued;
        _periodicNewestQueued = false;
        if (!discarded && _catchUpQueued && _foreground && !(current() && log.autoLoadPaused)) {
          _catchUpQueued = false;
          unawaited(_loadThread(reconcile: true));
        }
        if (!discarded && newest && !_catchUpQueued && current() && _visible && _foreground) {
          unawaited(_loadThread(reconcile: true, periodic: true, newestOnly: true, pageLimit: 1));
        }
        if (!discarded && !periodic && newestApplied && current()) {
          await _focusAndRead(reference);
        }
      }
    }
  }

  /// Asks the messages page to show [reference], optionally with an order
  /// already attached to the composer.
  @override
  void requestOpen(String reference, {MarketChatAttachment? attach}) {
    pendingRef = reference;
    if (attach != null) {
      _attachment = attach;
      _attachmentRef = reference;
    } else {
      attachment = null;
    }
    requests.value++;
  }

  /// Shows 交易消息 without opening a conversation (通知中心 → 交易私信):
  /// an empty pending reference switches the group and opens nothing.
  void requestShow() => requestOpen('');
  String? takeRequest() {
    final reference = pendingRef;
    pendingRef = null;
    return reference;
  }

  @override
  bool Function() captureChatSendOwner() {
    final epoch = _epoch;
    return () => !_disposed && epoch == _epoch;
  }

  @override
  String? takeChatSendOrder() {
    if (_attachmentRef != openRef) return null;
    final order = _attachment?.orderNumber;
    attachment = null;
    return order;
  }

  @override
  void notifyChatSend() => _notify();
  @override
  void mergeChatSend(String reference, MarketRow message) => _merge(reference, message, null);

  /// Pushes stopped for a while (the menu was hidden): read what was missed.
  Future<void> catchUp() => _refresh(freeze: true);

  /// Closed threads catch up on explicit open, without background history reads.
  Future<void> _refresh({
    bool catchUp = true,
    bool freeze = false,
    bool periodic = false,
    int pageLimit = maxCatchUpPages,
  }) async {
    if (_disposed) return;
    if (!_visible && _totalRetry.state.pending) return _totalRetry.retry(wake: true);
    if (freeze) _markStale();
    if (_autoBlocked || !_foreground) return;
    if (periodic && (_refreshing || threadLoading)) {
      if (threadLoading && _historyBefore != null) _periodicNewestQueued = true;
      return;
    }
    if (_refreshing) {
      _resyncQueued = _resyncQueued || catchUp;
      return;
    }
    final epoch = _epoch;
    _refreshing = true;
    final reference = openRef, generation = _threadGeneration;
    try {
      final unread = _totalRetry.refreshUnread((round) => loadUnread(round: round));
      bool stop() =>
          _disposed ||
          epoch != _epoch ||
          _autoBlocked ||
          !_foreground ||
          !catchUp && !_visible ||
          periodic && (!_visible || openRef != reference || generation != _threadGeneration);
      await refreshTradeChatReads(
        stop: stop,
        conversations: (round) => loadConversations(automatic: true, round: round),
        unread: unread,
        history: (round) async {
          final recovered = _recoverInRound;
          _recoverInRound = false;
          if ((catchUp || recovered) && openRef == reference && generation == _threadGeneration && reference != null) {
            await _loadThread(
              reconcile: true,
              pageLimit: recovered ? maxCatchUpPages : pageLimit,
              sharedRound: round,
              periodic: periodic && !recovered,
            );
          }
        },
      );
    } finally {
      if (epoch == _epoch) {
        _refreshing = false;
        _notify();
        if (_resyncQueued || _recoverInRound) {
          _resyncQueued = false;
          _recoverInRound = false;
          unawaited(_refresh());
        }
      }
    }
  }

  /// A new account starts empty.
  void reset() {
    _epoch++;
    _recovery.reset();
    _recoverInRound = false;
    _accountPhase = TradeChatAccountPhase.unknown;
    _listDone = null;
    _unread.reset();
    _totalRetry.cancel();
    _threadGeneration++;
    _failedHistory = null;
    _focus.reset();
    _logs.clear();
    _wasHidden = false;
    _autoBlocked = _refreshing = _resyncQueued = _catchUpQueued = false;
    _periodic?.cancel();
    _periodic = null;
    conversations = const [];
    loading = false;
    _listRead.clear();
    _threadRead.clear();
    _periodicNewestQueued = false;
    openRef = null;
    partnerBubbleItem = null;
    threadLoading = false;
    clearChatSends();
    _seen.clear();
    sendDrafts = null;
    sendDraftKey = null;
    draftConfirmed = null;
    serverUnread = null;
    attachment = null;
    pendingRef = null;
    unblocking = false;
    _reconcile?.cancel();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _totalRetry.cancel();
    _lifecycle?.removeObserver(this);
    _periodic?.cancel();
    _reconcile?.cancel();
    requests.dispose();
    unreadValue.dispose();
    unawaited(_pushes.cancel());
    super.dispose();
  }
}

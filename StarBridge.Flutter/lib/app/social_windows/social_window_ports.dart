import 'window_generation.dart';

import 'dart:async';

import 'package:flutter/services.dart';

import '../../features/marketplace/marketplace_chat_activity.dart';
import '../../features/marketplace/marketplace_chat_controller.dart';

import '../../features/direct_messages/direct_messages_module.dart';
import '../../features/marketplace/marketplace_port.dart';
import '../../features/notifications/notification_inbox_controller.dart';
import 'social_window_codec.dart';
import 'window_message_health.dart';

typedef WindowRequest = Future<Object?> Function(String, Map<String, Object?>);

/// Protect the primary ledger too: SCM clears the whole thread at execution,
/// even after the detached viewport has switched to another conversation.
Future<MarketRow> protectedRelayedTradeChatRead(
  MarketplaceChatController chat,
  MarketRow input,
  bool Function() admitted,
) => input['ref'] is! String
    ? admittedTradeChatRead(chat.port, input, admitted)
    : chat.activity.unread.protectWrite(
        input['ref'] as String,
        () => admittedTradeChatRead(chat.port, input, admitted),
        chat.activity.changed,
      );

class WindowMessagesPort
    implements
        DirectMessageReplyCapabilityPort,
        DirectMessagesPort,
        DirectMessageDirectoryUpdatesPort,
        DirectMessageSender,
        DirectMessageTradePort,
        DirectMessageReplyPort,
        DirectReadReceiptPort,
        DirectViewerAvatarPort,
        DirectMessageActivityPort,
        DirectMessageActivityHealthPort,
        DirectMessageIdentityPort {
  WindowMessagesPort(this.request, this.view, {WindowGeneration? generation})
    : _ownsGeneration = generation == null,
      generation = generation ?? WindowGeneration();
  final bool _ownsGeneration;
  final WindowGeneration generation;
  final WindowRequest request;
  Future<Object?> _read(String op, Map<String, Object?> args) async {
    try {
      return await generation.guarded(() => request(op, args));
    } on PlatformException catch (failure) {
      const codes = {
        'forbidden',
        'identity_unavailable',
        'target_changed',
        'not_migrated',
        'data_invalid',
        'unavailable',
        'limit',
      };
      const prefix = 'messages.read.';
      _identityLost(failure);
      if (failure.code.startsWith(prefix)) {
        final code = failure.code.substring(prefix.length);
        if (codes.contains(code)) throw DirectReadFailure(code);
      }
      rethrow;
    }
  }

  bool _closed = false;
  final Map Function() view;
  final _health = WindowMessageHealth();

  void bindActivityWindow(int opening, String scope) {
    _health.bind(opening, scope);
    final account = view()['account'];
    generation.update(
      opening: opening,
      state: account is Map ? account['state'] : null,
      scope: scope,
    );
  }

  final _replyCapability = StreamController<void>.broadcast();
  @override
  Stream<void> get replyCapabilityChanges => _replyCapability.stream;

  void _refreshReplyCapability() {
    if (_closed) return;
    if (_replyProbe?.$1 != generation.stamp) _replyProbe = null;
    if (!_replyCapability.isClosed) _replyCapability.add(null);
  }

  bool acceptActivityHealth(Object? packet) => _health.accept(packet);
  @override
  bool get activityHealthy => _health.healthy;
  final activity = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => activity.stream;
  @override
  Stream<void> get invalidations => const Stream.empty();
  final _identity = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => _identity.stream;
  int? _identityLosses, _identityRefusals;

  void acceptIdentityLosses(Object? count) => acceptIdentity(count, null);

  /// A snapshot can coalesce both signals. Clear the previous account first,
  /// and let the loss take precedence for that snapshot.
  bool acceptIdentity(Object? losses, Object? refusals) {
    final lost = losses is int && losses > (_identityLosses ?? losses);
    final refused =
        refusals is int && refusals > (_identityRefusals ?? refusals);
    if (losses is int) _identityLosses = losses;
    if (refusals is int) _identityRefusals = refusals;
    if (!lost && !refused || _identity.isClosed) return false;
    _identity.add(
      lost
          ? DirectMessageInvalidation.identityLost
          : DirectMessageInvalidation.identityRefused,
    );
    return true;
  }

  @override
  bool get supportsSending => view()['supportsSending'] == true;
  @override
  bool get supportsReadReceipts => view()['supportsRead'] == true;
  @override
  String? get viewerAvatar => view()['viewerAvatar'] as String?;
  @override
  Future<List<Conversation>> directory() async =>
      ((await _read('directory', {})) as List)
          .map((v) => decodeConversation(v as Map))
          .toList();
  @override
  Future<List<Conversation>> receiveDirectory() async =>
      ((await _read('directory', {'published': true})) as List)
          .map((v) => decodeConversation(v as Map))
          .toList();
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async {
    final p = await _read('history', {
      'ref': ref,
      'before': before,
      'after': after,
    }) as Map;
    return DirectPage(
      p['ref'] as String,
      (p['messages'] as List).map((m) => decodeMessage(m as Map)).toList(),
      p['oldest'] as int,
      p['latest'] as int,
      p['hasOlder'] as bool,
      p['state'] as String,
      canSend: p['canSend'] == true,
      localHistoryUnavailable: p['localHistoryUnavailable'] == true,
    );
  }

  /// R2/R3 P1: the primary refuses a blocked account or a retired scope; clear
  /// here, even if the snapshot carrying the loss never arrived.
  void _identityLost(PlatformException failure) {
    if (failure.code != 'messages.read.identity_lost') return;
    if (!_identity.isClosed) {
      _identity.add(DirectMessageInvalidation.identityLost);
    }
    throw const DirectReadFailure('identity_unavailable');
  }

  Future<Object?> _write(String op, Map<String, Object?> args) async {
    try {
      return await generation.guarded(() => request(op, args));
    } on PlatformException catch (failure) {
      _identityLost(failure);
      rethrow;
    }
  }

  @override
  Future<DirectSendResult> send(
    String ref,
    String text,
    String clientMessageId,
  ) async {
    final s = await _write('send', {
      'ref': ref,
      'text': text,
      'id': clientMessageId,
    }) as Map;
    return DirectSendResult(
      s['status'] as String,
      error: s['error'] as String?,
      message: s['message'] is Map ? decodeMessage(s['message'] as Map) : null,
    );
  }

  @override
  bool get coreEnabled => view()['coreEnabled'] == true;
  @override
  bool get supportsTradeContext => view()['supportsTradeContext'] == true;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) async {
    final result = await _write('sendTrade', {
      'ref': ref,
      'text': text,
      'id': clientMessageId,
      if (order != null)
        'order': {
          'kind': 'ORDER',
          'reference': order.reference,
          'label': order.label,
        },
      'tradeReplyTo': ?tradeReplyTo,
    }) as Map;
    return DirectSendResult(
      result['status'] as String,
      error: result['error'] as String?,
      message: result['message'] is Map
          ? decodeMessage(result['message'] as Map)
          : null,
    );
  }

  @override
  bool get repliesAvailable => _replies;
  bool _replies = false;

  ((int, int), Future<bool>)? _replyProbe;
  Object? _accountState;

  void acceptAccount(Object? account) {
    final state = account is Map ? account['state'] : null;
    if (_accountState == state) return;
    final recovery = _accountState != null && state == 'signedIn';
    _accountState = state;
    generation.update(
      opening: generation.instance,
      state: state,
      scope: view()['scope'],
    );
    if (_replyProbe?.$1 != generation.stamp) _replyProbe = null;
    _replies = false;
    if (recovery) {
      generation.reissueOnce('replyCapability', _refreshReplyCapability);
      if (!_identity.isClosed) _identity.add(DirectMessageInvalidation.refresh);
    }
  }

  @override
  Future<bool> readRepliesAvailable() {
    if (view()['account'] is! Map) return _probeReplies();
    if (_replyProbe?.$1 == generation.stamp) return _replyProbe!.$2;
    final probe = _probeReplies();
    _replyProbe = (generation.stamp, probe);
    return probe;
  }

  Future<bool> _probeReplies() async {
    if (view()['replyCapable'] != true) return false;
    try {
      final available = await generation.guarded(
        () => request('repliesAvailable', {}),
        key: 'replyCapability',
        reissue: _refreshReplyCapability,
      );
      return _replies = available == true;
    } on WindowStaleResult {
      return false;
    } on DirectReadFailure {
      _replies = false;
      return false;
    } on PlatformException {
      _replies = false;
      return false;
    }
  }

  @override
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String clientMessageId,
    String replyToMessageId,
  ) async {
    final result = await _write('sendReply', {
      'ref': ref,
      'text': text,
      'id': clientMessageId,
      'replyTo': replyToMessageId,
    }) as Map;
    return DirectSendResult(
      result['status'] as String,
      error: result['error'] as String?,
      message: result['message'] is Map
          ? decodeMessage(result['message'] as Map)
          : null,
    );
  }

  @override
  Future<DirectReadReceipt> markRead(String ref, int through) async {
    final r = await _write('markRead', {'ref': ref, 'through': through}) as Map;
    return DirectReadReceipt(r['through'] as int, r['unread'] as int);
  }

  @override
  void cancel() {} // Module epoch rejects stale results; never cancel another reader.
  @override
  Future<void> close() async {
    _closed = true;
    if (_ownsGeneration) generation.close();
    _health.dispose();
    await _identity.close();
    await _replyCapability.close();
    await activity.close();
  }
}

class WindowInboxController extends NotificationInboxController {
  WindowInboxController(this.request, {WindowGeneration? generation})
    : _ownsGeneration = generation == null,
      generation = generation ?? WindowGeneration(),
      super(null);
  final bool _ownsGeneration;
  final WindowGeneration generation;
  final WindowRequest request;
  bool _closed = false,
      _activitiesVisible = false,
      _scheduleNoticesVisible = false;
  int _activityGateRevision = 0;
  int _requestsInFlight = 0, _nextRequest = 0, _lastReply = 0;
  final _optimisticReads = <String>{};

  @override
  List<InboxItem> get items => _optimisticReads.isEmpty
      ? super.items
      : List.unmodifiable(
          super.items.map(
            (item) => !item.read && _optimisticReads.contains(item.readKey)
                ? item.asRead()
                : item,
          ),
        );

  @override
  bool get activitiesVisible => _activitiesVisible;

  @override
  bool get scheduleNoticesVisible => _scheduleNoticesVisible;

  bool _visible(InboxItem item, {required bool currentGate}) {
    if (item.isSchedule) return currentGate && _scheduleNoticesVisible;
    return currentGate && _activitiesVisible ||
        item.category != 'activities' &&
            item.target != 'organization_activities';
  }

  void acceptActivityGate(bool visible, {bool schedules = false}) {
    if (_closed ||
        (_activitiesVisible == visible &&
            _scheduleNoticesVisible == schedules)) {
      return;
    }
    _activitiesVisible = visible;
    _scheduleNoticesVisible = schedules;
    _activityGateRevision++;
    items = super.items
        .where((item) => _visible(item, currentGate: true))
        .toList();
    unread.value = items.where((item) => !item.read).length;
    notifyListeners();
  }

  Future<bool> _call(String op, Map<String, Object?> args) async {
    if (_closed || busy && op != 'markRead') return false;
    final sent = generation.stamp;
    final gateRevision = _activityGateRevision;
    final serial = ++_nextRequest;
    _requestsInFlight++;
    busy = true;
    notifyListeners();
    try {
      final result = await generation.guarded(() => request(op, args)) as Map;
      if (_closed) return false;
      if (serial < _lastReply) return result['error'] == null;
      _lastReply = serial;
      items = (result['items'] as List)
          .where(
            (row) => row is! Map || row['category'] != 'contractCollaboration',
          )
          .map((i) => InboxItem.parse(Map<String, Object?>.from(i as Map)))
          .where(
            (item) => _visible(
              item,
              currentGate: gateRevision == _activityGateRevision,
            ),
          )
          .toList();
      ready = result['ready'] == true;
      scmHasMore = result['scmHasMore'] == true;
      scmPartial = result['scmPartial'] == true;
      scmHistoryLimit = result['scmHistoryLimit'] == true;
      skippedItems = result['skippedItems'] as int? ?? 0;
      error = result['error'] as String?;
      unread.value = items.where((i) => !i.read).length;
      return error == null;
    } catch (_) {
      if (!_closed && generation.isCurrent(sent) && serial >= _lastReply) {
        _lastReply = serial;
        error = op == 'markRead' ? 'write' : 'read';
      }
      return false;
    } finally {
      if (!_closed) {
        busy = --_requestsInFlight > 0;
        if (generation.isCurrent(sent)) notifyListeners();
      }
    }
  }

  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) =>
      _call('refresh', {'reuseFresh': reuseFresh});
  @override
  Future<bool> loadMore() => _call('loadMore', const {});

  @override
  Future<bool> markRead(List<InboxItem> selected) async {
    if (_closed) return false;
    final selectedKeys = selected.map((item) => item.readKey).toSet();
    final keys = [
      for (final item in super.items)
        if (!item.read &&
            selectedKeys.contains(item.readKey) &&
            _optimisticReads.add(item.readKey))
          item.readKey,
    ];
    if (keys.isEmpty) return true;
    unread.value = items.where((item) => !item.read).length;
    final sent = generation.stamp;
    final confirmed = await _call('markRead', {'refs': keys});
    if (_closed || !generation.isCurrent(sent)) return false;
    _optimisticReads.removeAll(keys);
    unread.value = items.where((item) => !item.read).length;
    notifyListeners();
    return confirmed;
  }

  @override
  void dispose() {
    _closed = true;
    if (_ownsGeneration) generation.close();
    super.dispose();
  }
}

/// 交易消息 in the detached messages window (0.7.2 G9): every read and send
/// goes to the primary engine's trade chat through the window rpc; live
/// pushes arrive inside snapshots and are replayed here once each.
class WindowTradeChatPort
    implements
        MarketplaceChatPort,
        MarketplaceRecordsPort,
        TradeChatDisplayPort {
  WindowTradeChatPort(this.request, {WindowGeneration? generation})
    : _ownsGeneration = generation == null,
      generation = generation ?? WindowGeneration();
  final bool _ownsGeneration;
  final WindowGeneration generation;
  final WindowRequest request;
  final _pushes = StreamController<MarketRow>.broadcast();
  int _seen = 0;
  bool _baseline = false;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => _pushes.stream;
  @override
  bool get recordsSupported => true;

  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) =>
      _relay({'operation': operation, 'input': input});

  @override
  Future<void> displayed(MarketRow input) async {
    await _relay({'operation': 'displayed', 'input': input});
  }

  /// Only 解除拉黑 from a conversation; the primary refuses anything else.
  @override
  Future<MarketRow> records(String operation, [MarketRow input = const {}]) =>
      _relay({'records': true, 'operation': operation, 'input': input});

  Future<MarketRow> _relay(Map<String, Object?> args) async {
    try {
      final result = await generation.guarded(() => request('trade', args));
      return result is Map ? _row(result) : const {};
    } on WindowStaleResult {
      rethrow;
    } on PlatformException catch (failure) {
      // The primary's MarketplaceTradeError codes travel as the error code.
      throw MarketplaceTradeError(failure.code);
    }
  }

  /// Replays the pushes this window has not seen yet (each has a serial).
  /// The first snapshot only sets the baseline: the window reads the current
  /// state through rpc anyway, and replaying old pushes would recount unread.
  /// A gap (more than the snapshot keeps) asks the chat to read again.
  void accept(Object? pushes) {
    if (pushes is! List) return;
    final entries = [
      for (final entry in pushes)
        if (entry is Map && entry['serial'] is int && entry['push'] is Map)
          entry,
    ];
    if (!_baseline) {
      _baseline = true;
      _seen = entries.isEmpty ? 0 : entries.last['serial'] as int;
      return;
    }
    if (entries.isEmpty) return;
    final first = entries.first['serial'] as int;
    if (first > _seen + 1 && !_pushes.isClosed) {
      _pushes.add(const {'kind': 'resync'});
    }
    for (final entry in entries) {
      final serial = entry['serial'] as int;
      if (serial <= _seen) continue;
      _seen = serial;
      if (!_pushes.isClosed) _pushes.add(_row(entry['push'] as Map));
    }
  }

  static MarketRow _row(Map value) => {
    for (final e in value.entries)
      '${e.key}': e.value is Map
          ? _row(e.value as Map)
          : e.value is List
          ? [for (final v in e.value as List) v is Map ? _row(v) : v]
          : e.value,
  };

  Future<void> close() {
    if (_ownsGeneration) generation.close();
    return _pushes.close();
  }
}

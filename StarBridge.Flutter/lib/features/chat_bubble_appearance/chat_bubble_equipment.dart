import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../common/chat_bubble_skin_source.dart';
import '../points_shop/bridge_points_client.dart';
import '../points_shop/points_shop_models.dart';
import '../points_shop/points_shop_wire.dart';
import 'bridge_chat_bubble_appearance.dart';

final class ChatBubbleEquipment extends ChangeNotifier {
  ChatBubbleEquipment(this._client) {
    final session = _client.session;
    _stopGeneration = session.observeGenerationChanges((_, _) => _sync());
    _capabilities = session.capabilitiesChanged.listen((_) => _sync());
    _events = session.events.listen(_onEvent);
    session.closedChanged.addListener(_sync);
  }

  final BridgeChatBubbleAppearance _client;
  late final VoidCallback _stopGeneration;
  late final StreamSubscription<void> _capabilities;
  late final StreamSubscription<BridgeEnvelope> _events;
  Object? _account;
  (Object?, int, bool, bool)? _scope;
  int _revision = 0;
  bool _disposed = false;
  bool _live = false;
  BridgeAccountContext? _owner;
  ChatBubbleSelection? _selection;
  bool _busy = false;
  Timer? _retry;
  bool _readFailed = false;
  int _retryAttempt = 0;

  /// A failed first read (account still restoring, Host busy) is retried so
  /// the switch does not stay greyed until the next sign-in.
  static const _retryDelays = [2, 5, 15, 30, 60];

  bool get canEquip => _live && _client.canEquip;
  bool get busy => _busy;

  /// Signed in, but reading the worn bubble failed; a retry is scheduled.
  bool get readFailed => _readFailed;
  ChatBubbleSelection get selection =>
      _selection ?? (itemId: null, version: null);
  int get revision => _revision;

  void setAccount(Object? account) {
    _account = account;
    _sync();
  }

  void _sync() {
    if (_disposed) return;
    final scope = (
      _account,
      _client.session.activeGeneration,
      _client.canRead,
      _client.canEquip,
    );
    final previous = _scope;
    if (scope == previous) return;
    _scope = scope;
    if (previous != null &&
        (scope.$1, scope.$2, scope.$3) ==
            (previous.$1, previous.$2, previous.$3)) {
      notifyListeners();
      return;
    }
    final revision = ++_revision;
    _retry?.cancel();
    _retry = null;
    _retryAttempt = 0;
    _readFailed = false;
    _owner = null;
    _selection = null;
    _live = false;
    _busy = false;
    notifyListeners();
    if (_account != null && scope.$3) {
      unawaited(_load(revision, scope.$2));
    }
  }

  bool _isCurrent(int revision) =>
      !_disposed &&
      revision == _revision &&
      _scope?.$2 == _client.session.activeGeneration;

  Future<void> _load(int revision, int generation) async {
    try {
      final owner = await _client.readOwner(generation);
      if (owner == null || !_isCurrent(revision)) return;
      _owner = owner;
      final result = await _client.read(owner);
      if (!_isCurrent(revision)) return;
      if (result != null) {
        _live = true;
        _readFailed = false;
        _publish(result);
      }
    } on BridgeClientException {
      // Show the default bubble meanwhile and try again later.
      _failed(revision, generation);
    } on BridgeFormatException {
      _failed(revision, generation);
    } on FormatException {
      _failed(revision, generation);
    }
  }

  void _failed(int revision, int generation) {
    if (!_isCurrent(revision)) return;
    final changed = !_readFailed;
    _readFailed = true;
    _scheduleRetry(revision, generation);
    if (changed) notifyListeners();
  }

  /// 立即重试: reads again now instead of waiting for the next retry.
  void retryNow() {
    final generation = _scope?.$2;
    if (!_readFailed || _live || generation == null) return;
    _retry?.cancel();
    _retry = null;
    _retryAttempt = 0;
    unawaited(_load(_revision, generation));
  }

  void _scheduleRetry(int revision, int generation) {
    if (!_isCurrent(revision)) return;
    final seconds =
        _retryDelays[_retryAttempt.clamp(0, _retryDelays.length - 1)];
    _retryAttempt++;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: seconds), () {
      _retry = null;
      if (_isCurrent(revision) &&
          !_live &&
          _account != null &&
          _client.canRead) {
        unawaited(_load(revision, generation));
      }
    });
  }

  void _onEvent(BridgeEnvelope event) {
    if (event.name != BridgeChatBubbleAppearance.changedEvent ||
        !_isCurrent(_revision) ||
        !_client.canRead) {
      return;
    }
    final owner = _owner;
    if (owner == null ||
        event.sessionGeneration != _scope?.$2 ||
        (event.accountContext != null &&
            !BridgePointsClient.ownerMatches(event.accountContext, owner))) {
      return;
    }
    final result = BridgeChatBubbleAppearance.parseChange(event.payload);
    if (result == null) return;
    _live = true;
    _readFailed = false;
    _publish(result);
  }

  void _publish(ChatBubbleSelection result) {
    final current = _selection?.version;
    final incoming = result.version;
    if (current is int && (incoming is! int || incoming < current)) return;
    _selection = result;
    notifyListeners();
  }

  Future<List<String>> readOwnedIds() async {
    final revision = _revision;
    final owner = _owner;
    if (owner == null || !canEquip) return const [];
    try {
      final result = await BridgePointsClient(_client.session).readOwned();
      if (!_isCurrent(revision) ||
          result is! PointsSuccess ||
          !BridgePointsClient.ownerMatches(result.owner, owner)) {
        return const [];
      }
      return (parsePointsOwned(result.fields)
          .where(
            (item) =>
                !item.legacyQualification && item.itemId.startsWith('bubble.'),
          )
          .map((item) => item.itemId)
          .toSet()
          .toList()
        ..sort());
    } on BridgeClientException {
      return const [];
    } on BridgeFormatException {
      return const [];
    } on FormatException {
      return const [];
    }
  }

  Future<ChatBubbleEquipResult> equip(String? itemId) async {
    final owner = _owner;
    if (!canEquip || _busy || owner == null) {
      return ChatBubbleEquipResult.unavailable;
    }
    final revision = _revision;
    final requestId = newPointsRequestId();
    _busy = true;
    notifyListeners();
    try {
      Future<(ChatBubbleEquipResult, ChatBubbleSelection?)> send() =>
          _client.equip(owner, itemId: itemId, requestId: requestId);
      final (status, result) = await send().onError<BridgeClientException>((
        error,
        stack,
      ) {
        if (!_isCurrent(revision) ||
            !_client.canEquip ||
            !(error.retryable || error.code == 'bridge.timeout')) {
          Error.throwWithStackTrace(error, stack);
        }
        return send();
      });
      if (!_isCurrent(revision)) return ChatBubbleEquipResult.superseded;
      if (result != null) _publish(result);
      if (status == ChatBubbleEquipResult.unavailable) {
        _live = false;
        _selection = null;
      }
      return status;
    } on BridgeClientException {
      return _failure(revision);
    } on BridgeFormatException {
      return _failure(revision);
    } on FormatException {
      return _failure(revision);
    } finally {
      if (_isCurrent(revision)) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  ChatBubbleEquipResult _failure(int revision) => _isCurrent(revision)
      ? ChatBubbleEquipResult.unavailable
      : ChatBubbleEquipResult.superseded;

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _stopGeneration();
    _client.session.closedChanged.removeListener(_sync);
    unawaited(_events.cancel());
    unawaited(_capabilities.cancel());
    super.dispose();
  }
}

class ChatBubbleEquipmentScope extends InheritedWidget {
  const ChatBubbleEquipmentScope({
    required this.equipment,
    required super.child,
    super.key,
  });

  final ChatBubbleEquipment equipment;

  static ChatBubbleEquipment? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ChatBubbleEquipmentScope>()
      ?.equipment;

  @override
  bool updateShouldNotify(ChatBubbleEquipmentScope oldWidget) =>
      equipment != oldWidget.equipment;
}

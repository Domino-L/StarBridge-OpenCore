import 'dart:async';

import '../../features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import '../../features/chat_bubble_appearance/bridge_others_chat_bubbles.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// One primary-engine DM session. Only the two item ids cross to the menu.
final class MenuChatBubbleFeed {
  MenuChatBubbleFeed(this._session)
    : _others = BridgeOthersChatBubbles(_session) {
    _events = _session.events.listen((event) {
      final accountChanged = event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated';
      if (!accountChanged && event.name != 'appearance.changed') return;
      if (accountChanged) {
        _others.reset();
        _itemId = null;
        _partnerItem = null;
        _republish();
      }
      unawaited(_read());
      _refreshPartner();
    });
    unawaited(_read());
  }

  final BridgeClientSession _session;
  final BridgeOthersChatBubbles _others;
  late final StreamSubscription<Object?> _events;
  String? _itemId, _partnerRef, _partnerItem;
  Map<String, Object?>? _last;
  void Function(Map<String, Object?>)? _publish;
  int _reads = 0, _partnerReads = 0;
  DateTime? _refreshAt;

  void publish(
    Map<String, Object?> view,
    String? partnerRef,
    void Function(Map<String, Object?>) send,
  ) {
    _publish = send;
    _last = view;
    if (partnerRef != _partnerRef) {
      _partnerRef = partnerRef;
      _partnerItem = null;
      _refreshPartner();
    } else if (_refreshAt case final at? when !DateTime.now().isBefore(at)) {
      // Reuse normal history updates, never start a separate polling loop.
      _refreshPartner();
    }
    _republish();
  }

  void _republish() {
    final view = _last;
    if (view == null) return;
    _publish?.call({
      ...view,
      'bubbleItem': ?_itemId,
      'partnerBubbleItem': ?_partnerItem,
    });
  }

  void _refreshPartner() {
    final read = ++_partnerReads;
    _refreshAt = null;
    final ref = _partnerRef;
    if (ref != null) unawaited(_readPartner(ref, read));
  }

  Future<void> _readPartner(String ref, int read) async {
    String? item;
    var delay = BridgeOthersChatBubbles.backoff;
    try {
      final selection = (await _others.read([ref]))[ref];
      // Host caches both equipped and standard answers for five minutes.
      if (selection != null) delay = const Duration(minutes: 5);
      item = selection?.itemId;
    } on Object {
      item = null;
    }
    if (read != _partnerReads) return;
    _refreshAt = DateTime.now().add(delay);
    if (item == _partnerItem) return;
    _partnerItem = item;
    _republish();
  }

  Future<void> _read() async {
    final read = ++_reads;
    String? itemId;
    try {
      final appearance = BridgeChatBubbleAppearance(_session);
      final owner = await appearance.readOwner(_session.activeGeneration);
      itemId = owner == null ? null : (await appearance.read(owner))?.itemId;
    } on Object {
      itemId = null;
    }
    if (read != _reads || itemId == _itemId) return;
    _itemId = itemId;
    _republish();
  }

  void dispose() {
    _reads++;
    _partnerReads++;
    _last = null;
    _publish = null;
    unawaited(_events.cancel());
  }
}

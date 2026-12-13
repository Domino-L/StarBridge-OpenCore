import 'dart:async';

import '../../features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// D394: the in-game menu draws the signed-in user's equipped chat bubble,
/// static. The primary engine reads the selection and adds only its item id
/// to the private-message view it publishes; the menu resolves the skin
/// locally. Other people's messages stay standard (D393 is separate).
final class MenuChatBubbleFeed {
  MenuChatBubbleFeed(this._session) {
    _events = _session.events.listen((event) {
      if (event.name == 'appearance.changed' ||
          event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        unawaited(_read());
      }
    });
    unawaited(_read());
  }

  final BridgeClientSession _session;
  late final StreamSubscription<Object?> _events;
  String? _itemId;
  Map<String, Object?>? _last;
  void Function(Map<String, Object?>)? _publish;
  int _reads = 0;

  /// Wraps a feature's publish so every view carries the current item id.
  void Function(Map<String, Object?>) wrap(
    void Function(Map<String, Object?>) publish,
  ) {
    _publish = publish;
    return (view) {
      _last = view;
      publish(_with(view));
    };
  }

  Map<String, Object?> _with(Map<String, Object?> view) =>
      _itemId == null ? view : {...view, 'bubbleItem': _itemId};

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
    final last = _last;
    if (last != null) _publish?.call(_with(last));
  }

  void dispose() => unawaited(_events.cancel());
}

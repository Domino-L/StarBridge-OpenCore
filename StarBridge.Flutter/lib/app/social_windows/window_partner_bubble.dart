import 'dart:async';

import 'window_generation.dart';
import 'window_chat_bubbles.dart';

/// Partner equipment reads share the chat window's generation boundary.
final class WindowPartnerBubble {
  WindowPartnerBubble(this.generation, this.resolve, this.pulse);
  final WindowGeneration generation;
  final Future<({String? itemId, Object? version})?> Function(String)? resolve;
  final void Function() pulse;
  (String, int)? _key;
  ({String? itemId, Object? version})? _selection;
  bool _disposed = false;
  void follow(String? ref, int epoch) {
    final key = ref == null ? null : (ref, epoch);
    if (_disposed || key == _key) return;
    _key = key;
    _selection = null;
    final read = resolve;
    if (ref == null || read == null) return;
    unawaited(
      generation.guarded(() => read(ref)).then((selection) {
        if (_disposed || _key != key || selection == null) return;
        _selection = selection;
        pulse();
      }, onError: (Object _) {}),
    );
  }

  Map<String, Object?>? get snapshot {
    final key = _key, selection = _selection;
    return key == null || selection == null || selection.itemId == null
        ? null
        : {'ref': key.$1, ...?WindowChatBubbles.encode(selection)};
  }

  void dispose() {
    _disposed = true;
    _key = null;
    _selection = null;
  }
}

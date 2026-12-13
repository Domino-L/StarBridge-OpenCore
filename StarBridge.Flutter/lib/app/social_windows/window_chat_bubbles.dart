import 'package:flutter/widgets.dart';

import '../../features/common/chat_bubble_skin_source.dart';
import '../../features/common/chat_bubble_skins.dart';

/// The detached chat window draws the signed-in user's equipped chat bubble
/// and, D393/D400, the shown conversation partner's. It has no Host session,
/// so the primary window forwards only the selections (item id and version,
/// plus the partner's conversation ref) in its view; skins resolve here.
final class WindowChatBubbles {
  WindowChatBubbles() {
    source = ChatBubbleSkinSource(
      lookup: _lookup,
      resolve: resolveChatBubbleSkin,
    );
  }

  /// The same local sender reference the primary window uses.
  static const selfRef = '\u0000starbridge-local-sender';

  late final ChatBubbleSkinSource source;
  ChatBubbleSelection? _selection;
  (String, ChatBubbleSelection)? _partner;
  Object? _account;

  Future<Map<String, ChatBubbleSelection>> _lookup(List<String> refs) async => {
    for (final ref in refs)
      if (ref == selfRef && _selection != null)
        ref: _selection!
      else if (_partner case (final partner, final selection)
          when partner == ref)
        ref: selection,
  };

  /// Takes the view's account scope and forwarded selections; returns whether
  /// the scope must rebuild.
  bool accept(Object? account, Object? raw, [Object? partnerRaw]) {
    final selection = parse(raw);
    final partner = parsePartner(partnerRaw);
    var changed = false;
    if (account != _account) {
      _account = account;
      source.setAccount(account);
      changed = true;
    }
    if (selection != _selection) {
      _selection = selection;
      if (selection != null) source.updateVersion(selfRef, selection);
      changed = true;
    }
    if (partner != _partner) {
      _partner = partner;
      if (partner != null) source.updateVersion(partner.$1, partner.$2);
      changed = true;
    }
    return changed;
  }

  /// `{ref, itemId: bubble.*, version}` for the shown partner, or nothing.
  static (String, ChatBubbleSelection)? parsePartner(Object? raw) {
    if (raw is! Map) return null;
    final ref = raw['ref'];
    final selection = parse(raw);
    return ref is String &&
            ref.isNotEmpty &&
            ref.length <= 64 &&
            ref != selfRef &&
            selection?.itemId != null
        ? (ref, selection!)
        : null;
  }

  /// `{itemId: bubble.* | null, version: int >= 0 | null}`; anything else is
  /// no selection (standard bubble).
  static ChatBubbleSelection? parse(Object? raw) {
    if (raw is! Map) return null;
    final itemId = raw['itemId'], version = raw['version'];
    if ((itemId != null &&
            (itemId is! String ||
                itemId.length > 64 ||
                !itemId.startsWith('bubble.'))) ||
        (version != null && (version is! int || version < 0))) {
      return null;
    }
    return (itemId: itemId as String?, version: version);
  }

  /// Wire form of the primary window's equipped selection.
  static Map<String, Object?>? encode(ChatBubbleSelection? selection) =>
      selection == null
      ? null
      : {'itemId': selection.itemId, 'version': selection.version};

  Widget wrap(Widget child) => ChatBubbleSkinSourceScope(
    source: source,
    account: _account,
    lookupEnabled: _account != null && (_selection != null || _partner != null),
    selfRef: _account == null || _selection == null ? null : selfRef,
    child: child,
  );

  void dispose() => source.dispose();
}

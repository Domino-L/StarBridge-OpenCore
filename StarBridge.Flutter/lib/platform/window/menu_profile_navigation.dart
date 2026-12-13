import 'menu_preview_window_port.dart';

/// Main-engine-only target. Never serialize references or this lease to the
/// auxiliary renderer. The owning directory must still recognize the UI key.
final class MenuProfileTarget {
  const MenuProfileTarget({
    required this.source,
    required this.reference,
    required this.query,
    required this.isCurrent,
    required this.isAccountCurrent,
    this.avatar,
    this.contextRef,
    this.refreshReference,
  });
  final String source, reference, query;
  final String? avatar;
  final String? contextRef;
  // Chat author grants expire independently of cached text. Renew from the
  // authenticated message, never from the displayed nickname.
  final Future<String> Function()? refreshReference;
  final bool Function() isCurrent;
  // A profile window may outlive its source list, but not account invalidation.
  final bool Function() isAccountCurrent;
}

abstract interface class MenuProfileTargets {
  MenuProfileTarget? profileTarget(String key);
}

bool validMenuProfileWindow(Map arguments, int? opening) =>
    arguments['opening'] == opening &&
    validMenuProfileWindowKey(arguments['window']);

bool validMenuProfileWindowKey(Object? key) =>
    key is String && RegExp(r'^p[1-9][0-9]{0,8}$').hasMatch(key);

/// Resolve only through the original source lease, retaining its current-grant
/// check. Renderer-local keys never become profile authority references.
MenuProfileTarget? resolveMenuProfileTarget(
  Map arguments,
  Object? friends,
  Object? communications,
  Map<String, Object?> features,
) {
  final key = arguments['key'];
  if (key is! String) return null;
  final owner = switch (arguments['source']) {
    'friends' => friends,
    'comms' => communications,
    'organizations' => features['organizations'],
    'organizationChat' => features['organizationChat'],
    _ => null,
  };
  final target = owner is MenuProfileTargets ? owner.profileTarget(key) : null;
  return key.length <= 64 && target != null && target.isCurrent()
      ? target
      : null;
}

/// Close, refresh and (D117) friend commands for an open window. Returns
/// false for anything else ('open' is resolved by the caller).
bool dispatchMenuProfileWindowAction(
  Map arguments,
  MenuProfilesReadLease? lease,
) {
  final window = arguments['window'] as String;
  switch (arguments['action']) {
    case 'close':
      lease?.closeWindow(window);
    case 'refresh':
      lease?.refresh(window);
    case 'friend':
      final mode = arguments['mode'], command = arguments['command'];
      if (mode is String && command is String) {
        lease?.command(window, mode, command);
      }
    default:
      return false;
  }
  return true;
}

/// D117 R2 P2: a profile window learns that its "message" met a renewing
/// relationship (no chat target), so it can say so.
abstract interface class MenuProfileChatMisses {
  void chatMissed(String window);
}

/// `commsAction` 'friend' / 'profile': opens the chat for a friends row or a
/// profile window. D117 R1 P1-2: a profile window without a current chat
/// keeps the open conversation (a friend row keeps its old behaviour) and,
/// R2 P2, is told so.
bool openMenuWindowChat(
  String action,
  String key,
  Object? source,
  Object? destination, {
  void Function()? beforeOpen,
}) {
  final target = source is MenuChatTargets ? source.chatTarget(key) : null;
  if (destination is! MenuChatOpener) return false;
  if (target != null || action == 'friend') {
    beforeOpen?.call();
    destination.openChat(target);
    return true;
  } else if (source is MenuProfileChatMisses) {
    source.chatMissed(key);
  }
  return false;
}

/// Main-engine read leases. IDs are renderer-local, never authority references.
abstract interface class MenuProfilesReadLease {
  void open(String window, MenuProfileTarget target);
  void refresh(String window);

  /// D117: a friend command from a visitor profile window. [mode] is 'run',
  /// or 'confirm' for remove/block, which only the renderer's confirmation
  /// dialog sends. The primary engine revalidates everything.
  void command(String window, String mode, String command);
  void closeWindow(String window);
  void hide();
  void dispose();
}

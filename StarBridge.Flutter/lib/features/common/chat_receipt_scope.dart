import 'package:flutter/widgets.dart';

import '../../app/presence/account_presence_scope.dart';
import '../../app/presence/connected_manual_presence.dart';

/// Auxiliary engines expose only the decision, never the account itself.
class ChatReceiptScope extends InheritedWidget {
  const ChatReceiptScope({
    required this.allowed,
    required super.child,
    super.key,
  });

  final bool Function() allowed;

  static bool canPublish(ConnectedManualPresence? presence) =>
      presence == null ||
      presence.connectionMode.allowsOnlineTraffic &&
          !const {
            'presence.invisible',
            'presence.offline',
          }.contains(presence.source.value.observedKey);

  static bool allows(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatReceiptScope>()?.allowed() ??
      canPublish(
        context.getInheritedWidgetOfExactType<AccountPresenceScope>()?.connection,
      );

  @override
  bool updateShouldNotify(ChatReceiptScope oldWidget) =>
      oldWidget.allowed != allowed;
}

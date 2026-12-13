import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../features/account/account_models.dart';
import 'connected_manual_presence.dart';

/// Shares the existing account's visibility with avatar and tray consumers.
class AccountPresenceScope extends InheritedWidget {
  const AccountPresenceScope({
    required this.account,
    required this.connection,
    required super.child,
    this.resolveIssue,
    this.upgradeAuthorization,
    super.key,
  });
  final ValueListenable<AccountProjection> account;
  final ConnectedManualPresence? connection;

  /// The shell's account-issue action (reauthorize / retry), so a view that
  /// reports an account problem can offer the same fix (0.7.4 TODO 29).
  final VoidCallback? resolveIssue;

  /// The shell's "Update SCM authorization" action, for views that need a
  /// scope the session lacks (direct messages, groups and rooms).
  final VoidCallback? upgradeAuthorization;
  static AccountPresenceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AccountPresenceScope>();
  @override
  bool updateShouldNotify(AccountPresenceScope oldWidget) =>
      oldWidget.account != account ||
      oldWidget.connection != connection ||
      oldWidget.resolveIssue != resolveIssue ||
      oldWidget.upgradeAuthorization != upgradeAuthorization;
}

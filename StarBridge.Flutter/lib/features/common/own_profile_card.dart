import 'package:flutter/widgets.dart';

/// What the signed-in user's own mini card shows, from the same sources as the
/// top-bar menu: the same person must look the same wherever they appear.
class OwnProfileCard {
  const OwnProfileCard({
    required this.handle,
    required this.wallpaperId,
    this.avatarImageData,
    this.presenceKey,
    this.status,
    this.statusTone,
  });
  final String handle, wallpaperId;

  /// A null picture is the account's own answer: callers' copies are not used.
  final String? avatarImageData, presenceKey, status;

  /// Set while the status line reports an account problem.
  final Color? statusTone;
}

/// Borrowed account state; [read] returns null while signed out.
class OwnProfileCardScope extends InheritedWidget {
  const OwnProfileCardScope({
    required this.changes,
    required this.read,
    required super.child,
    super.key,
  });
  final Listenable changes;
  final OwnProfileCard? Function(BuildContext context) read;

  static OwnProfileCardScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OwnProfileCardScope>();

  @override
  bool updateShouldNotify(OwnProfileCardScope oldWidget) =>
      changes != oldWidget.changes;
}

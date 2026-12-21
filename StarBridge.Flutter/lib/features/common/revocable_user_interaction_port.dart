import 'dart:async';

import 'package:flutter/widgets.dart';

import '../friends/friends_module.dart';
import '../personal_profile/personal_profile_models.dart';
import 'user_interaction.dart';

/// 0.7.4 TODO 83: a member directory's view of the shared user-interaction
/// port. A profile page opened from the directory holds this port; when the
/// directory loses its member data (a cleared refresh, an authorization or
/// identity failure, another directory, or the directory going away) the
/// port reports an invalidation, and the page withdraws the profile and the
/// avatar it was opened with. A revoked port never recovers; reopening the
/// profile from a fresh directory read gets a new port.
final class RevocableUserInteractionPort
    implements UserInteractionPort, ProfileSalutePort, RsiCitizenLinkPort {
  RevocableUserInteractionPort(this._inner) {
    _innerSubscription = _inner.invalidations.listen((_) => _changes.add(null));
  }

  final UserInteractionPort _inner;
  final _changes = StreamController<void>.broadcast();
  late final StreamSubscription<void> _innerSubscription;
  bool _revoked = false;
  bool get revoked => _revoked;

  void revoke() {
    if (_revoked) return;
    _revoked = true;
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Stream<void> get invalidations => _changes.stream;

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async {
    if (_revoked) {
      return const PersonalProfileSnapshot.unavailable(
        failureKey: 'profile.visitor.refreshMembers',
      );
    }
    final result = await _inner.profile(target);
    return _revoked
        ? const PersonalProfileSnapshot.unavailable(
            failureKey: 'profile.visitor.refreshMembers',
          )
        : result;
  }

  @override
  Future<ProfileSaluteResult> salute(String businessSubjectId) async {
    final inner = _inner;
    if (_revoked || inner is! ProfileSalutePort) {
      return ProfileSaluteResult.unavailable;
    }
    final result = await (inner as ProfileSalutePort).salute(businessSubjectId);
    return _revoked ? ProfileSaluteResult.unavailable : result;
  }

  @override
  Future<FriendRow?> social(UserTarget target) async =>
      _revoked ? null : _inner.social(target);

  /// S2 R1 P1-2: a revoked port refuses writes at once; the page learns of
  /// the revocation asynchronously, and the old reference must not reach
  /// the Host in between.
  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    if (_revoked) {
      return const FriendCommandResult('rejected', error: 'targetChanged');
    }
    return _inner.execute(action, reference);
  }

  @override
  Future<bool> openRsiCitizen(String handle) async {
    final inner = _inner;
    if (_revoked || inner is! RsiCitizenLinkPort) return false;
    final opened = await (inner as RsiCitizenLinkPort).openRsiCitizen(handle);
    return !_revoked && opened;
  }

  /// The shared port belongs to the app; only this view's resources close.
  @override
  Future<void> close() async {
    revoke();
    await _innerSubscription.cancel();
    await _changes.close();
  }
}

/// Provides a [RevocableUserInteractionPort] around the inherited port for
/// one member directory. Each [revocations] event retires the current port
/// (already opened profile pages withdraw their content) and later menus get
/// a fresh one. Disposing the scope revokes too.
class RevocableUserInteractionScope extends StatefulWidget {
  const RevocableUserInteractionScope({
    required this.revocations,
    required this.child,
    super.key,
  });

  final Stream<void> revocations;
  final Widget child;

  @override
  State<RevocableUserInteractionScope> createState() =>
      _RevocableUserInteractionScopeState();
}

class _RevocableUserInteractionScopeState
    extends State<RevocableUserInteractionScope> {
  StreamSubscription<void>? _subscription;
  UserInteractionPort? _innerPort;
  RevocableUserInteractionPort? _port;

  @override
  void initState() {
    super.initState();
    _subscription = widget.revocations.listen((_) => _retire());
  }

  @override
  void didUpdateWidget(RevocableUserInteractionScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A broadcast controller hands out a new stream object per access; equal
    // streams share a controller. Only a different source retires the port.
    if (oldWidget.revocations != widget.revocations) {
      unawaited(_subscription?.cancel());
      _subscription = widget.revocations.listen((_) => _retire());
      _retire();
    }
  }

  void _retire() {
    final old = _port;
    _port = null;
    if (old != null) unawaited(old.close());
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    final old = _port;
    _port = null;
    if (old != null) unawaited(old.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parent = UserInteractionScope.maybeOf(context);
    final inner = parent?.port;
    if (parent == null || inner == null) return widget.child;
    if (!identical(inner, _innerPort) || _port == null || _port!.revoked) {
      final old = _port;
      if (old != null && !identical(inner, _innerPort)) unawaited(old.close());
      _innerPort = inner;
      _port = RevocableUserInteractionPort(inner);
    }
    return UserInteractionScope(
      navigation: parent.navigation,
      port: _port,
      child: widget.child,
    );
  }
}

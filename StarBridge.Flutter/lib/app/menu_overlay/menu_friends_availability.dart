import 'dart:async';

import '../../features/friends/friends_module.dart';
import '../../shared/relay_services.dart';

final class MenuFriendsAvailability {
  MenuFriendsAvailability(
    FriendsPort port,
    this._active,
    this._ready,
    this._emit,
    this._poll, {
    required bool Function() searching,
    required void Function(FriendsSnapshot) project,
  }) {
    if (port is FriendsCachedDisplayPort) {
      _cache = (port as FriendsCachedDisplayPort).cachedDisplays.listen((
        display,
      ) {
        if (_active() &&
            RelayService.friends.blocked &&
            !searching() &&
            display != null &&
            !_ready()) {
          project(display.snapshot);
        }
      });
    }
    relayServices.addListener(_servicesChanged);
  }

  final bool Function() _active;
  final bool Function() _ready;
  final void Function() _emit;
  final void Function() _poll;
  StreamSubscription<FriendsCachedDisplay?>? _cache;
  Timer? _timer;

  bool keepReadyWhileBlocked(FriendsReadResult result) {
    if (!RelayService.friends.blocked ||
        !result.transientFailure ||
        result.state != FriendsReadState.unavailable ||
        !_ready()) {
      return false;
    }
    _emit();
    return true;
  }

  void _servicesChanged() {
    if (!_active()) return;
    _emit();
    if (!RelayService.friends.blocked && _timer == null) {
      startPolling();
      _poll();
    } else if (RelayService.friends.blocked) {
      stopPolling();
    }
  }

  void startPolling() {
    if (RelayService.friends.blocked) return;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _poll());
  }

  void stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    unawaited(_cache?.cancel());
    relayServices.removeListener(_servicesChanged);
    stopPolling();
  }
}

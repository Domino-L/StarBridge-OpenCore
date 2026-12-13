import 'dart:async';

import 'menu_preview_window_port.dart';
import 'menu_profile_navigation.dart';

final class MenuProfileChatOpening {
  bool _visible = false;
  Timer? _awaitingPanel;
  int? _pendingRequest;
  int _commsRevision = 0;

  Map<String, Object?>? dispatch(
    Object? arguments, {
    required int? opening,
    required MenuProfilesReadLease? profiles,
    required MenuFriendsReadLease? friends,
    required MenuCommsReadLease? comms,
    required MenuCommsReadLease Function()? obtainComms,
    required void Function(MenuCommsReadLease) bindAvatars,
  }) {
    if (arguments is! Map) return null;
    final action = arguments['action'], key = arguments['key'];
    final valid = opening != null && arguments['opening'] == opening;
    if (action == 'profile') {
      final request = arguments['profileChatRequest'];
      final opened =
          valid &&
          (request == null || request is int && request > 0) &&
          key is String &&
          validMenuProfileWindowKey(key) &&
          obtainComms != null &&
          _openProfileChat(
            key,
            request as int?,
            profiles,
            obtainComms(),
            bindAvatars,
          );
      return {
        'opened': opened,
        if (opened && request != null) 'profileChatRequest': request,
      };
    }
    if (!valid || action is! String || key is! String || key.length > 64) {
      return null;
    }
    if (action == 'friend') {
      openMenuWindowChat(action, key, friends, comms);
    } else {
      comms?.act(action, key);
    }
    return null;
  }

  bool _openProfileChat(
    String key,
    int? request,
    MenuProfilesReadLease? profiles,
    MenuCommsReadLease lease,
    void Function(MenuCommsReadLease) bindAvatars,
  ) {
    var before = _commsRevision;
    var temporary = false;
    final dispatched = openMenuWindowChat(
      'profile',
      key,
      profiles,
      lease,
      beforeOpen: () {
        bindAvatars(lease);
        temporary = !_visible && _awaitingPanel == null;
        if (temporary) lease.show(true);
        before = _commsRevision;
      },
    );
    // The opener publishes its loading view synchronously when switching.
    // A no-op, for example while sending, leaves the current view untouched.
    final opened = dispatched && _commsRevision != before;
    if (!opened) {
      if (temporary) lease.show(false);
    } else if (!_visible) {
      _awaitPanel(lease, request);
    }
    return opened;
  }

  void commsViewPublished() => _commsRevision++;

  void resetVisibility() {
    _visible = false;
    _clearPending();
  }

  void updateVisibility(
    bool visible,
    Object? request,
    MenuCommsReadLease lease,
  ) {
    final matches = request is int && request == _pendingRequest;
    final clearPrepared = visible && _awaitingPanel != null && !matches;
    _visible = visible;
    _clearPending();
    if (clearPrepared) {
      // An unrelated panel open starts with the normal communications list.
      lease.show(false);
    }
    lease.show(visible);
  }

  void _clearPending() {
    _awaitingPanel?.cancel();
    _awaitingPanel = null;
    _pendingRequest = null;
  }

  // The existing chat opener needs an active read lease before the renderer
  // displays the panel. Keep that lease active only if the panel is displayed.
  void _awaitPanel(MenuCommsReadLease lease, int? request) {
    _awaitingPanel?.cancel();
    _pendingRequest = request;
    _awaitingPanel = Timer(const Duration(seconds: 3), () {
      updateVisibility(false, null, lease);
    });
  }
}

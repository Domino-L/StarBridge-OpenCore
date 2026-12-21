import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import 'event_sharing_controller.dart';
import 'friend_sharing_controller.dart';
import 'game_id_visibility_controller.dart';
import 'privacy_page_drafts.dart';

final _editors = Expando<PrivacyBridgeEditors>();

PrivacyBridgeEditors privacyBridgeEditorsFor(
  Object owner,
  BridgeClientSession? session,
  ValueListenable<bool>? scmOnly,
) {
  final cached = _editors[owner];
  if (cached != null &&
      !cached.disposed &&
      identical(cached.session, session) &&
      identical(cached.scmOnly, scmOnly)) {
    return cached;
  }
  return _editors[owner] = PrivacyBridgeEditors(session, scmOnly);
}

/// Re-entering the route during a write observes the same receipt owner.
/// Advanced readers stay lazy until their existing editor is opened.
class PrivacyBridgeEditors extends ChangeNotifier {
  PrivacyBridgeEditors(this.session, this.scmOnly);
  final BridgeClientSession? session;
  final ValueListenable<bool>? scmOnly;
  final drafts = PrivacyPageDrafts(applyImmediately: true);
  bool disposed = false;
  FriendSharingController? _friends;
  EventSharingController? _events;
  GameIdVisibilityController? _gameId;
  FriendSharingController? get friends =>
      session == null ? null : _friends ??= FriendSharingController(session!);
  EventSharingController get events {
    if (_events == null) {
      _events = EventSharingController(session!, scmOnly: scmOnly);
      _events!.changes.addListener(notifyListeners);
    }
    return _events!;
  }

  GameIdVisibilityController get gameId {
    if (_gameId == null) {
      _gameId = GameIdVisibilityController(session!);
      _gameId!.changes.addListener(notifyListeners);
    }
    return _gameId!;
  }

  bool get savingEditors =>
      _events?.changes.busy == true || _gameId?.changes.busy == true;
  String? get editorErrorKey =>
      _events?.changes.errorKey ?? _gameId?.changes.errorKey;
  Future<void> get editorsSettled async {
    await Future.wait([
      if (_events != null) _events!.changes.settled,
      if (_gameId != null) _gameId!.changes.settled,
    ]);
  }

  int _users = 0;
  int _lease = 0;
  void acquire() {
    _users++;
    _lease++;
  }

  void release(Future<void> settled, VoidCallback onDisposed) {
    _users--;
    final lease = ++_lease;
    unawaited(
      Future.wait([
        settled,
        if (_events != null) _events!.changes.settled,
        if (_gameId != null) _gameId!.changes.settled,
      ]).then((_) {
        if (_users != 0 || lease != _lease) return;
        _friends?.dispose();
        _events?.dispose();
        _gameId?.dispose();
        drafts.dispose();
        disposed = true;
        super.dispose();
        onDisposed();
      }),
    );
  }
}

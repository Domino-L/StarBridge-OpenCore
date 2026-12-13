import 'dart:async';

import '../../shared/guide/guide_scope.dart';

import '../social_windows/window_idle_reclaim.dart';

import 'dart:convert';

import '../../shared/diagnostics/loading_metrics.dart';
import '../diagnostics/loading_diagnostics.dart';
import '../diagnostics/loading_tour.dart';

import 'package:flutter/services.dart';

import '../menu_overlay/menu_friends_session.dart';
import '../preferences/app_preferences_port.dart';
import '../social_windows/window_presentation.dart';
import '../social_windows/window_opening_source.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../platform/window/menu_preview_window_port.dart';
import '../../platform/window/menu_read_feedback.dart';
import '../../platform/window/menu_profile_navigation.dart';

/// One authenticated primary-engine lease; the auxiliary engine only renders
/// bounded snapshots and returns opaque UI keys. No second Host or account.
final class FriendsWindowBinding {
  late final _idleReclaim = WindowIdleReclaim(channel);
  FriendsWindowBinding({
    required MenuFriendsSession Function(void Function(Map<String, Object?>))
    create,
    required this.openChat,
    required this.openMessages,
    this.onOpeningFailed,
    required this.openProfile,
    this.preferences,
    this.guide,
    this.channel = const MethodChannel('starbridge/friends-primary'),
  }) {
    _session = create(_publish);
    _session.onRequestSent = () => guide?.controller.markDone('friend');
    channel.setMethodCallHandler(_receive);
    preferences?.projection.addListener(_presentationChanged);
    _unregisterTour = LoadingDiagnostics.registerTourWindow(
      'friends',
      LoadingTourWindow(open: open, close: () => _notify('detach')),
    );
  }

  final MethodChannel channel;
  GuideHub? guide;
  final AppPreferencesPort? preferences;
  final Future<void> Function(MenuChatTarget, bool Function()) openChat;
  final Future<void> Function(bool Function()) openMessages;
  final void Function()? onOpeningFailed;
  final Future<void> Function(MenuProfileTarget) openProfile;
  late final MenuFriendsSession _session;
  void Function()? _unregisterTour;
  bool _disposed = false, _visible = false, _openingNow = false;
  int _opening = 0, _revision = 0;
  String _openingSource = 'programmatic';
  Map<String, Object?> _view = const {'state': 'idle'};
  Map<String, Object?> get _snapshot => {
    'opening': _opening,
    'revision': _revision,
    'openingSource': _openingSource,
    if (preferences != null)
      'frame': encodeWindowFrame(
        preferences!.projection.value.effective,
        'friends',
      ),
    if (preferences != null)
      'presentation': encodeWindowPresentation(
        preferences!.projection.value.effective,
      ),
    'view': jsonEncode(_view),
  };

  /// D561 idle warm-up: build the hidden native window and engine now so the
  /// first click only shows it. Never shows, focuses or sends a snapshot.
  Future<bool> prepare() async {
    if (_disposed) return false;
    _idleReclaim.pause();
    try {
      return await channel.invokeMethod<bool>('prepare') == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      if (!_disposed && !_visible) _idleReclaim.resume();
    }
  }

  Future<bool> open() async {
    if (_disposed) return false;
    _idleReclaim.cancel();
    if (_openingNow) return true;
    _openingNow = true;
    final starting = !_visible;
    if (starting) {
      _openingSource = captureWindowOpeningSource().name;
      _opening++;
      _recordOpening(LoadingAuxiliaryPhase.request);
      _visible = true;
      withMenuReadOrigin(_openingSource, () => _session.show(true));
    }
    try {
      final shown = await channel.invokeMethod<bool>('show', _snapshot) == true;
      if (!shown && !_disposed) _hide();
      // Native answers once chrome or already painted content is visible.
      if (shown && starting) _recordOpening(LoadingAuxiliaryPhase.shown);
      return shown;
    } on PlatformException {
      _hide();
      return false;
    } on MissingPluginException {
      _hide();
      return false;
    } finally {
      _openingNow = false;
    }
  }

  void _recordOpening(LoadingAuxiliaryPhase phase) => LoadingMetrics.current
      ?.auxiliaryOpening(LoadingAuxiliarySurface.friends, phase, _opening);

  void _publish(Map<String, Object?> view) {
    if (_disposed) return;
    _view = view;
    _revision++;
    unawaited(_notify('snapshot', _snapshot));
  }

  void _presentationChanged() => _publish(_view);

  Future<void> _notify(String method, [Object? value]) async {
    try {
      await channel.invokeMethod<void>(method, value);
    } on PlatformException {
      // Closing/replacing the primary shell must never replay a command.
    } on MissingPluginException {
      // A missing native window never opens a main-window social page.
    }
  }

  void _hide() {
    _visible = false;
    _session.show(false);
  }

  Future<Object?> _receive(MethodCall call) async {
    final args = call.arguments;
    if (_disposed || args is! Map || args['opening'] != _opening) return false;
    if (call.method == 'contentShown') {
      _recordOpening(LoadingAuxiliaryPhase.contentPainted);
      return true;
    }
    if (call.method == 'openingFailed' && _visible) {
      _hide();
      onOpeningFailed?.call();
      return true;
    }
    if (call.method == 'engineCreated') {
      final from = args['beginWallUs'], to = args['endWallUs'];
      if (from is int && to is int) {
        LoadingMetrics.current?.auxiliaryEngine(
          LoadingAuxiliarySurface.friends,
          from,
          to,
        );
      }
      return true;
    }
    if (call.method == 'hidden') {
      _idleReclaim.hidden();
      _hide();
      return true;
    }
    if (call.method != 'action' ||
        !_visible ||
        args['revision'] != _revision ||
        args['scope'] != _view['scope']) {
      return false;
    }
    final action = args['action'], key = args['key'], value = args['value'];
    if (action is! String ||
        key is! String ||
        value is! String ||
        action.length > 32 ||
        key.length > 128 ||
        value.length > 128) {
      return false;
    }
    final opening = _opening, scope = _view['scope'];
    bool current() =>
        !_disposed &&
        _visible &&
        opening == _opening &&
        scope == _view['scope'];
    if (action == 'chat') {
      final target = _session.chatTarget(key);
      if (target == null) return false;
      await runStarBridgeActivation<void>(
        decodeWindowOpeningSource(args['motionSource']),
        () => openChat(target, current),
      );
    } else if (action == 'messages') {
      await runStarBridgeActivation<void>(
        decodeWindowOpeningSource(args['motionSource']),
        () => openMessages(current),
      );
    } else if (action == 'openMain') {
      // The retained add-friend icon still sends this retired action.
      return false;
    } else if (action == 'profile') {
      final target = _session.profileTarget(key);
      if (target == null) return false;
      await runStarBridgeActivation<void>(
        decodeWindowOpeningSource(args['motionSource']),
        () => openProfile(target),
      );
    } else {
      withMenuReadOrigin(
        args['motionSource'],
        () => _session.act(action, key, value),
      );
    }
    return true;
  }

  void dispose() {
    if (_disposed) return;
    _idleReclaim.dispose();
    _disposed = true;
    _visible = false;
    _unregisterTour?.call();
    channel.setMethodCallHandler(null);
    preferences?.projection.removeListener(_presentationChanged);
    _session.dispose();
    unawaited(_notify('detach'));
  }
}

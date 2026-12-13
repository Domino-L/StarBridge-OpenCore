import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/window/menu_external_browser_preferences.dart';
import '../../platform/window/menu_external_browser_reach.dart';
import 'menu_page_relay.dart';

/// Whether the menu is shown and can reach the Host, for work that should
/// stop while it is hidden (a hidden menu draws nothing and polls nothing).
abstract interface class MenuShownSignal {
  bool get shown;
  Listenable get shownChanges;
}

/// The menu engine's view of the default-browser window choice (D346 A). The
/// menu engine has no Host pipe of its own; both routes travel through the
/// primary's page relay (account-free, so local mode works too).
final class MenuRelayExternalBrowserPreferences
    implements
        MenuExternalBrowserPreferencesPort,
        MenuShownSignal,
        MenuExternalBrowserReach {
  MenuRelayExternalBrowserPreferences(
    this.relay, {
    this.timeout = const Duration(seconds: 3),
    this.connectTimeout = const Duration(seconds: 10),
    this.preview,
  });
  final MenuPageRelay relay;

  /// True while the shown menu is the preview opened from the client (no
  /// page relay there, ever). In game a relay that is reconnecting is not
  /// the preview: it reads as "could not read" and is retried.
  final bool Function()? preview;

  /// A read or write that cannot finish in time counts as "could not".
  final Duration timeout;

  /// The relay greeting backs off (1, 2, 4… s) after a failed hello; waiting
  /// only 3 s for it made one slow greeting a lasting "could not read"
  /// (build124 feedback 11-29). Callers retry after this.
  final Duration connectTimeout;
  String? _problem;

  @override
  String? get problem => _problem;
  @override
  bool get stopped => relay.greetingStopped;
  @override
  void retry() => relay.retryGreeting();

  @override
  bool get shown => relay.active;
  @override
  Listenable get shownChanges => relay;

  @override
  bool get reachable => !(preview?.call() ?? false);
  @override
  Listenable get changes => relay;

  Future<T> _with<T>(
    Future<T> Function(MenuExternalBrowserPreferencesPort port) work,
  ) async {
    final holder = Object();
    try {
      final session = await relay
          .connect(holder: holder)
          .timeout(connectTimeout);
      if (session == null) {
        throw const BridgeClientException(
          'menuExternalBrowser.session_unavailable',
        );
      }
      return await work(BridgeMenuExternalBrowserPreferences(session))
          .timeout(timeout);
    } finally {
      unawaited(relay.releaseFor(holder));
    }
  }

  @override
  Future<MenuExternalBrowserPreferences> read() async =>
      await readSaved() ?? MenuExternalBrowserPreferences.defaults;

  @override
  Future<MenuExternalBrowserPreferences?> readSaved() async {
    if (relay.greetingStopped) {
      _problem = relay.greetingProblem ?? 'noAnswer';
      return null;
    }
    final holder = Object();
    var connected = false;
    try {
      final session = await relay
          .connect(holder: holder)
          .timeout(connectTimeout);
      if (session == null) {
        // The primary has not opened its relay to this menu at all (no Host
        // session there yet): not the same as a primary that does not answer.
        _problem = !relay.enabled
            ? 'relayOff'
            : relay.greetingProblem ?? 'noAnswer';
        return null;
      }
      connected = true;
      final result = await BridgeMenuExternalBrowserPreferences(session)
          .readSavedWithProblem()
          .timeout(timeout);
      _problem = result.problem;
      return result.value;
    } on TimeoutException {
      _problem = connected
          ? 'readTimeout'
          : relay.greetingProblem ?? 'noAnswer';
      return null;
    } on Object {
      _problem = connected
          ? 'readRefused'
          : relay.greetingProblem ?? 'noAnswer';
      return null;
    } finally {
      unawaited(relay.releaseFor(holder));
    }
  }

  @override
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  }) => _with(
    (port) => port.update(
      mode: mode,
      fallbackNoticeShown: fallbackNoticeShown,
      bounds: bounds,
      clearBounds: clearBounds,
    ),
  );
}

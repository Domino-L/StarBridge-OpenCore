// Where menu web pages open: the built-in browser or the default browser's
// small `--app` window (D346 option A, 0.7.4).
//
// Stored by Host in its own device file `menu-external-browser.v1.json`, not
// in `menu-preferences.v1.json`. 0.7.3 reads the menu settings file strictly:
// one extra field under `settings.browser` would make it discard the whole
// file. 0.7.3 never reads this separate file, so rolling back to 0.7.3 raises
// no error; the window choice simply has no effect there and pages open in
// the built-in browser.
//
// Device-local and account-free, so local mode can use it too. No URL,
// browser data or window title is ever sent or stored.

import 'dart:async';

import '../bridge/bridge_client_session.dart';

enum MenuExternalBrowserMode {
  /// Not asked yet: the first browser open shows the choice prompt.
  unset,
  builtin,
  external,
}

final class MenuExternalBrowserBounds {
  const MenuExternalBrowserBounds(this.x, this.y, this.width, this.height);
  final int x, y, width, height;

  static MenuExternalBrowserBounds? tryParse(Object? raw) {
    if (raw is! Map || raw.length != 4) return null;
    final x = raw['x'], y = raw['y'], w = raw['width'], h = raw['height'];
    if (x is! int || y is! int || w is! int || h is! int) return null;
    final value = MenuExternalBrowserBounds(x, y, w, h);
    return value.valid ? value : null;
  }

  bool get valid =>
      x >= -32768 &&
      x <= 32768 &&
      y >= -32768 &&
      y <= 32768 &&
      width >= 200 &&
      width <= 16384 &&
      height >= 200 &&
      height <= 16384;

  Map<String, int> toMap() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      other is MenuExternalBrowserBounds &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

final class MenuExternalBrowserPreferences {
  const MenuExternalBrowserPreferences({
    this.mode = MenuExternalBrowserMode.unset,
    this.fallbackNoticeShown = false,
    this.bounds,
  });

  static const defaults = MenuExternalBrowserPreferences();

  final MenuExternalBrowserMode mode;

  /// "Your default browser has no small window; using the built-in browser"
  /// is shown once only.
  final bool fallbackNoticeShown;
  final MenuExternalBrowserBounds? bounds;

  static bool isWellFormed(Object? raw) =>
      raw is Map &&
      raw.length == 4 &&
      raw['schemaVersion'] == 1 &&
      raw['fallbackNoticeShown'] is bool &&
      raw.containsKey('bounds') &&
      MenuExternalBrowserMode.values.any(
        (value) => value.name == raw['mode'],
      ) &&
      (raw['bounds'] == null ||
          MenuExternalBrowserBounds.tryParse(raw['bounds']) != null);

  /// Strict: anything malformed reads as the defaults (unset), never a
  /// page-level error.
  factory MenuExternalBrowserPreferences.parse(Object? raw) {
    if (raw is! Map ||
        raw.length != 4 ||
        raw['schemaVersion'] != 1 ||
        raw['fallbackNoticeShown'] is! bool ||
        !raw.containsKey('bounds')) {
      return defaults;
    }
    final mode = MenuExternalBrowserMode.values
        .where((value) => value.name == raw['mode'])
        .firstOrNull;
    final bounds = raw['bounds'] == null
        ? null
        : MenuExternalBrowserBounds.tryParse(raw['bounds']);
    if (mode == null || (raw['bounds'] != null && bounds == null)) {
      return defaults;
    }
    return MenuExternalBrowserPreferences(
      mode: mode,
      fallbackNoticeShown: raw['fallbackNoticeShown'] as bool,
      bounds: bounds,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MenuExternalBrowserPreferences &&
      other.mode == mode &&
      other.fallbackNoticeShown == fallbackNoticeShown &&
      other.bounds == bounds;

  @override
  int get hashCode => Object.hash(mode, fallbackNoticeShown, bounds);
}

/// A settings owner that can reach the window choice (null while it cannot).
abstract interface class MenuExternalBrowserProvider {
  MenuExternalBrowserPreferencesPort? get externalBrowser;
}

abstract interface class MenuExternalBrowserPreferencesPort {
  /// Never throws: an unavailable Host reads as [MenuExternalBrowserPreferences.defaults].
  Future<MenuExternalBrowserPreferences> read();

  /// Null when the saved choice could not be read. Callers that may write use
  /// this, so "could not read" is never mistaken for "not chosen yet".
  Future<MenuExternalBrowserPreferences?> readSaved();

  /// Partial update; omitted fields keep their saved value. Pass
  /// [clearBounds] to forget the remembered window position.
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  });
}

final class BridgeMenuExternalBrowserPreferences
    implements MenuExternalBrowserPreferencesPort {
  BridgeMenuExternalBrowserPreferences(this.session)
    : _generation = session.activeGeneration;
  final BridgeClientSession session;
  final int _generation;

  static const _read = 'applicationPreferences.menu.externalBrowser.get';
  static const _update = 'applicationPreferences.menu.externalBrowser.update';
  static const _unavailable = 'menuExternalBrowser.session_unavailable';

  @override
  Future<MenuExternalBrowserPreferences> read() async =>
      await readSaved() ?? MenuExternalBrowserPreferences.defaults;

  @override
  Future<MenuExternalBrowserPreferences?> readSaved() async =>
      (await readSavedWithProblem()).value;

  /// Reads the saved choice with a reason when it could not be read.
  Future<({MenuExternalBrowserPreferences? value, String? problem})>
  readSavedWithProblem() async {
    try {
      if (session.activeGeneration != _generation) {
        return (value: null, problem: 'readRefused');
      }
      final result = await session.request(
        _read,
        payload: const {'schemaVersion': 1},
      );
      if (session.activeGeneration != _generation) {
        return (value: null, problem: 'readRefused');
      }
      if (!MenuExternalBrowserPreferences.isWellFormed(result.payload)) {
        return (value: null, problem: 'readInvalid');
      }
      return (
        value: MenuExternalBrowserPreferences.parse(result.payload),
        problem: null,
      );
    } on TimeoutException {
      return (value: null, problem: 'readTimeout');
    } on BridgeTimeoutException {
      return (value: null, problem: 'readTimeout');
    } on Object {
      return (value: null, problem: 'readRefused');
    }
  }

  @override
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  }) async {
    if (bounds != null && (clearBounds || !bounds.valid)) {
      throw ArgumentError.value(bounds, 'bounds');
    }
    final patch = <String, Object?>{
      'mode': ?mode?.name,
      'fallbackNoticeShown': ?fallbackNoticeShown,
      if (bounds != null) 'bounds': bounds.toMap(),
      if (clearBounds) 'bounds': null,
    };
    if (patch.isEmpty) throw ArgumentError('Empty external browser update');
    if (session.activeGeneration != _generation) {
      throw const BridgeClientException(_unavailable);
    }
    final result = await session.request(
      _update,
      payload: {'schemaVersion': 1, 'patch': patch},
      timeout: const Duration(seconds: 3),
    );
    if (session.activeGeneration != _generation) {
      throw const BridgeClientException(_unavailable);
    }
    // A save must never look like "not chosen yet" to the caller.
    if (!MenuExternalBrowserPreferences.isWellFormed(result.payload)) {
      throw const FormatException('Invalid external browser reply');
    }
    return MenuExternalBrowserPreferences.parse(result.payload);
  }
}

/// Follows whatever Host session is current, so a settings row can always be
/// shown: with no session it reads as "could not read" (greyed with a
/// reason) instead of disappearing.
final class SessionMenuExternalBrowserPreferences
    implements MenuExternalBrowserPreferencesPort {
  SessionMenuExternalBrowserPreferences(this.session);
  final BridgeClientSession? Function() session;

  BridgeMenuExternalBrowserPreferences? _port() {
    final current = session();
    if (current == null || current.isClosed) return null;
    return BridgeMenuExternalBrowserPreferences(current);
  }

  @override
  Future<MenuExternalBrowserPreferences> read() async =>
      await readSaved() ?? MenuExternalBrowserPreferences.defaults;

  @override
  Future<MenuExternalBrowserPreferences?> readSaved() async =>
      _port()?.readSaved();

  @override
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  }) {
    final port = _port();
    if (port == null) {
      throw const BridgeClientException(
        'menuExternalBrowser.session_unavailable',
      );
    }
    return port.update(
      mode: mode,
      fallbackNoticeShown: fallbackNoticeShown,
      bounds: bounds,
      clearBounds: clearBounds,
    );
  }
}

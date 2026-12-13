import '../bridge/bridge_client_session.dart';
import 'menu_settings_read.dart';

/// Permission and a single last page, scoped to local mode or the account. Kept separate
/// from device window preferences and never included in shareable presets.
final class MenuBrowserResume {
  const MenuBrowserResume(
    this.revision,
    this.enabled,
    this.url, {
    this.scope = '',
  });
  final int revision;
  final bool enabled;
  final String? url;

  /// Opaque Host token for the storage scope (local mode or account) this
  /// value was read in. Writes echo it so a write can never cross scopes.
  final String scope;
  Map<String, Object?> toMap() => {
    'schemaVersion': 1,
    'revision': revision,
    'enabled': enabled,
    'url': url,
    'scope': scope,
  };
  static bool validScope(Object? value) =>
      value is String &&
      value.length <= 64 &&
      RegExp(r'^[0-9a-f]*$').hasMatch(value);
  static bool validUrl(String url) {
    final uri = Uri.tryParse(url);
    return url.isNotEmpty &&
        url.length <= 4096 &&
        url.trim() == url &&
        !RegExp(r'[\x00-\x20\x7f\\]').hasMatch(url) &&
        uri != null &&
        const ['https', 'http'].contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        !uri.host.contains('%') &&
        uri.userInfo.isEmpty;
  }

  factory MenuBrowserResume.parse(Object? raw) {
    if (raw is! Map ||
        raw.length != 5 ||
        !validScope(raw['scope']) ||
        raw['schemaVersion'] != 1 ||
        raw['revision'] is! int ||
        (raw['revision'] as int) < 0 ||
        raw['enabled'] is! bool ||
        !raw.containsKey('url') ||
        (raw['url'] != null &&
            (raw['url'] is! String || !validUrl(raw['url'] as String))) ||
        (raw['enabled'] == false && raw['url'] != null)) {
      throw const FormatException('Invalid browser resume settings');
    }
    return MenuBrowserResume(
      raw['revision'],
      raw['enabled'],
      raw['url'],
      scope: raw['scope'],
    );
  }
}

abstract interface class MenuBrowserResumePort {
  Future<MenuBrowserResume> read();
  Future<MenuBrowserResume> setEnabled(MenuBrowserResume saved, bool enabled);
  Future<MenuBrowserResume> remember(MenuBrowserResume saved, String url);
}

abstract interface class MenuBrowserResumeProvider {
  MenuBrowserResumePort? get browserResume;
}

final class BridgeMenuBrowserResume implements MenuBrowserResumePort {
  BridgeMenuBrowserResume(this.session, {this.isCurrent})
    : _generation = session.activeGeneration;
  final BridgeClientSession session;
  final int _generation;
  final bool Function()? isCurrent;
  bool get _current =>
      session.activeGeneration == _generation && (isCurrent?.call() ?? true);
  @override
  Future<MenuBrowserResume> read() => _send('read', const {});
  @override
  Future<MenuBrowserResume> setEnabled(MenuBrowserResume saved, bool enabled) =>
      _send('update', {
        'expectedRevision': saved.revision,
        'expectedScope': saved.scope,
        'enabled': enabled,
      });
  @override
  Future<MenuBrowserResume> remember(MenuBrowserResume saved, String url) {
    if (!saved.enabled || !MenuBrowserResume.validUrl(url)) {
      throw const FormatException('Browser address saving is not permitted');
    }
    return _send('remember', {
      'expectedRevision': saved.revision,
      'expectedScope': saved.scope,
      'url': url,
    });
  }

  Future<MenuBrowserResume> _send(
    String action,
    Map<String, Object?> payload,
  ) async {
    if (!_current) {
      throw const BridgeClientException(
        'menuBrowserResume.session_unavailable',
      );
    }
    final result = action == 'read'
        ? await readMenuSettings(
            session,
            'menuBrowserResume.read',
            unavailableCode: 'menuBrowserResume.session_unavailable',
            isCurrent: () => _current,
          )
        : await session.request(
            'menuBrowserResume.$action',
            payload: {'schemaVersion': 1, ...payload},
            timeout: const Duration(seconds: 3),
          );
    if (!_current) {
      throw const BridgeClientException(
        'menuBrowserResume.session_unavailable',
      );
    }
    return MenuBrowserResume.parse(result.payload);
  }
}

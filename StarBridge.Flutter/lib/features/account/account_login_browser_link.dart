import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_envelope.dart';
import 'account_module.dart';

abstract interface class AccountLoginBrowserLinkProvider {
  ValueListenable<String?> get loginBrowserLink;
}

final _empty = ValueNotifier<String?>(null);

extension AccountLoginBrowserLinkAccess on AccountModule {
  ValueListenable<String?> get loginBrowserLink => switch (this) {
    final AccountLoginBrowserLinkProvider provider => provider.loginBrowserLink,
    _ => _empty,
  };
}

/// Memory only; events outside the locally active login are ignored.
final class AccountLoginBrowserLink extends ValueNotifier<String?> {
  AccountLoginBrowserLink() : super(null);
  int? _generation;
  String? _attemptId;
  bool _disposed = false;
  String? get attemptId => _attemptId;

  // A sign-in still in flight may finish after the adapter closes; late
  // begin/clear/observe calls must not touch a disposed notifier.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  void begin(int generation, String attemptId) {
    if (_disposed) return;
    value = null;
    _generation = generation;
    _attemptId = attemptId;
  }

  void clear(String? attemptId) {
    if (_disposed || attemptId == null || attemptId != _attemptId) return;
    _generation = null;
    _attemptId = null;
    value = null;
  }

  void observe(BridgeEnvelope event) {
    if (_disposed ||
        event.name != 'account.loginBrowserFallback' ||
        event.sessionGeneration != _generation ||
        event.payload['attemptId'] != _attemptId ||
        event.payload['schemaVersion'] != 1) {
      return;
    }
    final url = event.payload['authorizationUrl'];
    if (url == null) {
      clear(_attemptId);
      return;
    }
    if (url is! String) return;
    final uri = Uri.tryParse(url);
    if (uri?.scheme == 'https' &&
        uri!.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      value = url;
    }
  }
}

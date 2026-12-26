import 'package:flutter/widgets.dart';

import '../../features/game_log/bridge_game_telemetry.dart';
import '../../features/game_log/game_telemetry_port.dart';
import '../../features/game_log/game_telemetry_settings_page.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// Home and settings borrow one subscription owned by the registry.
final class GameTelemetryComposition {
  GameTelemetryComposition(this._session);

  final BridgeClientSession? _session;
  BridgeGameTelemetry? _bridge;
  bool _disposed = false;

  GameTelemetryPort? get port {
    final session = _session;
    if (_disposed || session == null || session.isClosed) return null;
    return _bridge ??= BridgeGameTelemetry(session);
  }

  WidgetBuilder? get builder {
    final shared = port;
    if (shared == null) return null;
    return (_) => GameTelemetrySettingsPage(port: shared);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _bridge?.dispose();
    _bridge = null;
  }
}

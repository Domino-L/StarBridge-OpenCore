import '../preferences/app_preferences.dart';
import '../presence/manual_presence.dart';
import '../../features/onboarding/connection_mode_port.dart';
import 'tray_now_row.dart';
import 'tray_person_row.dart';
import 'tray_quick_panel.dart';

/// Display-only projection shared with the auxiliary view. No token, account
/// authority/subject, endpoint, local path or raw game data crosses this seam.
class TraySurfaceSnapshot {
  const TraySurfaceSnapshot({
    required this.scope,
    required this.state,
    this.presence,
    this.canChangePresence = false,
    this.canToggleOverlay = false,
    this.locale = 'zh-CN',
    this.dark = true,
    this.reduceMotion = false,
    this.performanceMode = false,
    this.styleId = 'future_restraint_a',
    this.interactionStyle = 'scan',
    this.automaticKey = 'presence.unknown',
    this.opening = 0,
    this.keyboard = false,
    this.connectionMode = ConnectionModeState.unsupported,
    this.canEnterOffline = false,
    this.canRestoreOnline = false,
    this.revision = 0,
    this.holidayId,
    this.nowSerial = 0,
    this.trayDot,
    this.quietAvailable = false,
    this.quietActive = false,
    this.quietUntil,
    this.quietTooltip,
    this.trayLeftClick = TrayLeftClick.mainWindow,
  });

  /// 0.7.4 TODO 24 step 2: the confirmed own status for the tray icon dot,
  /// one of [trayDots] or null (no dot). Invisible is reported as offline.
  static const trayDots = {'inGame', 'online', 'offline'};
  final String? trayDot, quietTooltip;
  final bool quietAvailable, quietActive;
  final DateTime? quietUntil;
  final TrayLeftClick trayLeftClick;

  /// 0.7.4 tray B. The avatar is the account menu's inline image; it only
  /// crosses when it is a PNG/JPEG data URI of at most 128 KiB decoded bytes,
  /// otherwise the sender leaves it out and the initial is shown.
  static const maxAvatarBytes = 128 * 1024;
  static final _holidayPattern = RegExp(r'^[a-z0-9-]{1,32}$');

  /// Exact decoded size from the Base64 length and padding (R1 P1-2).
  static bool avatarAllowed(String value) {
    const png = 'data:image/png;base64,', jpeg = 'data:image/jpeg;base64,';
    final prefix = value.startsWith(png)
        ? png
        : value.startsWith(jpeg)
        ? jpeg
        : null;
    if (prefix == null) return false;
    final body = value.length - prefix.length;
    if (body == 0 || body % 4 != 0) return false;
    final padding = value.endsWith('==')
        ? 2
        : value.endsWith('=')
        ? 1
        : 0;
    return body ~/ 4 * 3 - padding <= maxAvatarBytes;
  }

  /// Changes whenever the "now" row shows a different item. The open action
  /// carries the serial the user saw, so a stale click never opens a newer
  /// item (R1 P1-3). It is a counter, not an id or a route.
  final int nowSerial;

  /// Same transport rule as the menu overlay's holiday id.
  final String? holidayId;
  final int scope, opening;
  final int revision;
  final TrayQuickPanelState state;
  final PresenceVisibility? presence;
  final ConnectionModeState connectionMode;
  final bool canEnterOffline;
  final bool canRestoreOnline;
  final bool canChangePresence, canToggleOverlay, dark, reduceMotion, keyboard;
  final bool performanceMode;
  final String locale, styleId, automaticKey, interactionStyle;
  Map<String, Object?> toMap() => {
    'schemaVersion': 1,
    'scope': scope,
    'revision': revision,
    'runtime': state.runtime.name,
    'overlay': state.overlay.name,
    'version': state.version,
    'scene': state.scene,
    'mode': presence?.name,
    'canChangePresence': canChangePresence,
    'connectionMode': connectionMode.name,
    'canEnterOffline': canEnterOffline,
    'canRestoreOnline': canRestoreOnline,
    'canToggleOverlay': canToggleOverlay,
    'locale': locale,
    'dark': dark,
    'reduceMotion': reduceMotion,
    'performanceMode': performanceMode,
    'styleId': styleId,
    'interactionStyle': interactionStyle,
    'automaticKey': automaticKey,
    'personName': state.person?.name,
    'personPresenceKey': state.person?.presenceKey,
    'personAvatar': state.person?.avatar,
    'personLocation': state.person?.location,
    'nowTitle': state.now?.title,
    'nowDetail': state.now?.detail,
    'holidayId': holidayId,
    'nowSerial': nowSerial,
    'trayDot': trayDot,
    if (quietAvailable) 'quietAvailable': true,
    if (quietActive) 'quietActive': true,
    if (quietUntil != null) 'quietUntil': quietUntil!.toUtc().toIso8601String(),
    if (quietTooltip != null) 'quietTooltip': quietTooltip,
    'trayLeftClick': trayLeftClick.name,
  };
  static TraySurfaceSnapshot parse(Object? input) {
    if (input is! Map ||
        input['schemaVersion'] != 1 ||
        input['scope'] is! int) {
      throw const FormatException('Invalid tray snapshot');
    }
    if (input.containsKey('revision') &&
        (input['revision'] is! int ||
            (input['revision'] as int) < 0 ||
            (input['revision'] as int) > 9007199254740991)) {
      throw const FormatException('Invalid projection revision');
    }
    String? text(String key) {
      final v = input[key];
      if (v == null) return null;
      if (v is! String || v.length > 256) {
        throw const FormatException('Invalid label');
      }
      return v;
    }

    String? avatar() {
      final v = input['personAvatar'];
      if (v == null) return null;
      if (v is! String || !avatarAllowed(v)) {
        throw const FormatException('Invalid avatar');
      }
      return v;
    }

    final holiday = text('holidayId');
    if (holiday != null && !_holidayPattern.hasMatch(holiday)) {
      throw const FormatException('Invalid holiday');
    }
    final personName = text('personName');
    final trayDot = input['trayDot'];
    if (trayDot != null && !trayDots.contains(trayDot)) {
      throw const FormatException('Invalid tray dot');
    }
    final nowSerial = input['nowSerial'] ?? 0;
    if (nowSerial is! int || nowSerial < 0 || nowSerial > 9007199254740991) {
      throw const FormatException('Invalid now serial');
    }
    final nowTitle = text('nowTitle');
    final quietAvailable = input['quietAvailable'] ?? false;
    final quietActive = input['quietActive'] ?? false;
    final quietDeadline = text('quietUntil');
    final quietUntil = quietDeadline == null
        ? null
        : DateTime.tryParse(quietDeadline);
    final quietTooltip = text('quietTooltip');
    if (quietAvailable is! bool ||
        quietActive is! bool ||
        (quietActive && !quietAvailable) ||
        (quietDeadline != null && (quietUntil == null || !quietActive)) ||
        (quietTooltip != null && !quietActive)) {
      throw const FormatException('Invalid Do not disturb projection');
    }

    bool flag(String key) {
      final v = input[key];
      if (v is! bool) throw const FormatException('Invalid flag');
      return v;
    }

    final runtime = TrayRuntimeState.values
        .where((v) => v.name == input['runtime'])
        .firstOrNull;
    final overlay = TrayOverlayState.values
        .where((v) => v.name == input['overlay'])
        .firstOrNull;
    final mode = PresenceVisibility.values
        .where((v) => v.name == input['mode'])
        .firstOrNull;
    if (runtime == null ||
        overlay == null ||
        (input['mode'] != null && mode == null)) {
      throw const FormatException('Invalid state');
    }
    final connectionMode = input.containsKey('connectionMode')
        ? ConnectionModeState.values
              .where((v) => v.name == input['connectionMode'])
              .firstOrNull
        : ConnectionModeState.unsupported;
    if (connectionMode == null ||
        input.containsKey('canEnterOffline') &&
            input['canEnterOffline'] is! bool ||
        input['canEnterOffline'] == true &&
            connectionMode != ConnectionModeState.online ||
        input.containsKey('canRestoreOnline') &&
            input['canRestoreOnline'] is! bool ||
        input['canRestoreOnline'] == true &&
            connectionMode != ConnectionModeState.offline) {
      throw const FormatException('Invalid connection mode');
    }
    return TraySurfaceSnapshot(
      scope: input['scope'] as int,
      state: TrayQuickPanelState(
        runtime: runtime,
        overlay: overlay,
        version: text('version'),
        scene: text('scene'),
        person: personName == null
            ? null
            : TrayPerson(
                name: personName,
                presenceKey: text('personPresenceKey'),
                avatar: avatar(),
                location: text('personLocation'),
              ),
        now: nowTitle == null
            ? null
            : TrayNowItem(title: nowTitle, detail: text('nowDetail')),
      ),
      presence: mode,
      revision: input['revision'] as int? ?? 0,
      connectionMode: connectionMode,
      canEnterOffline: input['canEnterOffline'] == true,
      canRestoreOnline: input['canRestoreOnline'] == true,
      canChangePresence: flag('canChangePresence'),
      canToggleOverlay: flag('canToggleOverlay'),
      locale: text('locale') ?? 'zh-CN',
      dark: flag('dark'),
      reduceMotion: flag('reduceMotion'),
      // Lenient: a snapshot without it keeps the full look.
      performanceMode: input['performanceMode'] == true,
      styleId: text('styleId') ?? 'future_restraint_a',
      interactionStyle: text('interactionStyle') ?? 'scan',
      automaticKey: text('automaticKey') ?? 'presence.unknown',
      opening: input['opening'] is int ? input['opening'] as int : 0,
      keyboard: input['keyboard'] == true,
      holidayId: holiday,
      nowSerial: nowSerial,
      trayDot: trayDot as String?,
      quietAvailable: quietAvailable,
      quietActive: quietActive,
      quietUntil: quietUntil,
      quietTooltip: quietTooltip,
      trayLeftClick: TrayLeftClick.parse(input['trayLeftClick']),
    );
  }
}

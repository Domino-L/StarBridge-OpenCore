import 'dart:async';
import 'dart:math';

import '../appearance/holiday_boundary_clock.dart';

import 'package:flutter/foundation.dart';

import '../../features/game_log/game_log_controller.dart';
import '../../features/official_fleet/official_fleet_rally.dart';
import '../../features/overlay_settings/overlay_settings_module.dart';
import '../../features/party_rooms/party_rooms_module.dart';
import '../../features/settings/local_privacy_controller.dart';
import '../../features/settings/community_sharing.dart';
import '../../features/settings/local_privacy_settings.dart';
import '../menu_overlay/menu_holiday.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../preferences/app_preferences.dart';
import '../preferences/app_preferences_projection.dart';
import '../localization/app_strings.dart';
import '../presence/connected_manual_presence.dart';
import '../presence/manual_presence.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import 'tray_now_row.dart';
import 'tray_person_row.dart';
import 'tray_quick_panel.dart';
import 'tray_surface_coordinator.dart';
import 'tray_surface_snapshot.dart';
import '../global_quiet/global_quiet_source.dart';
import '../global_quiet/global_quiet_ui.dart';
import '../localization/global_quiet_strings.dart';

/// 0.7.4 TODO 24 (调度 11-22): what the tray's "now" row may show, in order.
/// An ongoing rally first, then the current room, otherwise no row. The exec
/// hangar stays out of the tray. Change the order here only.
enum TrayNowSource { rally, room }

const trayNowOrder = <TrayNowSource>[TrayNowSource.rally, TrayNowSource.room];

/// One projection for the auxiliary surface. All writes reuse owning modules.
class TrayApplicationBinding {
  TrayApplicationBinding({
    required this.preferences,
    required this.chrome,
    required this.overlay,
    required this.openOverlaySettings,
    this.presence,
    this.gameLog,
    this.localPrivacy,
    this.rally,
    this.rooms,
    this.openRoute,
    this.globalQuiet,
    this.openQuietSettings,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _listeners = [
      preferences,
      chrome,
      overlay.projection,
      if (overlay.workspace != null) overlay.workspace!.projection,
      if (presence != null) presence!.source.controller,
      ?gameLog,
      ?localPrivacy,
      ?rally,
      ?rooms,
      ?globalQuiet,
    ];
    for (final item in _listeners) {
      item.addListener(_changed);
    }
    _holidayClock = HolidayBoundaryClock(now: _now);
    _holidayClock.addListener(_changed);
    _changed();
    _coordinator = TraySurfaceCoordinator(
      snapshot: _snapshot,
      refresh: () async {
        await presence?.refresh();
        await overlay.synchronize();
      },
      openOverlaySettings: openOverlaySettings,
      globalQuiet: globalQuiet,
      openQuietSettings: openQuietSettings,
      toggleOverlay: () async {
        final workspace = overlay.workspace;
        if (workspace != null) {
          final state = workspace.projection.value;
          if (state.runtime.graphicsUnsupported) return;
          final language = preferences.value.effective.locale.languageCode;
          final completed =
              state.runtime.enabled || state.runtime.windowState == 'opening'
              ? await workspace.closeRuntime(language)
              : state.runtime.failed
              ? await workspace.retryRuntime(language)
              : await workspace.openRuntime(language);
          if (!completed) throw StateError('Overlay unavailable');
          return;
        }
        final value = overlay.projection.value;
        if (!value.canEdit ||
            value.settings == null ||
            !await overlay.save(
              value.settings!.copyWith(enabled: !value.settings!.enabled),
            )) {
          throw StateError('Overlay unavailable');
        }
      },
      setPresence: presence == null
          ? null
          : (mode) async {
              final control = presence!.source.controller;
              await control.select(mode);
              if (control.failed || control.snapshot.confirmedMode != mode) {
                throw StateError('Unconfirmed presence');
              }
            },
      openNow: openRoute == null
          ? null
          : () async {
              final route = _nowRoute;
              if (route == null) throw StateError('Nothing to open');
              final serial = _nowSerial;
              // Checked again after any leave confirmation, right before the
              // page changes: the row may have moved on meanwhile.
              await openRoute!(route, () => !_disposed && _nowSerial == serial);
            },
    );
    _releaseWatch = overlay.watch();
  }
  final ValueListenable<AppPreferencesProjection> preferences;
  final ValueListenable<ShellChromeProjection> chrome;
  final OverlaySettingsModule overlay;
  final ConnectedManualPresence? presence;
  final Future<void> Function() openOverlaySettings;
  final Future<void> Function()? openQuietSettings;
  final GlobalQuietSource? globalQuiet;

  /// Read-only sources for the tray B rows (调度 11-22). Nothing is written.
  final ValueListenable<GameLogView>? gameLog;
  final LocalPrivacyController? localPrivacy;
  final OfficialFleetRallyController? rally;
  final PartyRoomsModule? rooms;

  /// Opens a page in the main window. `isCurrent` is checked right before
  /// the page changes; the future fails if the page did not change.
  final Future<void> Function(String route, bool Function() isCurrent)?
  openRoute;
  late final HolidayBoundaryClock _holidayClock;
  bool _disposed = false;
  final DateTime Function() _now;
  String? _nowRoute;
  Timer? _nowExpiry;
  Object? _nowIdentity;
  int _nowSerial = 0;
  late final List<Listenable> _listeners;
  late final TraySurfaceCoordinator _coordinator;
  late final VoidCallback _releaseWatch;
  final _snapshot = ValueNotifier(
    const TraySurfaceSnapshot(scope: 0, state: TrayQuickPanelState()),
  );
  Object? _scope;
  // A binding-local nonce also rejects a stale auxiliary view after rebinding.
  // Stay exactly representable across JSON and native channel number codecs.
  final _scopeIds = Random.secure();
  int _generation = 0;
  int _projectionRevision = 0;
  void _changed() {
    final p = preferences.value.effective;
    final o = overlay.projection.value;
    final workspace = overlay.workspace?.projection.value;
    final c = chrome.value;
    final scene = c.overlay.optionById(c.overlay.actualSceneId);
    final manual = presence?.source.controller;
    final nextScope = manual?.snapshot.scope;
    if (_generation == 0 || nextScope != _scope) {
      _scope = nextScope;
      int candidate;
      do {
        candidate =
            (_scopeIds.nextInt(1 << 26) << 26) | _scopeIds.nextInt(1 << 26);
      } while (candidate == 0 || candidate == _generation);
      _generation = candidate;
    }
    final quiet = globalQuiet?.available == true ? globalQuiet!.value : null;
    final quietReady = quiet != null && !quiet.awaitingInitialEvaluation;
    final quietActive = quietReady && quiet.active;
    final quietUntil = quietActive ? quiet.untilUtc : null;
    final quietCopy = GlobalQuietCopy(p.locale);
    _snapshot.value = TraySurfaceSnapshot(
      quietAvailable: quietReady,
      quietActive: quietActive,
      quietUntil: quietUntil,
      quietTooltip: quietActive
          ? [
              quietCopy.text('active'),
              if (quietUntil != null) quietDeadline(quietCopy, quietUntil),
            ].join(' · ')
          : null,
      scope: _generation,
      revision: ++_projectionRevision,
      state: TrayQuickPanelState(
        runtime: TrayRuntimeState.running,
        scene: scene == null
            ? c.overlay.fallbackReasonKey?.startsWith('overlay.source.') != true
                  ? null
                  : AppStrings.resolve(p.locale)
                        .text(c.overlay.fallbackReasonKey!)
            : scene.label ?? AppStrings.resolve(p.locale).text(scene.labelKey),
        overlay: workspace != null
            ? workspace.runtime.graphicsUnsupported
                  ? TrayOverlayState.graphicsUnsupported
                  : !workspace.available || !workspace.runtime.available
                  ? TrayOverlayState.unavailable
                  : workspace.runtime.enabled
                  ? TrayOverlayState.enabled
                  : workspace.runtime.windowState == 'opening'
                  ? TrayOverlayState.opening
                  : TrayOverlayState.disabled
            : o.settings == null
            ? TrayOverlayState.unavailable
            : o.settings!.enabled
            ? TrayOverlayState.enabled
            : TrayOverlayState.disabled,
        person: _person(c, p.locale.languageCode, p.locale.countryCode),
        now: _nowItem(AppStrings.resolve(p.locale)),
      ),
      presence: manual?.snapshot.confirmedMode,
      connectionMode: manual?.connectionMode?.busy == true
          ? ConnectionModeState.switching
          : manual?.connectionMode?.snapshot.state ??
                ConnectionModeState.unsupported,
      // The auxiliary tray's v1 projection admits only completed offline mode.
      // Pending compatibility recovery remains on the original primary route.
      canChangePresence: manual?.canChange ?? false,
      canToggleOverlay: workspace != null
          ? workspace.available &&
                workspace.runtime.available &&
                !workspace.runtime.graphicsUnsupported &&
                !workspace.busy
          : o.canEdit,
      locale: p.locale.toLanguageTag(),
      dark: p.appearanceMode == AppearanceMode.dark,
      reduceMotion: p.motionPreference == MotionPreference.reduce,
      performanceMode: p.performanceMode,
      styleId: p.designStyleId,
      interactionStyle: p.interactionStyle.name,
      automaticKey: c.displayPresenceKey,
      holidayId: menuHolidayId(enabled: p.holidayAppearance, now: _now()),
      // Read after `state`, whose "now" row may have just changed it.
      nowSerial: _nowSerial,
      trayDot: trayDotForPresence(manual),
      trayLeftClick: p.trayLeftClick,
    );
  }

  TrayPerson? _person(
    ShellChromeProjection c,
    String language,
    String? country,
  ) {
    final name = c.accountLabel.trim();
    if (!c.accountSignedIn || c.accountIdentityUnconfirmed || name.isEmpty) {
      return null;
    }
    final key = presence?.source.controller.selfKey;
    return TrayPerson(
      name: trayBoundedLabel(name),
      presenceKey: key,
      avatar: trayAvatarForSnapshot(c.accountAvatarImageData),
      location: key == 'presence.inGame' ? _location(language, country) : null,
    );
  }

  // R2 P1-1: the Host only publishes a location that is eligible to
  // synchronize (CanSynchronize) on a connected server. The local game log
  // projection does not carry that eligibility, so the tray shows no location
  // in this step; pass the real flag here once the projection exposes it.
  String? _location(String language, String? country) => trayOwnLocation(
    canSynchronize: false,
    game: gameLog?.value,
    saved: localPrivacy?.savedSettings,
    publicationEnabled: localPrivacy?.savedPublicationEnabled ?? false,
    language: language,
    country: country,
  );

  TrayNowItem? _nowItem(AppStrings strings) {
    _nowExpiry?.cancel();
    _nowExpiry = null;
    final now = _now();
    final pick = trayNowPick(
      rally: rally?.current,
      room: rooms?.currentRoom,
      now: now,
      strings: strings,
    );
    _nowRoute = pick?.route;
    final identity = (_generation, pick?.identity);
    if (identity != _nowIdentity) {
      _nowIdentity = identity;
      _nowSerial++;
    }
    // A rally ends without a notification: re-project at its expiry.
    if (pick?.expiresAt case final expiresAt?) {
      _nowExpiry = Timer(expiresAt.difference(now), _changed);
    }
    return pick?.item;
  }

  void dispose() {
    _disposed = true;
    _holidayClock.dispose();
    _nowExpiry?.cancel();
    _releaseWatch();
    for (final item in _listeners) {
      item.removeListener(_changed);
    }
    _coordinator.dispose();
    _snapshot.dispose();
  }
}

/// 0.7.4 TODO 24 step 2 (R1): the tray icon dot shows only a current,
/// confirmed own status, and confirmed invisibility always wins over live
/// observations, so the dot can never reveal that the user is invisible.
/// - offline connection mode: offline;
/// - a mode that does not allow online traffic, a switch or recovery in
///   progress, or a pending change: no dot;
/// - visibility not confirmed: no dot;
/// - confirmed invisible: offline, whatever the live status says;
/// - no current realtime authority: no dot (a retained mode may be stale);
/// - otherwise the live status.
@visibleForTesting
String? trayDotForPresence(ManualPresenceController? manual) {
  if (manual == null) return null;
  if (manual.isOffline) return 'offline';
  final mode = manual.connectionMode;
  if (manual.busy ||
      mode != null &&
          (!mode.allowsOnlineTraffic ||
              mode.busy ||
              mode.snapshot.needsOnlineRecovery)) {
    return null;
  }
  final snapshot = manual.snapshot;
  switch (snapshot.confirmedMode) {
    case null:
      return null;
    case PresenceVisibility.invisible:
      return 'offline';
    case PresenceVisibility.online || PresenceVisibility.inGame:
      break;
  }
  if (!snapshot.hasRealtimeAuthority) return null;
  return trayDotFor(manual.selfKey);
}

/// Key mapping used by [trayDotForPresence] after its checks.
@visibleForTesting
String? trayDotFor(String? selfKey) => switch (selfKey) {
  'presence.inGame' => 'inGame',
  'presence.online' => 'online',
  'presence.invisible' ||
  'presence.manualOffline' ||
  'presence.offline' => 'offline',
  _ => null,
};

/// Sender side of the avatar rule: anything the tray would reject (not an
/// inline PNG/JPEG, or over 128 KiB decoded) is left out, so the rest of the
/// snapshot still goes through and the tray shows the initial.
@visibleForTesting
String? trayAvatarForSnapshot(String? raw) {
  final value = raw?.trim();
  return value == null ||
          value.isEmpty ||
          !TraySurfaceSnapshot.avatarAllowed(value)
      ? null
      : value;
}

/// The tray snapshot rejects labels over 256 characters.
String trayBoundedLabel(String value) =>
    value.length <= 256 ? value : '${value.substring(0, 255)}…';

/// The fields the saved local privacy settings can actually publish, mirroring
/// the Host's PrivacyPublicationPayload: the legacy fleet fields only while no
/// organisation scopes exist and someone can view them, room fields only while
/// room members can view, plus each organisation scope's potential fields
/// (its audience, or member overrides). The official fleet grant is not
/// counted, so the tray can only show less, never more.
@visibleForTesting
int trayEffectiveSharedFields(LocalPrivacySettings saved) {
  if (!saved.publicationEnabled) return 0;
  const communitySupported = 15;
  var fields =
      saved.communities == null &&
          (saved.fleetAllMembersCanView || saved.fleetAdministratorsCanView)
      ? saved.fleetFields
      : 0;
  if (saved.roomAllMembersCanView) fields |= saved.roomFields;
  for (final scope in saved.communities ?? const <CommunitySharingScope>[]) {
    final audience = scope.allMembersCanView || scope.administratorsCanView
        ? communitySupported
        : (scope.memberOverrides ?? const []).fold(
            0,
            (result, row) => result | row.fields,
          );
    fields |= scope.fields & communitySupported & audience;
  }
  return fields;
}

/// Most conservative location rule (调度 11-22): a confirmed location from an
/// active game session, and only while the saved organisation or room sharing
/// actually publishes location. Friend sharing is not counted.
@visibleForTesting
String? trayOwnLocation({
  required bool canSynchronize,
  required GameLogView? game,
  required LocalPrivacySettings? saved,
  required bool publicationEnabled,
  required String language,
  String? country,
}) {
  if (game == null ||
      saved == null ||
      !publicationEnabled ||
      trayEffectiveSharedFields(saved) & LocalPrivacySettings.location == 0 ||
      !game.visible ||
      game.match != 'match' ||
      game.state != 'identified' ||
      game.sessionState != 'ready' ||
      game.serverState != 'connected' ||
      !canSynchronize ||
      game.locationState != 'confirmed') {
    return null;
  }
  final name = game.locationDisplayName(language, country)?.trim();
  return name == null || name.isEmpty ? null : trayBoundedLabel(name);
}

/// Picks the tray's "now" row by [trayNowOrder]. Text only crosses to the
/// tray; the route stays in the main isolate for the open action.
@visibleForTesting
({TrayNowItem item, String route, DateTime? expiresAt, Object identity})?
trayNowPick({
  required OfficialFleetRally? rally,
  required PartyRoom? room,
  required DateTime now,
  required AppStrings strings,
  List<TrayNowSource> order = trayNowOrder,
}) {
  for (final source in order) {
    switch (source) {
      case TrayNowSource.rally:
        if (rally == null || !rally.activeAt(now)) continue;
        return (
          item: TrayNowItem(
            title: trayBoundedLabel(rally.text),
            detail: trayBoundedLabel(
              '${strings.text('home.today.rally')} · '
              '${rally.starterName ?? strings.text('navigation.officialFleet')}',
            ),
          ),
          route: '/fleet',
          expiresAt: rally.expiresAt,
          identity: ('rally', rally.rallyId),
        );
      case TrayNowSource.room:
        if (room == null) continue;
        return (
          item: TrayNowItem(
            title: trayBoundedLabel(room.title),
            detail: trayBoundedLabel(
              strings
                  .text(
                    room.viewerIsHost
                        ? 'home.today.roomHost'
                        : 'home.today.roomMember',
                  )
                  .replaceAll('{members}', '${room.members.length}')
                  .replaceAll('{capacity}', '${room.capacity}'),
            ),
          ),
          route: '/rooms',
          expiresAt: null,
          identity: ('room', room.id),
        );
    }
  }
  return null;
}

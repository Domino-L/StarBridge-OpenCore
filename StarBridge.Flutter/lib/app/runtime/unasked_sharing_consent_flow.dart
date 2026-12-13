import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../features/settings/local_privacy_controller.dart';
import '../../features/settings/local_privacy_settings.dart';
import '../localization/app_strings.dart';
import 'startup_prompt_queue.dart';

/// D563 (12-03, user): an account the Host says was never asked about status
/// sharing (consent null, not a fresh install that gets the first-use dialog)
/// is switched on with the same save + apply path as that dialog, then told
/// once. A refusal or a saved "off" is never touched; the Host keeps a pause
/// and invisible still shows offline.
final class UnaskedSharingConsentFlow {
  UnaskedSharingConsentFlow({
    required this.privacy,
    required this.queue,
    required this.ready,
    required this.onAdjust,
    required this.session,
  });

  final LocalPrivacyController privacy;
  final StartupPromptQueue queue;

  /// Signed in, account idle and no blocking first-use prompt.
  final bool Function() ready;
  final VoidCallback onAdjust;

  /// The signed-in account session (null when signed out). One attempt per
  /// session: settings refreshes inside it never retry a failed grant.
  final Object? Function() session;
  final _noticeKey = Object();
  bool _disposed = false, _running = false;
  Object? _attemptedSession, _noticeSession, _routeSession;
  StarBridgeDialogRoute<bool>? _route;

  static bool eligible(LocalPrivacyController privacy) =>
      privacy.publicationSupported &&
      privacy.status == LocalPrivacyStatus.ready &&
      privacy.publicationView.firstUseRequired == false &&
      privacy.publicationView.consentUnasked == true &&
      !const {
        'withdrawn',
        'withdrawalPending',
      }.contains(privacy.publicationView.state) &&
      (!privacy.hasSaved || privacy.savedPublicationEnabled);

  void wake() {
    if (_disposed) return;
    final key = session();
    // Another account (or signed out): drop a queued notice and close a shown one.
    if (_noticeSession != null && _noticeSession != key) {
      _noticeSession = null;
      queue.cancel(_noticeKey);
    }
    if (_routeSession != null && _routeSession != key) _dismiss();
    if (_running ||
        !ready() ||
        !eligible(privacy) ||
        !privacy.canEdit ||
        privacy.dirty ||
        privacy.saving ||
        privacy.publicationBusy) {
      return;
    }
    // One attempt per sign-in session; a failure waits for the next sign-in.
    if (key == null || _attemptedSession == key) return;
    _attemptedSession = key;
    unawaited(_grant(key));
  }

  Future<void> _grant(Object key) async {
    _running = true;
    bool current() => !_disposed && session() == key && ready();
    try {
      if (!privacy.hasSaved) {
        // Ask the Host first: a paused or invisible account gets nothing
        // written, not even the starting choice.
        final probe = await privacy.applyPublication(unasked: true);
        if (!current() ||
            probe == null ||
            probe.grantBlocked == true ||
            probe.state == 'failed' ||
            privacy.hasSaved) {
          return;
        }
        // Same starting choice as the first-use dialog before organizations
        // are known: no fleet fields, room fields limited to the base four.
        final defaults = LocalPrivacySettings.editorDefaults;
        privacy.edit(
          privacy.bindCommunityChoices(
            defaults.copyWith(
              fleetFields: 0,
              roomFields: defaults.roomFields & 15,
            ),
          ),
        );
        if (!privacy.canSave || !await privacy.save(refreshStatus: false)) {
          return;
        }
      }
      if (!current()) return;
      final reply = await privacy.applyPublication(unasked: true);
      // Told only when this apply itself turned consent on. Another writer
      // (a refusal, the main fleet dialog) or a lost reply never shows it.
      if (!current() || reply?.consentGranted != true) return;
      _noticeSession = key;
      queue.enqueue(
        _noticeKey,
        priority: 120,
        eligible: () =>
            !_disposed &&
            _noticeSession == session() &&
            _route == null &&
            ready(),
        show: _show,
      );
    } finally {
      _running = false;
    }
  }

  Future<void> _show() async {
    final navigator = queue.navigator;
    final key = _noticeSession;
    if (navigator == null || key == null) return;
    _noticeSession = null;
    final route = StarBridgeDialogRoute<bool>(
      data: resolveStarBridgeInteraction(navigator.context),
      barrierLabel: MaterialLocalizations.of(navigator.context)
          .modalBarrierDismissLabel,
      builder: (context) {
        final s = AppStrings.of(context);
        return StarBridgeAlertDialog(
          key: const Key('sharing-auto-enabled-notice'),
          scrollable: true,
          title: s.text('settings.privacy.autoEnabled.title'),
          message: s.text('settings.privacy.autoEnabled.body'),
          actions: [
            StarBridgeDialogAction.close(
              controlKey: const Key('sharing-auto-enabled-close'),
              label: s.text('settings.privacy.defaultsNotice.close'),
            ),
            StarBridgeDialogAction.close(
              controlKey: const Key('sharing-auto-enabled-settings'),
              kind: StarBridgeActionKind.primary,
              label: s.text('settings.privacy.defaultsNotice.settings'),
              result: true,
            ),
          ],
        );
      },
    );
    _route = route;
    _routeSession = key;
    try {
      final adjust = await navigator.push(route);
      if (adjust == true && !_disposed && session() == key) onAdjust();
    } finally {
      if (identical(_route, route)) {
        _route = null;
        _routeSession = null;
      }
    }
  }

  void _dismiss() {
    final route = _route;
    _routeSession = null;
    if (route == null) return;
    _route = null;
    void remove() {
      if (route.isActive) route.navigator?.removeRoute(route);
    }

    // Outside a frame remove it now; inside a build wait for the frame end.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      remove();
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) => remove());
    }
  }

  void dispose() {
    _disposed = true;
    queue.cancel(_noticeKey);
    _dismiss();
  }
}

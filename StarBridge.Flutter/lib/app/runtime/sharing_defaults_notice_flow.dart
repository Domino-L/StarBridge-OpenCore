import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../features/settings/help_support_action.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../localization/app_strings.dart';
import 'startup_prompt_queue.dart';

final class SharingDefaultsNoticeFlow {
  SharingDefaultsNoticeFlow({
    required this.session,
    required this.queue,
    required this.ready,
    required this.onAdjust,
  }) {
    _events = session.events.listen((event) {
      if (event.name != 'privacy.sharingDefaultsChanged' ||
          event.sessionGeneration != _generation) {
        return;
      }
      _checked = false;
      wake(_generation);
    });
  }

  final BridgeClientSession session;
  final StartupPromptQueue queue;
  final bool Function() ready;
  final VoidCallback onAdjust;
  final _key = Object();
  int? _generation;
  bool _disposed = false;
  bool _checked = false;
  bool _shownBase = false, _shownHangar = false;
  int? _reading;
  late final StreamSubscription<BridgeEnvelope> _events;
  StarBridgeDialogRoute<bool>? _route;

  void wake(int? generation) {
    if (_disposed) return;
    if (_generation != generation) {
      _generation = generation;
      _checked = false;
      _shownBase = false;
      _shownHangar = false;
      queue.cancel(_key);
      _dismiss();
    }
    if (generation == null ||
        _checked ||
        _reading == generation ||
        _route != null ||
        !ready()) {
      return;
    }
    _checked = true;
    _reading = generation;
    unawaited(_read(generation));
  }

  Future<void> _read(int generation) async {
    try {
      final account = await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      final owner = account.accountContext;
      if (owner == null ||
          account.sessionGeneration != generation ||
          !_current(generation)) {
        return;
      }
      final response = await session.request(
        'privacy.readSharingDefaultsNotice',
        payload: const {'schemaVersion': 1},
        accountContext: owner,
      );
      if (!_current(generation)) return;
      final payload = response.payload;
      final friend = payload['friend'], events = payload['events'];
      final hangar = payload['hangar'] == true && !_shownHangar;
      // Older Hosts send no scope: keep the combined sentence.
      final hangarKey = switch (payload['hangarScope']) {
        'community' => 'settings.privacy.defaultsNotice.hangarCommunity',
        'official' => 'settings.privacy.defaultsNotice.hangarOfficial',
        _ => 'settings.privacy.defaultsNotice.hangar',
      };
      if (payload['schemaVersion'] != 1 ||
          friend is! bool ||
          events is! bool ||
          ((!friend && !events || _shownBase) && !hangar)) {
        queue.cancel(_key);
        return;
      }
      queue.enqueue(
        _key,
        priority: 130,
        eligible: () =>
            _current(generation) &&
            _checked &&
            _reading != generation &&
            ready(),
        show: () => _show(
          generation,
          owner,
          friend: friend && !_shownBase,
          events: events && !_shownBase,
          hangar: hangar,
          hangarKey: hangarKey,
        ),
      );
    } catch (_) {
      // A new account session can check the durable receipt again.
    } finally {
      if (_reading == generation) _reading = null;
      if (_current(generation) && !_checked) wake(generation);
    }
  }

  bool _current(int generation) =>
      !_disposed &&
      _generation == generation &&
      session.activeGeneration == generation;

  Future<void> _show(
    int generation,
    BridgeAccountContext owner, {
    required bool friend,
    required bool events,
    required bool hangar,
    required String hangarKey,
  }) async {
    final nav = queue.navigator;
    if (nav == null || !_current(generation)) return;
    final route = StarBridgeDialogRoute<bool>(
      data: resolveStarBridgeInteraction(nav.context),
      barrierLabel: MaterialLocalizations.of(nav.context)
          .modalBarrierDismissLabel,
      builder: (context) {
        final s = AppStrings.of(context);
        return AlertDialog(
          scrollable: true,
          title: Text(s.text('settings.privacy.defaultsNotice.title')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (friend)
                Text(s.text('settings.privacy.defaultsNotice.friend')),
              if (events)
                Text(s.text('settings.privacy.defaultsNotice.events')),
              if (friend || events) ...[
                const SizedBox(height: 12),
                Text(s.text('settings.privacy.defaultsNotice.consent')),
              ],
              if (hangar) Text(s.text(hangarKey)),
            ],
          ),
          actions: [
            HelpSupportAction(
              controlKey: const Key('sharing-defaults-notice-close'),
              onActivate: (source) =>
                  dismissStarBridgeDialog(context, source: source),
              child: Text(s.text('settings.privacy.defaultsNotice.close')),
            ),
            HelpSupportAction(
              controlKey: const Key('sharing-defaults-notice-settings'),
              kind: StarBridgeActionKind.primary,
              onActivate: (source) => dismissStarBridgeDialog<bool>(
                context,
                source: source,
                result: true,
              ),
              child: Text(s.text('settings.privacy.defaultsNotice.settings')),
            ),
          ],
        );
      },
    );
    _route = route;
    final result = nav.push(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current(generation) && route.isCurrent) {
        _shownBase = _shownBase || friend || events;
        _shownHangar = _shownHangar || hangar;
        unawaited(_markSeen(owner, base: friend || events, hangar: hangar));
      }
    });
    try {
      if (await result == true && _current(generation)) onAdjust();
    } finally {
      if (identical(_route, route)) _route = null;
      if (_current(generation) && !_checked) wake(generation);
    }
  }

  Future<void> _markSeen(
    BridgeAccountContext owner, {
    required bool base,
    required bool hangar,
  }) async {
    try {
      await session.request(
        'privacy.markSharingDefaultsNoticeSeen',
        payload: {
          'schemaVersion': 1,
          if (hangar) 'hangarSeen': true,
          if (!base) 'baseSeen': false,
        },
        accountContext: owner,
      );
    } catch (_) {
      // Keep the notice eligible on a future sign-in if the Host could not save.
    }
  }

  void _dismiss() {
    final route = _route;
    _route = null;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void dispose() {
    _disposed = true;
    unawaited(_events.cancel());
    queue.cancel(_key);
    _dismiss();
  }
}

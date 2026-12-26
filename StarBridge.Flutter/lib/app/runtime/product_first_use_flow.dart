import 'dart:async';

import 'package:flutter/material.dart';

import '../composition/app_composition.dart';
import '../../features/onboarding/bridge_onboarding_adapter.dart';
import '../../features/onboarding/onboarding_entry.dart';
import '../shell/widgets/first_use_window_bar.dart';
import 'first_use_onboarding_flow.dart';
import 'startup_prompt_queue.dart';

/// One primary-window route over the already connected composition. Existing
/// account and setup persistence remain with their existing owners.
final class ProductFirstUseFlow {
  ProductFirstUseFlow({
    required this.composition,
    required this.queue,
    required this.ready,
    required this.current,
    this.onOwnsDeviceChoices,
  }) {
    final session = composition.firstUseSession;
    if (session == null ||
        !session.hostCapabilities.contains(
          BridgeOnboardingAdapter.capability,
        )) {
      onOwnsDeviceChoices?.call(false);
      return;
    }
    onOwnsDeviceChoices?.call(true);
    _port = BridgeOnboardingAdapter(
      session,
      onGenerationAdvanced: _refreshOwners,
    );
    _flow = FirstUseOnboardingFlow(
      port: _port!,
      queue: queue,
      ready: () =>
          _current && ready() && queue.navigator?.mounted == true && !_opening,
      isCurrent: () => _current,
      show: () async {
        final context = queue.navigator?.context;
        if (context != null) await open(context);
      },
    );
    _events = session.events
        .where(
          (event) =>
              event.name == 'account.changed' ||
              event.name == 'bootstrap.invalidated' ||
              event.name == 'onboarding.changed',
        )
        .listen((_) => wake());
  }
  final AppComposition composition;
  final StartupPromptQueue queue;
  final bool Function() ready, current;

  /// Holds startup and close choices until the first-use guide decision or exit.
  final ValueChanged<bool>? onOwnsDeviceChoices;
  final manualEntryAvailable = ValueNotifier(false);
  BridgeOnboardingAdapter? _port;
  FirstUseOnboardingFlow? _flow;
  Future<void>? _checking;
  bool _checkAgain = false;
  StreamSubscription<Object?>? _events;
  bool _disposed = false, _opening = false;
  bool get _current => !_disposed && current();
  bool get supported => _current && _port != null;
  bool get blocksOptionalPrompts =>
      _opening || (_flow?.blocksOptionalPrompts ?? false);
  void wake() {
    if (_current) {
      if (!_opening) {
        if (_checking != null) {
          _checkAgain = true;
        } else {
          unawaited(_checking = _check());
        }
      }
      queue.wake();
    }
  }

  Future<void> _check() async {
    try {
      if (_current && !_opening) {
        await _flow?.check();
        if (_current && !_opening) {
          manualEntryAvailable.value = _flow?.lastEligible == true;
        }
      }
    } finally {
      if (!_current || _flow?.lastEligible != true) {
        onOwnsDeviceChoices?.call(false);
      }
      _checking = null;
      if (_checkAgain && _current) {
        _checkAgain = false;
        wake();
      }
    }
  }

  Future<void> _refreshOwners() async {
    if (!_current) return;
    await composition.account.refresh();
    if (!_current) return;
    await composition.manualPresence?.connectionMode.refresh();
    if (_current) await composition.manualPresence?.refresh();
  }

  Future<void> open(BuildContext context) async {
    if (!supported || _opening || !context.mounted) return;
    _opening = true;
    var opened = false;
    try {
      await openFirstUseSetup(
        context,
        _port!,
        telemetry: composition.gameTelemetry.port,
        isCurrent: () => supported,
        registerWindowClose: queue.firstUseClose.register,
        windowBar: (header) => FirstUseWindowBar(
          windowChrome: composition.windowChrome,
          child: header,
        ),
        onOpening: () {
          opened = true;
          manualEntryAvailable.value = false;
          _flow?.consumeManualEntry();
        },
        setupSignIn: () async {
          final account = composition.account;
          await account.beginLogin();
          final projection = account.projection.value;
          return projection.isSignedIn
              ? null
              : projection.failure?.code ?? 'firstUse.sign_in_not_confirmed';
        },
      );
    } finally {
      _opening = false;
      onOwnsDeviceChoices?.call(false);
      if (_current) {
        if (opened) {
          await _refreshOwners();
        } else {
          manualEntryAvailable.value = false;
        }
        wake();
      }
    }
  }

  void dispose() {
    _disposed = true;
    onOwnsDeviceChoices?.call(false);
    unawaited(_events?.cancel());
    _flow?.dispose();
    manualEntryAvailable.dispose();
  }
}

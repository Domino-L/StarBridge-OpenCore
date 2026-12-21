import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/settings/application_update_dialog.dart';
import '../../features/settings/application_update_status.dart';
import '../../features/settings/service_version_notice.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// A dismissed announcement stays away until the client is started again, even
/// when the shell rebuilds this surface.
bool _dismissedThisRun = false;

/// Main shell only. Overlay, tray and secondary windows never instantiate this.
class ServiceVersionNoticeSurface extends StatefulWidget {
  const ServiceVersionNoticeSurface({required this.session, super.key});
  final BridgeClientSession? session;

  @override
  State<ServiceVersionNoticeSurface> createState() =>
      _ServiceVersionNoticeSurfaceState();
}

class _ServiceVersionNoticeSurfaceState
    extends State<ServiceVersionNoticeSurface> {
  StreamSubscription<dynamic>? _events;
  Timer? _timer;
  Map<String, dynamic> _state = const {};
  bool _busy = false, _reading = false;
  BridgeRequestOperation? _readOperation;
  DateTime? _retryAfter;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(ServiceVersionNoticeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      unawaited(_events?.cancel());
      _timer?.cancel();
      unawaited(_readOperation?.cancel());
      _state = const {};
      _bind();
    }
  }

  void _bind() {
    final session = widget.session;
    if (session == null) return;
    _events = session.events.listen((event) {
      if (widget.session == session &&
          event.name == 'applicationUpdates.autoChanged' &&
          event.accountContext == null &&
          event.sessionGeneration == session.activeGeneration) {
        _apply(event.payload);
      }
    });
    unawaited(_read());
    // Only a visible notice needs its button state refreshed; changes of the
    // notice itself arrive as events.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_state['currentVersionBlocked'] == true ||
          _state['endOfServiceAt'] != null) {
        unawaited(_read());
      }
    });
  }

  void _apply(Map<String, dynamic> state) {
    if (!mounted ||
        state['schemaVersion'] != 1 ||
        state['currentVersionBlocked'] is! bool ||
        (state['endOfServiceAt'] != null &&
            state['endOfServiceAt'] is! String) ||
        (state['updateUnavailableReason'] != null &&
            state['updateUnavailableReason'] is! String)) {
      return;
    }
    final session = widget.session;
    if (session != null) {
      ApplicationUpdateAvailability.forSession(session).automatic(state);
    }
    setState(() => _state = Map.of(state));
  }

  Future<void> _read() async {
    final session = widget.session;
    if (_reading ||
        session == null ||
        !session.hostCapabilities.contains('applicationUpdates.autoState')) {
      return;
    }
    _reading = true;
    final generation = session.activeGeneration;
    final beforeRead = _state;
    try {
      final operation = _readOperation = session.beginRequest(
        'applicationUpdates.autoState',
        payload: const {'schemaVersion': 1},
      );
      final reply = await operation.future;
      // A newer scheduler event may already have started a download.
      if (mounted &&
          identical(_state, beforeRead) &&
          widget.session == session &&
          session.activeGeneration == generation) {
        _apply(reply.payload);
      }
    } on Object {
      /* Keep the last trusted service status on transient bridge loss. */
    } finally {
      _reading = false;
      _readOperation = null;
      // A replacement session may have tried to read while this one was pending.
      if (mounted && widget.session != session) {
        unawaited(_read());
      }
    }
  }

  Future<void> _update() async {
    if (_busy) return;
    final session = widget.session;
    setState(() => _busy = true);
    try {
      await showApplicationUpdateDialog(
        context,
        session,
        isCurrent: () => mounted && widget.session == session,
        onUnavailable: () {
          if (mounted) {
            setState(
              () =>
                  _retryAfter = DateTime.now().add(const Duration(minutes: 1)),
            );
          }
        },
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        unawaited(_read());
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_events?.cancel());
    unawaited(_readOperation?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final installable =
        session != null &&
        [
          'applicationUpdates.check',
          'applicationUpdates.prepare',
          'applicationUpdates.handoff',
        ].every(session.hostCapabilities.contains);
    return ServiceVersionNotice(
      currentVersionBlocked: _state['currentVersionBlocked'] == true,
      endOfServiceAt: DateTime.tryParse(
        _state['endOfServiceAt'] as String? ?? '',
      ),
      now: DateTime.now().toUtc(),
      unavailableReason: _busy
          ? 'busy'
          : _retryAfter?.isAfter(DateTime.now()) == true
          ? 'update-failed'
          : _state['updateUnavailableReason'] as String?,
      onUpdate: installable ? () => unawaited(_update()) : null,
      initiallyDismissed: _dismissedThisRun,
      onDismissed: () => _dismissedThisRun = true,
    );
  }
}

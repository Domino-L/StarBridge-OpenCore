import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/settings/automatic_update_port.dart';
import '../../features/settings/help_support_port.dart';
import '../../features/settings/updated_summary_dialog.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'startup_prompt_queue.dart';

/// After a silent update, queues the release summary once. The Host keeps the
/// notice until it has actually been on screen.
final class UpdatedSummaryFlow {
  UpdatedSummaryFlow({
    required this.session,
    required this.queue,
    required this.ready,
    this.canPresent,
    AutomaticUpdatePort? updates,
    HelpSupportPort? history,
  }) : _updates = updates ?? BridgeAutomaticUpdates(session),
       _history = history ?? BridgeHelpSupport(session);

  final BridgeClientSession session;
  final StartupPromptQueue queue;
  final bool Function() ready;
  final bool Function()? canPresent;
  final AutomaticUpdatePort _updates;
  final HelpSupportPort _history;
  final _key = Object();
  bool _disposed = false, _reading = false, _done = false;
  int _attempts = 0;
  VoidCallback? _dismiss;

  void wake() {
    if (_disposed ||
        _reading ||
        _done ||
        !ready() ||
        !session.hostCapabilities.contains(
          'applicationUpdates.silentNotice.read',
        )) {
      return;
    }
    unawaited(_read());
  }

  Future<void> _read() async {
    _reading = true;
    final generation = session.activeGeneration;
    bool current() => !_disposed && session.activeGeneration == generation;
    try {
      final notice = await _updates.readNotice();
      if (!current()) return;
      if (notice == null || notice.kind != 'updated') {
        _done = true;
        return;
      }
      final entry = await _entry(notice.toVersion);
      if (!current()) return;
      _done = true;
      queue.enqueue(
        _key,
        priority: 155,
        eligible: () => current() && ready() && canPresent?.call() != false,
        show: () async {
          final context = queue.navigator?.context;
          if (context == null || !current()) return;
          final route = DialogRoute<void>(
            context: context,
            builder: (_) => UpdatedSummaryDialog(
              version: notice.toVersion,
              entry: entry,
              history: _history,
            ),
          );
          _dismiss = () {
            if (route.isActive) route.navigator?.removeRoute(route);
          };
          final closed = queue.navigator!.push(route);
          unawaited(_markSeen(notice.id));
          await closed;
          _dismiss = null;
        },
      );
    } catch (_) {
      // An older or busy Host: try again on a later wake, a few times only.
      if (++_attempts >= 3) _done = true;
    } finally {
      _reading = false;
    }
  }

  /// The release history ships with the client, so the new version is in it.
  Future<Map<dynamic, dynamic>?> _entry(String version) async {
    try {
      final entries = (await _history.read('helpSupport.history'))['entries'];
      if (entries is! List) return null;
      for (final entry in entries) {
        if (entry is Map && entry['version'] == version) return entry;
      }
    } catch (_) {
      /* The popup still says which version is now installed. */
    }
    return null;
  }

  Future<void> _markSeen(String id) async {
    try {
      await _updates.markSeen(id);
    } catch (_) {
      /* Shown again on the next start. */
    }
  }

  void dispose() {
    _disposed = true;
    queue.cancel(_key);
    final dismiss = _dismiss;
    WidgetsBinding.instance.addPostFrameCallback((_) => dismiss?.call());
    if (dismiss != null) WidgetsBinding.instance.ensureVisualUpdate();
  }
}

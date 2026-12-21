import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../features/local_records/local_records_port.dart';
import '../localization/app_strings.dart';
import 'startup_prompt_queue.dart';

/// The Host owns the durable receipt. The queue owns modal presentation.
final class LocalRecordsNoticeFlow {
  LocalRecordsNoticeFlow({
    required this.port,
    required this.account,
    required this.eligible,
    required this.ready,
    required this.queue,
    required this.onAdjust,
  }) {
    account.addListener(wake);
    _changes = port.ownerChanges.listen((_) => wake());
  }

  final LocalRecordsPort port;
  final Listenable account;
  final bool Function() eligible;
  final bool Function() ready;
  final StartupPromptQueue queue;
  final VoidCallback onAdjust;
  final _key = Object();
  final _shown = <int>{};
  late final StreamSubscription<void> _changes;
  int? _generation;
  bool _checked = false;
  bool _disposed = false;
  Timer? _receiptRetry;
  StarBridgeDialogRoute<bool>? _route;

  void wake() {
    if (_disposed) return;
    final generation = eligible() && port.supported ? port.generation : null;
    if (_generation != generation) {
      _receiptRetry?.cancel();
      _generation = generation;
      _checked = false;
      queue.cancel(_key);
      _dismiss();
    }
    queue.wake();
    if (generation == null ||
        _checked ||
        !ready() ||
        _shown.contains(generation)) {
      return;
    }
    _checked = true;
    unawaited(_read(generation));
  }

  bool _current(int expected) =>
      !_disposed &&
      _generation == expected &&
      port.generation == expected &&
      port.supported &&
      eligible();

  Future<void> _read(int generation) async {
    try {
      final settings = await port.settings();
      if (!_current(generation) || !settings.noticePending) return;
      queue.enqueue(
        _key,
        priority: 135,
        eligible: () =>
            _current(generation) && ready() && !_shown.contains(generation),
        show: () => _show(generation),
      );
    } on Object {
      if (_current(generation)) _checked = false;
    }
  }

  Future<void> _show(int generation) async {
    final navigator = queue.navigator;
    if (navigator == null || !_current(generation)) return;
    final route = StarBridgeDialogRoute<bool>(
      data: resolveStarBridgeInteraction(navigator.context),
      barrierLabel: MaterialLocalizations.of(navigator.context)
          .modalBarrierDismissLabel,
      builder: (context) {
        final strings = AppStrings.of(context);
        String text(String key) => strings.text('localRecords.$key');
        return AlertDialog(
          key: const Key('local-records-upgrade-notice'),
          scrollable: true,
          title: Text(text('switch')),
          content: Text(text('notice')),
          actions: [
            StarBridgeActionButton(
              controlKey: const Key('local-records-notice-dismiss'),
              kind: StarBridgeActionKind.secondary,
              onActivate: (source) =>
                  dismissStarBridgeDialog<bool>(context, source: source),
              child: Text(text('noticeDismiss')),
            ),
            StarBridgeActionButton(
              controlKey: const Key('local-records-notice-settings'),
              kind: StarBridgeActionKind.primary,
              onActivate: (source) => dismissStarBridgeDialog<bool>(
                context,
                source: source,
                result: true,
              ),
              child: Text(text('settings')),
            ),
          ],
        );
      },
    );
    _route = route;
    final result = navigator.push(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current(generation) && route.isCurrent && _shown.add(generation)) {
        unawaited(_recordShown(generation));
      }
    });
    try {
      if (await result == true && _current(generation)) onAdjust();
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  Future<void> _recordShown(int generation, [int delaySeconds = 1]) async {
    try {
      await port.noticeShown(generation);
    } on Object {
      if (_current(generation)) {
        _receiptRetry = Timer(Duration(seconds: delaySeconds), () {
          if (_current(generation)) {
            unawaited(
              _recordShown(generation, (delaySeconds * 2).clamp(1, 30)),
            );
          }
        });
      }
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
    _receiptRetry?.cancel();
    account.removeListener(wake);
    unawaited(_changes.cancel());
    queue.cancel(_key);
    _dismiss();
  }
}

import 'dart:async';
import 'dart:convert';

import 'menu_window_preferences.dart';

final class MenuWindowPreferenceWrites {
  MenuWindowPreferenceWrites({
    required this.port,
    required this.disposed,
    required this.changes,
    required this.updateSettings,
    required this.onSaveFailed,
  });

  final MenuWindowPreferencesPort? port;
  final bool Function() disposed;
  final MenuWindowPreferences Function(
    MenuWindowPreferences,
    MenuWindowPreferences,
  )
  changes;
  final void Function(Map<String, Object?>) updateSettings;
  final void Function() onSaveFailed;

  MenuWindowPreferences? current;
  MenuWindowPreferences? _pending;
  bool _saving = false;
  Timer? _timer;
  Future<void>? work;

  void cancelTimer() => _timer?.cancel();

  void saveOnHide() {
    cancelTimer();
    if (!_saving) work = save();
  }

  void accept(
    Object? args, {
    required bool live,
    required bool recoveryPending,
    required int? generation,
  }) {
    if (live &&
        !recoveryPending &&
        args is Map &&
        args['opening'] == generation &&
        generation != null &&
        args['payload'] is String &&
        (args['payload'] as String).length <= 32768) {
      try {
        final proposed = MenuWindowPreferences.parse(
          jsonDecode(args['payload'] as String),
        );
        if (proposed != null && current != null) {
          final next = changes(current!, proposed);
          final previous = _pending ?? current!;
          if (previous.encode() == next.encode()) return;
          final immediate =
              jsonEncode(previous.settings) != jsonEncode(next.settings) ||
              jsonEncode(previous.layout['open']) !=
                  jsonEncode(next.layout['open']);
          _pending = next;
          updateSettings(next.settings);
          _timer?.cancel();
          if (immediate) {
            if (!_saving) work = save();
          } else {
            _timer = Timer(const Duration(milliseconds: 350), () {
              if (!_saving) work = save();
            });
          }
        }
      } on Object {
        /* Invalid UI-only document is ignored. */
      }
    }
  }

  Future<void> save() async {
    if (_saving || port == null || current == null) {
      return;
    }
    _saving = true;
    try {
      while (!disposed() && _pending != null) {
        final data = _pending!;
        _pending = null;
        final next = MenuWindowPreferences.parse({
          ...data.toMap(),
          'revision': current!.revision,
        });
        if (next == null) continue;
        current = await port!.save(next);
      }
    } on Object {
      _pending = null;
      // Do not overwrite an externally changed document on an automatic retry.
      current = null;
      onSaveFailed();
    } finally {
      _saving = false;
    }
  }

  Future<bool> flushForExit() async {
    if (disposed()) return true;
    cancelTimer();
    await work;
    await save();
    return port == null || current != null;
  }
}

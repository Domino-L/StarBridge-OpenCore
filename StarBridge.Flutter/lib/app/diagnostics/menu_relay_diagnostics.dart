import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../platform/storage/starbridge_data_root.dart';

/// Local relay lifecycle facts only: counts, booleans and safe tokens.
/// No names, ids, account context, payloads or capability lists are written.
/// Written in every build mode, including release.
abstract final class MenuRelayDiagnostics {
  static const _maxBytes = 256 * 1024;
  static const _maxPending = 64;
  static final _queue = _LineQueue();
  static final _safe = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  static String _clean(String value) => _safe.hasMatch(value) ? value : 'other';

  static String _value(Object value) => switch (value) {
    int() || bool() => '$value',
    String() => _clean(value),
    _ => 'other',
  };

  /// Production log: `Diagnostics/menu-relay.log` under the resolved data root.
  static void record(String event, Map<String, Object> fields) {
    try {
      final file = _defaultFile();
      if (file != null) writeTo(file, event, fields);
    } catch (_) {
      // Diagnostics never break the page.
    }
  }

  @visibleForTesting
  static void writeTo(File file, String event, Map<String, Object> fields) {
    try {
      final values = fields.entries
          .map((field) => '${_clean(field.key)}=${_value(field.value)}')
          .join(' ');
      final text =
          '${DateTime.now().toUtc().toIso8601String()} menu-relay '
          'event=${_clean(event)}${values.isEmpty ? '' : ' $values'}\n';
      _queue.add(file, text);
    } catch (_) {
      // Diagnostics never break the page.
    }
  }

  /// Waits for queued and in-flight writes before reading or deleting logs.
  @visibleForTesting
  static Future<void> flushForTest() async {
    await _queue.flush();
  }

  static File? _defaultFile() {
    final local = StarBridgeDataRoot.device.bootstrap;
    if (local == null ||
        local.isEmpty ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    final sep = Platform.pathSeparator;
    return StarBridgeDataRoot.device.resolveFile(
      File('$local${sep}Diagnostics${sep}menu-relay.log'),
    );
  }
}

/// Bounded, serial, off-thread line writer owned by [MenuRelayDiagnostics].
final class _LineQueue {
  final _pending = ListQueue<(File, String)>();
  Future<void>? _writer;

  void add(File file, String text) {
    _pending.addLast((file, text));
    if (_pending.length > MenuRelayDiagnostics._maxPending) {
      _pending.removeFirst();
    }
    // Defer all disk work, including the writer's first operation.
    _writer ??= Future<void>(_drain);
  }

  Future<void> _drain() async {
    try {
      while (_pending.isNotEmpty) {
        final (file, text) = _pending.removeFirst();
        try {
          await file.parent.create(recursive: true);
          final full =
              await file.exists() &&
              await file.length() > MenuRelayDiagnostics._maxBytes;
          await file.writeAsString(
            text,
            mode: full ? FileMode.write : FileMode.append,
          );
        } catch (_) {
          // A failed line must not prevent later lines from being written.
        }
      }
    } finally {
      _writer = null;
    }
  }

  Future<void> flush() async {
    for (var writer = _writer; writer != null; writer = _writer) {
      await writer;
    }
  }
}

/// Retains numeric comparison context in memory only, across logged events.
final class MenuRelayGenerationDiagnostics {
  int? _previousSession;

  Map<String, Object> fields(int state, int session) {
    final previous = _previousSession ?? session;
    _previousSession = session;
    return {
      'stateGen': _relation(state, session),
      'sessionGen': _relation(session, previous),
    };
  }

  // The first session has no predecessor and is reported as same.
  static String _relation(int value, int baseline) => value < baseline
      ? 'older'
      : value > baseline
      ? 'newer'
      : 'same';
}

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../platform/storage/starbridge_data_root.dart';

/// One local line per failed organization read in the menu overlay: error
/// code, stage, reason and elapsed milliseconds only. No account context, reply
/// content, organization name or id is ever written. Written in every build
/// mode (release included), so a player's report can be matched to a code.
abstract final class MenuCommunitiesDiagnostics {
  static const _maxBytes = 256 * 1024;
  static final _safe = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  static const _reasons = {
    'capability',
    'closed',
    'accountError',
    'accountUnavailable',
    'scopeChanged',
    'mode',
    'bridge',
    'host',
    'parse',
  };

  static String line(
    DateTime at,
    String code,
    String stage,
    Duration elapsed, [
    String reason = 'bridge',
  ]) =>
      '${at.toUtc().toIso8601String()} menu-communities '
      'code=${_clean(code)} stage=${_clean(stage)} '
      'reason=${_reasons.contains(reason) ? reason : 'bridge'} '
      'elapsedMs=${elapsed.inMilliseconds}';

  static String _clean(String value) => _safe.hasMatch(value) ? value : 'other';

  /// Production log: `Diagnostics/menu-communities.log` under the resolved data root.
  static void record(
    String code,
    String stage,
    Duration elapsed, [
    String reason = 'bridge',
  ]) {
    final file = _defaultFile();
    if (file != null) writeTo(file, code, stage, elapsed, reason);
  }

  @visibleForTesting
  static void writeTo(
    File file,
    String code,
    String stage,
    Duration elapsed, [
    String reason = 'bridge',
  ]) {
    try {
      file.parent.createSync(recursive: true);
      final text = '${line(DateTime.now(), code, stage, elapsed, reason)}\n';
      final full = file.existsSync() && file.lengthSync() > _maxBytes;
      file.writeAsStringSync(
        text,
        mode: full ? FileMode.write : FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Diagnostics never break the page.
    }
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
      File('$local${sep}Diagnostics${sep}menu-communities.log'),
    );
  }
}

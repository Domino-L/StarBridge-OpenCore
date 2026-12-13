import 'dart:io';

import '../../platform/storage/starbridge_data_root.dart';

/// Local release diagnostics using the same bounded file pattern as menu reads.
abstract final class OnlineReviewDiagnostics {
  static const _maxBytes = 64 * 1024;

  static void record(String action, String code) {
    final local = StarBridgeDataRoot.device.bootstrap;
    if (local == null ||
        local.isEmpty ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final sep = Platform.pathSeparator;
    final file = StarBridgeDataRoot.device.resolveFile(
      File('$local${sep}Diagnostics${sep}online-review.log'),
    );
    try {
      file.parent.createSync(recursive: true);
      final line =
          '${DateTime.now().toUtc().toIso8601String()} '
          'action=$action code=$code\n';
      final full =
          file.existsSync() && file.lengthSync() + line.length > _maxBytes;
      file.writeAsStringSync(
        line,
        mode: full ? FileMode.write : FileMode.append,
        flush: true,
      );
    } on Object {
      // A diagnostic write cannot change the review outcome.
    }
  }
}

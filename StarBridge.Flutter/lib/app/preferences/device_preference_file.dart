import 'dart:io';

import '../../platform/storage/starbridge_data_root.dart';

/// Small device-only values. Resolve the active data root on each operation.
final class DevicePreferenceFile {
  DevicePreferenceFile(this._source, {StarBridgeDataRoot? dataRoot})
    : _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  final File _source;
  final StarBridgeDataRoot _dataRoot;
  File get file => _dataRoot.resolveFile(_source);

  static File? source(String name) {
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return File('$root/$name');
  }

  Future<String?> read() async {
    final file = this.file;
    if (!await file.exists() || await file.length() > 32) return null;
    return file.readAsString();
  }

  Future<void> write(String value) async {
    final file = this.file;
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.$pid-${identityHashCode(this)}.tmp');
    try {
      await pending.writeAsString(value, flush: true);
      await pending.rename(file.path);
    } on FileSystemException {
      if (await pending.exists()) await pending.delete();
      rethrow;
    }
  }
}

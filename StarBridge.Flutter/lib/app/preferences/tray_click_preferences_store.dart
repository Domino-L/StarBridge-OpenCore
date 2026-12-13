import 'dart:io';

import '../../platform/storage/starbridge_data_root.dart';

import 'app_preferences.dart';

/// Device-only Flutter preference, independent of Host preference revisions.
final class TrayClickPreferencesStore {
  TrayClickPreferencesStore(File file, {StarBridgeDataRoot? dataRoot})
    : _source = file,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  final File _source;
  final StarBridgeDataRoot _dataRoot;
  File get file => _dataRoot.resolveFile(_source);

  static TrayClickPreferencesStore? forDevice() {
    final environment = Platform.environment;
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return TrayClickPreferencesStore(File('$root/ui-tray-left-click'));
  }

  Future<TrayLeftClick> read() async {
    final file = this.file;
    if (!await file.exists() || await file.length() > 32) {
      return TrayLeftClick.mainWindow;
    }
    return TrayLeftClick.parse(await file.readAsString());
  }

  Future<void> write(TrayLeftClick target) async {
    final file = this.file;
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.$pid-${identityHashCode(this)}.tmp');
    try {
      await pending.writeAsString(target.name, flush: true);
      await pending.rename(file.path);
    } on FileSystemException {
      if (await pending.exists()) await pending.delete();
      rethrow;
    }
  }
}

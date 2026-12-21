import 'dart:io';

import '../../platform/storage/starbridge_data_root.dart';
import 'device_preference_file.dart';

import 'app_preferences.dart';

/// Device-only Flutter preference, independent of Host preference revisions.
final class TrayClickPreferencesStore {
  TrayClickPreferencesStore(File file, {StarBridgeDataRoot? dataRoot})
    : _store = DevicePreferenceFile(file, dataRoot: dataRoot);

  final DevicePreferenceFile _store;
  File get file => _store.file;

  static TrayClickPreferencesStore? forDevice() {
    final source = DevicePreferenceFile.source('ui-tray-left-click');
    return source == null ? null : TrayClickPreferencesStore(source);
  }

  Future<TrayLeftClick> read() async {
    final value = await _store.read();
    return value == null
        ? TrayLeftClick.mainWindow
        : TrayLeftClick.parse(value);
  }

  Future<void> write(TrayLeftClick target) => _store.write(target.name);
}

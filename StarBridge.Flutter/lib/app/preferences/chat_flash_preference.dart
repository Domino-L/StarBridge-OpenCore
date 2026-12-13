import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../platform/storage/starbridge_data_root.dart';

/// "来私信时任务栏闪烁" (ChatFlash074, user 11-21, after Steam): always
/// (default), only while minimized, never. The unread badge is unaffected.
enum ChatFlashMode {
  always,
  minimized,
  never;

  static ChatFlashMode parse(String value) => switch (value.trim()) {
    'minimized' => minimized,
    'never' => never,
    _ => always,
  };
}

/// Device-only Flutter preference, independent of Host preference revisions
/// (the same kind of file as the tray click target). The composition creates
/// one and hands it to both the taskbar binding and the settings page.
final class ChatFlashPreference extends ValueNotifier<ChatFlashMode> {
  ChatFlashPreference(File? file, {StarBridgeDataRoot? dataRoot})
    : _source = file,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device,
      super(ChatFlashMode.always) {
    _read = _load();
  }

  final File? _source;
  final StarBridgeDataRoot _dataRoot;
  File? get file => _source == null ? null : _dataRoot.resolveFile(_source);
  late final Future<void> _read;
  int _writes = 0;

  /// This device's file; null off Windows and in tests (kept in memory).
  static File? deviceFile() {
    final environment = Platform.environment;
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return File('$root/ui-chat-flash');
  }

  /// Completes once the saved choice (if any) has been read.
  Future<void> get ready => _read;

  Future<void> _load() async {
    final source = file;
    if (source == null) return;
    try {
      if (!await source.exists() || await source.length() > 32) return;
      final saved = ChatFlashMode.parse(await source.readAsString());
      // A choice made while reading wins over the older saved one.
      if (_writes == 0) value = saved;
    } on FileSystemException {
      // Unreadable: keep the default.
    }
  }

  /// Applies [mode] at once and saves it; false when it could not be saved
  /// (the choice still applies for this session).
  Future<bool> set(ChatFlashMode mode) async {
    _writes++;
    value = mode;
    final target = file;
    if (target == null) return true;
    // Each write has its own temporary file; the newest choice is renamed
    // last only if no newer one started meanwhile (R1 P3).
    final write = _writes;
    final pending = File(
      '${target.path}.$pid-${identityHashCode(this)}-$write.tmp',
    );
    try {
      await target.parent.create(recursive: true);
      await pending.writeAsString(mode.name, flush: true);
      if (write != _writes) {
        await pending.delete();
        return true;
      }
      await pending.rename(target.path);
      return true;
    } on FileSystemException {
      try {
        if (await pending.exists()) await pending.delete();
      } on FileSystemException {
        // Nothing more to clean.
      }
      return false;
    }
  }
}

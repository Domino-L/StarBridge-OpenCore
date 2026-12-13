import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../platform/storage/starbridge_data_root.dart';

@immutable
final class NavigationSidebarSaved {
  const NavigationSidebarSaved({
    required this.collapsed,
    this.hoverPeek = false,
  });

  final bool collapsed;
  final bool hoverPeek;

  @override
  bool operator ==(Object other) =>
      other is NavigationSidebarSaved &&
      collapsed == other.collapsed &&
      hoverPeek == other.hoverPeek;

  @override
  int get hashCode => Object.hash(collapsed, hoverPeek);
}

final class NavigationSidebarPreference {
  NavigationSidebarPreference(File? file, {StarBridgeDataRoot? dataRoot})
    : _source = file,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  static const int _maxBytes = 128;

  final File? _source;
  final StarBridgeDataRoot _dataRoot;
  File? get file => _source == null ? null : _dataRoot.resolveFile(_source);
  NavigationSidebarSaved? _saved;
  final ValueNotifier<bool> _hoverPeek = ValueNotifier(false);
  ValueListenable<bool> get hoverPeek => _hoverPeek;

  Future<bool> setHoverPeek(bool value) => save(
    NavigationSidebarSaved(
      collapsed: _saved?.collapsed ?? false,
      hoverPeek: value,
    ),
  );

  static File? deviceFile() {
    final environment = Platform.environment;
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return File('$root/ui-sidebar');
  }

  NavigationSidebarSaved? loadSync() {
    final source = file;
    if (source == null) return _saved;

    try {
      final reader = source.openSync();
      try {
        final bytes = reader.readSync(_maxBytes + 1);
        if (bytes.length > _maxBytes) return null;
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map<String, dynamic> ||
            decoded.keys.any(
              (key) => !const {
                'pinned',
                'collapsed',
                'personalPinned',
                'hoverPeek',
                'hoverExpand',
              }.contains(key),
            )) {
          return null;
        }
        final pinned = decoded['pinned'];
        final collapsed = decoded['collapsed'];
        if (collapsed is! bool ||
            (decoded.containsKey('pinned') && pinned is! bool)) {
          return null;
        }
        // The 12-05 build wrote "hoverPeek": true as its default, so that
        // key says nothing about a choice and is ignored; the setting is
        // saved as "hoverExpand" and starts off for everyone (D636).
        final hoverPeek = decoded.containsKey('hoverExpand')
            ? decoded['hoverExpand']
            : false;
        if (hoverPeek is! bool) return null;
        final saved = NavigationSidebarSaved(
          collapsed: pinned == false || collapsed,
          hoverPeek: hoverPeek,
        );
        _saved = saved;
        _hoverPeek.value = hoverPeek;
        return saved;
      } finally {
        reader.closeSync();
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Writes at once, on the caller's turn. The file is a few dozen bytes
  /// written on a click; doing it synchronously keeps the last change the one
  /// on disk without ordering async writes, and the saved state is readable
  /// as soon as the call returns (tests read it from a fake-time zone, where
  /// chained real I/O only advanced in lucky windows and flaked under load).
  Future<bool> save(NavigationSidebarSaved value) async {
    _saved = value;
    _hoverPeek.value = value.hoverPeek;
    final target = file;
    if (target == null) return true;

    final pending = File('${target.path}.$pid-${identityHashCode(this)}.tmp');
    try {
      target.parent.createSync(recursive: true);
      pending.writeAsStringSync(
        jsonEncode({
          'collapsed': value.collapsed,
          'hoverExpand': value.hoverPeek,
        }),
        flush: true,
      );
      pending.renameSync(target.path);
      return true;
    } on FileSystemException {
      try {
        if (pending.existsSync()) pending.deleteSync();
      } on FileSystemException {
        // Cleanup is best effort.
      }
      return false;
    }
  }
}

class NavigationSidebarPreferenceScope extends InheritedWidget {
  const NavigationSidebarPreferenceScope({
    super.key,
    required this.preference,
    required super.child,
  });

  final NavigationSidebarPreference preference;

  static NavigationSidebarPreference? maybeOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<NavigationSidebarPreferenceScope>()
      ?.preference;

  @override
  bool updateShouldNotify(NavigationSidebarPreferenceScope oldWidget) =>
      !identical(preference, oldWidget.preference);
}

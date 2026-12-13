import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import '../../platform/storage/starbridge_data_root.dart';

final class CommunityRecentOpens extends ChangeNotifier {
  /// Uses [file] only to locate the directory for account-scoped files.
  CommunityRecentOpens(File? file, {StarBridgeDataRoot? dataRoot})
    : _directory = file?.parent,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  static const int _maxBytes = 8 * 1024;
  static const int _maxEntries = 64;
  static const int _maxTimestamp = 8640000000000000;

  final Directory? _directory;
  final StarBridgeDataRoot _dataRoot;
  final Map<String, DateTime> _opens = {};
  bool _bound = false;
  File? _accountFile;
  int _writes = 0;

  static File? deviceFile() {
    if (!Platform.isWindows) return null;
    final environment = Platform.environment;
    final root = StarBridgeDataRoot.device.bootstrap;
    if (root == null ||
        root.isEmpty ||
        environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return File('$root/ui-org-recent');
  }

  DateTime? lastOpened(String organizationKey) => _opens[organizationKey];

  void bindAccount(String? accountKey) {
    ++_writes;
    _opens.clear();
    _bound = accountKey != null;
    _accountFile = null;
    final directory = _directory;
    if (accountKey != null && directory != null) {
      final digest = sha256.convert(utf8.encode(accountKey)).toString();
      final source = File(
        '${directory.path}/ui-org-recent-${digest.substring(0, 16)}',
      );
      _accountFile = source;
      _loadSync(_dataRoot.resolveFile(source));
    }
    notifyListeners();
  }

  void markOpened(String organizationKey, {DateTime? at}) {
    if (!_bound) return;
    _opens[organizationKey] = (at ?? DateTime.now()).toUtc();
    _trim();
    final target = _accountFile == null
        ? null
        : _dataRoot.resolveFile(_accountFile!);
    if (target != null) unawaited(_save(target));
    notifyListeners();
  }

  void _loadSync(File source) {
    try {
      final reader = source.openSync();
      try {
        final bytes = reader.readSync(_maxBytes + 1);
        if (bytes.length > _maxBytes) return;
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map<String, dynamic>) return;

        for (final entry in decoded.entries) {
          final timestamp = entry.value;
          if (timestamp is! int ||
              timestamp < -_maxTimestamp ||
              timestamp > _maxTimestamp) {
            continue;
          }
          _opens[entry.key] = DateTime.fromMillisecondsSinceEpoch(
            timestamp,
            isUtc: true,
          );
        }
        _trim();
      } finally {
        reader.closeSync();
      }
    } on FileSystemException {
      // Unreadable preference.
    } on FormatException {
      // Invalid UTF-8 or JSON.
    }
  }

  void _trim() {
    while (_opens.length > _maxEntries) {
      final oldest = _opens.entries.reduce(
        (oldest, entry) => entry.value.isBefore(oldest.value) ? entry : oldest,
      );
      _opens.remove(oldest.key);
    }
  }

  Future<bool> _save(File target) async {
    final write = ++_writes;
    final pending = File(
      '${target.path}.$pid-${identityHashCode(this)}-$write.tmp',
    );
    final contents = jsonEncode({
      for (final entry in _opens.entries)
        entry.key: entry.value.millisecondsSinceEpoch,
    });

    try {
      await target.parent.create(recursive: true);
      await pending.writeAsString(contents, flush: true);
      if (write != _writes) {
        await pending.delete();
        return true;
      }
      // Keep the version check and rename in the same isolate turn.
      pending.renameSync(target.path);
      return true;
    } on FileSystemException {
      try {
        if (await pending.exists()) await pending.delete();
      } on FileSystemException {
        // Cleanup is best effort.
      }
      return false;
    }
  }
}

List<T> rankCommunityShortcuts<T>(
  List<T> joined, {
  required String Function(T) keyOf,
  required bool Function(T) hasUnread,
  required DateTime? Function(String key) lastOpened,
}) {
  final ranked = <({T item, bool unread, DateTime? opened})>[];
  for (final item in joined) {
    final unread = hasUnread(item);
    final opened = lastOpened(keyOf(item));
    var index = ranked.length;
    while (index > 0) {
      final previous = ranked[index - 1];
      final previousOpened = previous.opened;
      final comesFirst = unread != previous.unread
          ? unread
          : opened != null &&
                (previousOpened == null || opened.isAfter(previousOpened));
      if (!comesFirst) break;
      index--;
    }
    ranked.insert(index, (item: item, unread: unread, opened: opened));
  }
  return [for (final entry in ranked) entry.item];
}

class CommunityRecentOpensScope extends InheritedWidget {
  const CommunityRecentOpensScope({
    super.key,
    required this.opens,
    required super.child,
  });

  final CommunityRecentOpens opens;

  static CommunityRecentOpens? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CommunityRecentOpensScope>()?.opens;

  @override
  bool updateShouldNotify(CommunityRecentOpensScope oldWidget) =>
      !identical(opens, oldWidget.opens);
}

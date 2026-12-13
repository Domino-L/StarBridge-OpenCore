import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../platform/storage/starbridge_data_root.dart';

import 'home_shelf_data.dart';

class HomeShelfLayout {
  const HomeShelfLayout({
    this.order = HomeShelfId.values,
    this.hidden = const {},
  });

  factory HomeShelfLayout.decode(String json) {
    final data = jsonDecode(json);
    if (data is! Map) return const HomeShelfLayout();
    Set<HomeShelfId> ids(Object? values) => values is List
        ? {
            for (final name in values)
              ...HomeShelfId.values.where((id) => id.name == name),
          }
        : {};
    return HomeShelfLayout(
      order: {...ids(data['order']), ...HomeShelfId.values}.toList(),
      hidden: ids(data['hidden']),
    );
  }

  final List<HomeShelfId> order;
  final Set<HomeShelfId> hidden;

  String encode() => jsonEncode({
    'order': order.map((id) => id.name).toList(),
    'hidden': hidden.map((id) => id.name).toList(),
  });

  HomeShelfLayout swap(HomeShelfId first, HomeShelfId second) {
    final next = order.toList();
    next[order.indexOf(first)] = second;
    next[order.indexOf(second)] = first;
    return HomeShelfLayout(order: next, hidden: hidden);
  }

  HomeShelfLayout hide(HomeShelfId id) =>
      HomeShelfLayout(order: order, hidden: {...hidden, id});

  /// Shows only the listed rows; rows a provider left out keep their setting.
  HomeShelfLayout show(Iterable<HomeShelfId> ids) =>
      HomeShelfLayout(order: order, hidden: hidden.difference(ids.toSet()));
}

abstract interface class HomeShelfStore {
  Future<HomeShelfLayout> read(String owner);

  /// Throws [HomeShelfFileChanged] instead of writing when the saved file is
  /// no longer the one the last read saw.
  Future<void> write(String owner, HomeShelfLayout layout);
}

/// Someone else rewrote the saved layout after it was read; nothing was
/// written, and their content is kept.
class HomeShelfFileChanged implements Exception {
  const HomeShelfFileChanged();
}

/// A device-only preference. Each file contains only shelf IDs.
class FileHomeShelfStore implements HomeShelfStore {
  FileHomeShelfStore(Directory directory, {StarBridgeDataRoot? dataRoot})
    : _source = directory,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  static FileHomeShelfStore? forDevice() {
    final root = StarBridgeDataRoot.device.bootstrap;
    return root == null
        ? null
        : FileHomeShelfStore(Directory('$root/ui-home-shelves'));
  }

  static const _limit = 4096;

  final Directory _source;
  final StarBridgeDataRoot _dataRoot;
  Directory get directory => _dataRoot.resolveDirectory(_source);
  Future<void> _writes = Future.value();
  // What the last read (or our own last write) saw for each owner's file.
  final _seen = <String, String>{};
  int _temporary = 0;

  File _file(String owner) => _dataRoot.resolveFile(
    File('${_source.path}/${sha256.convert(utf8.encode(owner))}.json'),
  );

  static String _mark(List<int> bytes) =>
      'file:${bytes.length}:${sha256.convert(bytes)}';

  /// Identifies the file as it is now: missing, too large, or its content.
  static Future<String> _stamp(File file) async {
    if (!await file.exists()) return 'missing';
    final length = await file.length();
    if (length > _limit) {
      return 'large:$length:${(await file.lastModified()).microsecondsSinceEpoch}';
    }
    return _mark(await file.readAsBytes());
  }

  @override
  Future<HomeShelfLayout> read(String owner) async {
    await _writes;
    final file = _file(owner);
    if (!await file.exists()) {
      _seen[owner] = 'missing';
      return const HomeShelfLayout();
    }
    if (await file.length() > _limit) {
      _seen[owner] = await _stamp(file);
      return const HomeShelfLayout();
    }
    final bytes = await file.readAsBytes();
    // Recorded before decoding, so a damaged file is also checked on write.
    _seen[owner] = _mark(bytes);
    return HomeShelfLayout.decode(utf8.decode(bytes));
  }

  @override
  Future<void> write(String owner, HomeShelfLayout layout) {
    final write = _writes.then((_) async {
      final target = _file(owner);
      await target.parent.create(recursive: true);
      final seen = _seen[owner];
      // Keep the old mark: every later write is refused until a read sees
      // the new content.
      if (seen != null && await _stamp(target) != seen) {
        throw const HomeShelfFileChanged();
      }
      final bytes = utf8.encode(layout.encode());
      final pending = File(
        '${target.path}.$pid-${identityHashCode(this)}-${_temporary++}.tmp',
      );
      await pending.writeAsBytes(bytes, flush: true);
      try {
        // Replaces the target in one step; readers see the old or new file.
        await pending.rename(target.path);
      } on Object {
        if (await pending.exists()) await pending.delete();
        rethrow;
      }
      _seen[owner] = _mark(bytes);
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}

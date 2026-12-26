import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../platform/storage/starbridge_data_root.dart';

import 'home_shelf_data.dart';

class HomeShelfLayout {
  const HomeShelfLayout({
    this.order = HomeShelfId.values,
    this.hidden = const {},
    this.cardOrder = const {},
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
      cardOrder: _readCardOrder(data['cardOrder']),
    );
  }

  final List<HomeShelfId> order;
  final Set<HomeShelfId> hidden;
  final Map<String, List<String>> cardOrder;

  static const _maxCards = 32;

  static Map<String, List<String>> _readCardOrder(Object? value) {
    if (value is! Map) return const {};
    final result = <String, List<String>>{};
    for (final shelf in HomeShelfId.values) {
      final raw = value[shelf.name];
      if (raw is! List) continue;
      final ids = raw
          .whereType<String>()
          .where((id) => id.length <= 64 && id.trim().isNotEmpty)
          .toSet()
          .take(_maxCards)
          .toList();
      if (ids.isNotEmpty) result[shelf.name] = ids;
    }
    return result;
  }

  String encode() => jsonEncode({
    'order': order.map((id) => id.name).toList(),
    'hidden': hidden.map((id) => id.name).toList(),
    'cardOrder': _readCardOrder(cardOrder),
  });

  // Apply the same order for display and for the first move after an upgrade.
  // Preserve absent slots and any explicit position the user gave the news.
  List<String> _orderedIds(String key, Iterable<String> visible) {
    final saved = cardOrder[key] ?? const <String>[];
    final ids = {...saved, ...visible}.toList();
    if (key == HomeShelfId.today.name &&
        !saved.contains('game-news') &&
        ids.contains('official-status') &&
        ids.contains('game-news')) {
      ids.remove('game-news');
      ids.insert(ids.indexOf('official-status') + 1, 'game-news');
    }
    return ids;
  }

  List<HomeShelfCard> cardsFor(HomeShelfData shelf) {
    final cards = shelf.previewCards;
    final saved = cardOrder[shelf.id.name];
    if (shelf.id != HomeShelfId.today || saved == null) return cards;
    final byId = {for (final card in cards) card.id: card};
    return [for (final id in _orderedIds(shelf.id.name, byId.keys)) ?byId[id]];
  }

  HomeShelfLayout swapCards(HomeShelfData shelf, String first, String second) {
    final key = shelf.id.name;
    final visible = cardsFor(shelf).map((card) => card.id).toList();
    final from = visible.indexOf(first);
    final to = visible.indexOf(second);
    if (from < 0 || to < 0 || (from - to).abs() != 1) return this;
    // Reserve slots for visible cards even if an old file filled the limit.
    // Keep absent cards (including an inactive rally) in their saved slots.
    final ids = _orderedIds(key, visible);
    while (ids.length > _maxCards) {
      ids.removeAt(ids.lastIndexWhere((id) => !visible.contains(id)));
    }
    final a = ids.indexOf(first);
    final b = ids.indexOf(second);
    ids[a] = second;
    ids[b] = first;
    return HomeShelfLayout(
      order: order,
      hidden: hidden,
      cardOrder: {...cardOrder, key: ids},
    );
  }

  HomeShelfLayout swap(HomeShelfId first, HomeShelfId second) {
    final next = order.toList();
    next[order.indexOf(first)] = second;
    next[order.indexOf(second)] = first;
    return HomeShelfLayout(order: next, hidden: hidden, cardOrder: cardOrder);
  }

  HomeShelfLayout hide(HomeShelfId id) => HomeShelfLayout(
    order: order,
    hidden: {...hidden, id},
    cardOrder: cardOrder,
  );

  /// Shows only the listed rows; rows a provider left out keep their setting.
  HomeShelfLayout show(Iterable<HomeShelfId> ids) => HomeShelfLayout(
    order: order,
    hidden: hidden.difference(ids.toSet()),
    cardOrder: cardOrder,
  );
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

/// A device-only preference. Each file contains only shelf and card IDs.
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
      if (bytes.length > _limit) {
        throw const FileSystemException('Home shelf layout exceeds 4096 bytes');
      }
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

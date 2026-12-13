import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';

/// Where the shop's last tab is kept between app starts (D415 "记住").
abstract interface class PointsShopTabStore {
  /// False until the Host has said it keeps the tab; [read] waits for it.
  bool get available;

  /// The saved tab, or null for 全部 / unknown / unavailable.
  Future<String?> read();

  Future<void> write(String? tab);
}

/// Values the Host accepts; anything else reads as 全部.
const pointsShopTabValues = {
  'mine',
  'discount',
  'visor',
  'chatBubble',
  'slot',
  'celebration',
  'small',
};

/// Per-profile file kept by the Host (`points.shopTab.v1`), separate from
/// every older settings file so a 0.7.3 rollback never reads it. Older
/// Hosts without the capability fall back to remembering while the app runs.
final class BridgePointsShopTabStore implements PointsShopTabStore {
  BridgePointsShopTabStore(this.session);

  static const capability = 'points.shopTab.v1';
  final BridgeClientSession session;

  bool get _supported => session.hostCapabilities.contains(capability);

  @override
  bool get available => _supported;

  @override
  Future<String?> read() async {
    if (!_supported) return null;
    try {
      final response = await session.request('points.shopTab.read');
      return _tab(response.payload);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String? tab) async {
    if (!_supported) return;
    try {
      await session.request('points.shopTab.write', payload: {'tab': tab});
    } on Object {
      // The tab is a convenience; the shop still opens on 全部.
    }
  }

  static String? _tab(Map<String, Object?> payload) {
    if (payload['available'] != true) return null;
    final tab = payload['tab'];
    return tab is String && pointsShopTabValues.contains(tab) ? tab : null;
  }
}

final class InMemoryPointsShopTabStore implements PointsShopTabStore {
  InMemoryPointsShopTabStore([this.tab]);

  String? tab;
  final writes = <String?>[];

  @override
  bool available = true;

  @override
  Future<String?> read() async => tab;

  @override
  Future<void> write(String? tab) async {
    writes.add(tab);
    this.tab = tab;
  }
}

/// The last tab for the signed-in profile. A pick in this run always wins
/// over the saved value that arrives later.
final class PointsShopTabMemory extends ChangeNotifier {
  PointsShopTabMemory(this._store);

  final PointsShopTabStore? _store;
  String? _tab;
  bool _restored = false, _picked = false;
  int _scope = 0;

  String? get tab => _tab;

  set tab(String? value) {
    _tab = value;
    _picked = true;
    if (_store case final store?) unawaited(store.write(value));
  }

  Future<void> restore() async {
    final store = _store;
    // Capabilities may arrive after the first refresh; read on a later one.
    if (_restored || store == null || !store.available) return;
    _restored = true;
    final scope = _scope;
    final saved = await store.read();
    if (scope != _scope || _picked || saved == null) return;
    _tab = saved;
    notifyListeners();
  }

  /// Opening an item from elsewhere counts as a pick in this run.
  void markPicked() => _picked = true;

  /// Another profile signed in: back to 全部, then read theirs.
  void reset() {
    ++_scope;
    _tab = null;
    _restored = false;
    _picked = false;
    notifyListeners();
  }
}

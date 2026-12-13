/// Bounded, per-controller message identity history for live/read merging.
class TradeChatSeenMessages {
  final _ids = <int>{};
  bool remember(int id) {
    if (id <= 0) return true;
    if (!_ids.add(id)) return false;
    if (_ids.length > 1000) _ids.remove(_ids.first);
    return true;
  }

  void clear() => _ids.clear();
}

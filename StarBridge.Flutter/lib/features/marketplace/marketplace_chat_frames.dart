/// Frame ordering is independent of message arrival and read-watermark clocks.
/// Each controller owns its sender; the primary supplies a window-opening scope.
class TradeChatFrames {
  int? _owner;
  final _sent = <String, int>{};
  final _accepted = <(Object, String), int>{};

  void _account(int owner) {
    if (_owner == owner) return;
    _owner = owner;
    _sent.clear();
    _accepted.clear();
  }

  int next(int owner, String ref) {
    _account(owner);
    return _sent[ref] = (_sent[ref] ?? 0) + 1;
  }

  bool accept(int owner, Object source, String ref, int sequence) {
    _account(owner);
    final key = (source, ref);
    if (sequence <= (_accepted[key] ?? 0)) return false;
    _accepted[key] = sequence;
    return true;
  }
}

/// Organization addresses whose actions stay blocked after a write or a failed
/// read, until an authoritative fresh read lists them again. Holds the most
/// recent 256.
final class CommunityRetiredActions {
  final _references = <String>{};

  bool contains(String reference) => _references.contains(reference);

  void retire(Iterable<String> references) {
    for (final reference in references.where((value) => value.isNotEmpty)) {
      _references.add(reference);
      if (_references.length > 256) {
        _references.remove(_references.first);
      }
    }
  }

  void restoreWhere(bool Function(String reference) listed) =>
      _references.removeWhere(listed);

  void clear() => _references.clear();
}

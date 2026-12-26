import 'dart:async';

typedef RosterPage<T> = ({List<T> members, int total, int? next});

/// Cursors are zero-based offsets. A failed page never advances the cursor.
class MemberRosterReader<T> {
  MemberRosterReader(this.pageSize, this.fetch, this.ref, this.changed);
  final int pageSize;
  final Future<RosterPage<T>> Function(int) fetch;
  final String Function(T) ref;
  final void Function() changed;
  final items = <String, T>{};
  bool rosterChanged = false;
  int? total, failedPage;
  int _epoch = 0, _offset = 0;
  bool started = false, complete = false, _busy = false, _visible = true;
  RosterPage<T>? _held;
  bool _heldFailure = false;
  void visibility(bool value) {
    _visible = value;
    if (value) unawaited(_read());
  }

  Future<void> start() {
    started = true;
    return _read();
  }

  Future<void> retry() {
    if (rosterChanged) {
      clear();
      return start();
    }
    failedPage = null;
    return _read();
  }

  void clear() {
    rosterChanged = false;
    _epoch++;
    items.clear();
    total = failedPage = null;
    _held = null;
    _offset = 0;
    _heldFailure = started = complete = _busy = false;
  }

  Future<void> _read() async {
    if (_busy) return;
    final epoch = _epoch;
    _busy = true;
    try {
      while (epoch == _epoch &&
          started &&
          _visible &&
          !complete &&
          failedPage == null) {
        final offset = _offset;
        try {
          if (_heldFailure) throw const FormatException();
          final page = _held ?? await fetch(offset);
          if (epoch != _epoch) return;
          if (!_visible) {
            _held = page;
            return;
          }
          _held = null;
          final end = offset + page.members.length;
          final next = page.next;
          final keys = page.members.map(ref).toSet();
          rosterChanged =
              total != null && total != page.total ||
              keys.length != page.members.length ||
              keys.any(items.containsKey);
          if (rosterChanged ||
              page.total < 0 ||
              page.members.length > pageSize ||
              end > page.total ||
              (next == null
                  ? end != page.total
                  : next != end || next <= offset || end >= page.total)) {
            throw const FormatException();
          }
          total = page.total;
          for (final member in page.members) {
            items[ref(member)] = member;
          }
          complete = next == null;
          _offset = end;
        } on Object {
          if (epoch != _epoch) return;
          if (!_visible) {
            _heldFailure = true;
            return;
          }
          _heldFailure = false;
          failedPage = offset ~/ pageSize + 1;
        }
        changed();
      }
    } finally {
      if (epoch == _epoch) _busy = false;
    }
  }
}

import 'dart:async';
import 'dart:math';

import 'marketplace_port.dart';

/// Ordering for SCM's trade-chat unread total (CX-HALL-CHAT-AVATAR-074
/// review): a push or a confirmed read beats any total query started before
/// it, and a newer query beats an older one, whichever window issued it.
class TradeChatUnreadLedger {
  // Counts alone cannot identify an unread batch. Only deduct proven IDs.
  final _shown = <String, Set<int>>{};
  final _knownUnread = <String, Set<int>>{};
  // Push proof and total-request starts share a local monotonic clock. Rendering
  // old history does not renew proof; counts-only directories revoke it.
  final _totalProof = <String, Map<int, int>>{};
  int _proofClock = 0, _totalStarted = 0;
  final _lastFrame = <String, Set<int>>{};
  final _lastSeenFrame = <String, Set<int>>{};
  final _protected = <String, Set<int>>{};
  final _writing = <String, Map<Object, int>>{};
  final _shownThrough = <String, int>{};
  final _received = <String, int>{}, _rendered = <String, int>{};
  final _arrivals = <String, Map<int, int>>{};
  int owner = 0;
  final _readThrough = <String, int>{}, _readReceived = <String, int>{};
  int readThrough(String ref) => _readThrough[ref] ?? 0;
  int shownThrough(String ref) => _shownThrough[ref] ?? 0;
  bool newSinceRead(String ref, List<MarketRow> messages) =>
      !_readReceived.containsKey(ref) ||
      received(ref) > _readReceived[ref]! ||
      messages.any(
        (m) =>
            m['mine'] != true &&
            m['read'] != true &&
            ((m['id'] as num?)?.toInt() ?? 0) > readThrough(ref),
      );
  static int rawCount(MarketRow? row) =>
      max(0, ((row?['_rawUnread'] ?? row?['unread']) as num?)?.toInt() ?? 0);
  int received(String? ref) => _received[ref] ?? 0;
  int readRevision(String? ref) => _lastRead[ref] ?? 0;
  bool renderIsCurrent(String ref) => _rendered[ref] == received(ref);

  int _badge(MarketRow row, String? visible, {bool total = false}) {
    final ref = row['ref'], raw = rawCount(row);
    final shown = _shown[ref] ?? const <int>{};
    final proven = (_knownUnread[ref] ?? const <int>{})
        .where(
          (id) =>
              shown.contains(id) &&
              (!total || (_totalProof[ref]?[id] ?? 0) > _totalStarted),
        )
        .length;
    return max(max(0, raw - proven), _unseenProtected('$ref'));
  }

  bool rendered(String ref, int stamp, Set<int> ids, {Set<int>? seen}) {
    if (stamp < (_rendered[ref] ?? -1)) return false;
    final shown = _shown.putIfAbsent(ref, () => {});
    final actualSeen = seen ?? ids;
    final previousSeen = _lastSeenFrame[ref] ?? const <int>{};
    final released = {
      ...?_protected[ref],
      ..._duringWrite(ref),
    }.intersection(actualSeen);
    // A read:true frame ends protection, but cannot prove an unread deduction.
    // Retire its arrival too, so an older ticket cannot protect it again.
    final alreadyRead = released.difference(ids);
    final incoming = {
      ...ids.where((id) => id > readThrough(ref)),
      ...released.intersection(ids),
    };
    final changed =
        !shown.containsAll(incoming) ||
        alreadyRead.isNotEmpty ||
        _rendered[ref] != stamp ||
        previousSeen.length != actualSeen.length ||
        !previousSeen.containsAll(actualSeen);
    shown.addAll(incoming);
    _protected[ref]?.removeAll(released);
    _arrivals[ref]?.removeWhere((id, _) => alreadyRead.contains(id));
    _knownUnread[ref]?.removeAll(alreadyRead);
    _totalProof[ref]?.removeWhere((id, _) => alreadyRead.contains(id));
    _lastFrame[ref] = ids;
    _lastSeenFrame[ref] = actualSeen;
    _shownThrough[ref] = max(shownThrough(ref), incoming.fold<int>(0, max));
    _rendered[ref] = stamp;
    return changed;
  }

  List<MarketRow> displayRows(List<MarketRow> rows, String? visible) => [
    for (final row in rows)
      {...row, '_rawUnread': rawCount(row), 'unread': _badge(row, visible)},
  ];

  MarketRow? readRow(MarketRow? row) => row == null
      ? null
      : {
          ...row,
          'unread': max(rawCount(row), _unseenProtected('${row['ref']}')),
        };

  bool frameCovers(String ref, List<MarketRow> messages, int count) =>
      renderIsCurrent(ref) &&
      (_lastFrame[ref]?.isNotEmpty ?? false) &&
      (_lastFrame[ref]?.length ?? 0) >= count &&
      messages
          .where(
            (m) =>
                m['mine'] != true &&
                m['read'] != true &&
                (((m['id'] as num?)?.toInt() ?? 0) == 0 ||
                    ((m['id'] as num?)?.toInt() ?? 0) > readThrough(ref)),
          )
          .every((m) => _lastFrame[ref]?.contains(m['id']) ?? false);

  Set<int> _duringWrite(String ref) => {
    for (final e in (_arrivals[ref] ?? const <int, int>{}).entries)
      if (_writing[ref]?.values.any((start) => e.value > start) ?? false) e.key,
  };

  int _unseenProtected(String ref) => {
    ...?_protected[ref],
    ..._duringWrite(ref),
  }.where((id) => !(_shown[ref]?.contains(id) ?? false)).length;

  /// SCM executes an unbounded whole-thread read. Retain IDs arriving while
  /// that write waits, even if the eventual server counter becomes zero.
  /// Each write owns its start and completion; another window finishing cannot
  /// remove the protection of a still pending write in this account's ledger.
  void Function(bool) captureWrite(String ref) {
    final scope = owner;
    final ticket = Object(), start = received(ref);
    _writing.putIfAbsent(ref, () => {})[ticket] = start;
    var finished = false;
    return (confirmed) {
      if (finished || scope != owner) return;
      finished = true;
      if (confirmed) {
        final arrivals = {
          for (final e in (_arrivals[ref] ?? const <int, int>{}).entries)
            if (e.value > start) e.key,
        };
        if (arrivals.isNotEmpty) {
          _protected.putIfAbsent(ref, () => {}).addAll(arrivals);
          _lastChange[ref] = ++_events;
        }
      }
      final writes = _writing[ref];
      writes?.remove(ticket);
      if (writes?.isEmpty ?? false) _writing.remove(ref);
    };
  }

  Future<MarketRow> protectWrite(
    String ref,
    Future<MarketRow> Function() send,
    void Function() changed,
  ) async {
    final finish = captureWrite(ref);
    try {
      final result = await send();
      finish(result['confirmed'] == true);
      return result;
    } finally {
      finish(false);
      changed();
    }
  }

  int? _queryOwner;
  bool _queryAgain = false;
  Future<void> refresh(Future<void> Function() query) async {
    _queryAgain = true;
    if (_queryOwner == owner) return;
    _queryOwner = owner;
    final scope = owner;
    try {
      do {
        _queryAgain = false;
        await query();
      } while (_queryAgain && scope == owner);
    } finally {
      if (_queryOwner == scope) _queryOwner = null;
    }
  }

  int displayTotal(int? total, List<MarketRow> rows) {
    // Protected IDs are independent of stale/absent directory counts. A row
    // may contain two old unread while a whole-thread write already zeroed SCM.
    final lower = {
      ..._protected.keys,
      ..._writing.keys,
    }.fold<int>(0, (sum, ref) => sum + _unseenProtected(ref));
    return max(
      lower,
      total == null
          ? count(rows)
          : total -
                rows.fold<int>(
                  0,
                  (sum, row) =>
                      sum +
                      max(0, rawCount(row) - _badge(row, null, total: true)),
                ),
    );
  }

  int count(List<MarketRow> conversations) => conversations.fold(
    0,
    (sum, row) => sum + max(0, (row['unread'] as num?)?.toInt() ?? 0),
  );
  int _pushes = 0, _events = 0, _queries = 0, _appliedQuery = 0;

  // Track the last read per conversation so overlapping lists can each
  // compare against their own start time.
  final _lastRead = <Object?, int>{};
  final _lastChange = <Object?, int>{};

  void messageReceived(String reference, {int id = 0}) {
    _pushes++;
    _received[reference] = received(reference) + 1;
    if (id > 0) {
      final arrivals = _arrivals.putIfAbsent(reference, () => {});
      arrivals[id] = received(reference);
      _knownUnread.putIfAbsent(reference, () => {}).add(id);
      _totalProof.putIfAbsent(reference, () => {})[id] = ++_proofClock;
      if (arrivals.length > 500) arrivals.remove(arrivals.keys.first);
    }
    _lastChange[reference] = ++_events;
  }

  int get pushes => _pushes;

  void pushed() {
    _pushes++;
    _events++;
    _totalStarted = ++_proofClock;
  }

  void readConfirmed(String reference, {int through = 0}) {
    // Another window may confirm a later write first. Keep unseen IDs covered
    // by pending tickets, including their arrival stamps for settlement. A new
    // confirmed operation consumes protection left only by settled tickets.
    final retained = _duringWrite(reference)
      ..removeAll(_shown[reference] ?? const <int>{});
    final arrivals = _arrivals[reference];
    _lastRead[reference] = ++_events;
    _readThrough[reference] = max(
      readThrough(reference),
      retained.isEmpty
          ? max(through, shownThrough(reference))
          : min(
              max(through, shownThrough(reference)),
              retained.reduce(min) - 1,
            ),
    );
    _readReceived[reference] = retained.fold<int>(
      received(reference),
      (stamp, id) => min(stamp, (arrivals?[id] ?? stamp + 1) - 1),
    );
    _shown.remove(reference);
    _knownUnread.remove(reference);
    _totalProof.remove(reference);
    if (retained.isEmpty) {
      _protected.remove(reference);
    } else {
      _protected[reference] = retained;
    }
    _lastFrame.remove(reference);
    _lastSeenFrame.remove(reference);
    _rendered[reference] = received(reference);
    arrivals?.removeWhere((id, _) => !retained.contains(id));
  }

  /// Read-only: even an in-flight newer query supersedes an older failure.
  bool newerIssued(int id) => _queries > id;

  /// Call before sending a total query. Only fresh() consumes application proof;
  /// current() lets a failure inspect that proof without changing it.
  ({bool Function() fresh, bool Function() current, int id}) query() {
    final events = _events, id = ++_queries;
    final started = ++_proofClock;
    bool current() => events == _events && id >= _appliedQuery;
    return (
      id: id,
      current: current,
      fresh: () {
        if (!current()) return false;
        _appliedQuery = id;
        // Proof preceding this request may belong to an older server batch.
        // A scalar total cannot confirm that those individual IDs remain unread.
        _totalStarted = started;
        return true;
      },
    );
  }

  int listLoadStarted() => _events;

  /// A list may fill fields, but newer per-conversation events own unread.
  List<MarketRow> listRows(
    List<MarketRow> rows,
    List<MarketRow> currentRows,
    int started,
  ) {
    for (final row in rows) {
      if (row['ref'] case final String ref
          when (_lastChange[ref] ?? 0) <= started) {
        // A fresh directory snapshot replaces push proof. Time alone cannot
        // distinguish two messages with the same timestamp; keep its count.
        _knownUnread.remove(ref);
        _totalProof.remove(ref);
      }
    }
    final counts = {for (final row in currentRows) row['ref']: rawCount(row)};
    return [
      for (final row in rows)
        if ((_lastRead[row['ref']] ?? 0) > started)
          {
            ...row,
            'unread': counts[row['ref']] ?? 0,
            if ((_lastChange[row['ref']] ?? 0) > (_lastRead[row['ref']] ?? 0) &&
                (counts[row['ref']] as num? ?? 0) <= 0)
              '_staleUnread': true,
          }
        else if ((_lastChange[row['ref']] ?? 0) > started)
          {
            ...row,
            // Older snapshots may fill fields, but cannot consume newer intent
            // with zero. An unknown count waits for a fresh list, not a read.
            'unread': max(
              (row['unread'] as num?)?.toInt() ?? 0,
              (counts[row['ref']] as num?)?.toInt() ?? 0,
            ),
            if ((counts[row['ref']] as num? ?? 0) <= 0 &&
                (row['unread'] as num? ?? 0) <= 0)
              '_staleUnread': true,
          }
        else
          row,
    ];
  }

  /// [rows] with [reference]'s unread cleared, and how much that was.
  static (List<MarketRow>, int) clearRow(
    List<MarketRow> rows,
    String reference,
  ) {
    final index = rows.indexWhere((row) => row['ref'] == reference);
    if (index < 0) return (rows, 0);
    final cleared = rawCount(rows[index]);
    return (
      [...rows]..[index] = {...rows[index], 'unread': 0, '_rawUnread': 0},
      cleared,
    );
  }

  void reset() {
    owner++;
    _shown.clear();
    _shownThrough.clear();
    _knownUnread.clear();
    _totalProof.clear();
    _totalStarted = ++_proofClock;
    _lastFrame.clear();
    _lastSeenFrame.clear();
    _protected.clear();
    _writing.clear();
    _queryAgain = false;
    _received.clear();
    _rendered.clear();
    _arrivals.clear();
    _readThrough.clear();
    _readReceived.clear();
    _lastRead.clear();
    _lastChange.clear();
    _events++;
  }
}

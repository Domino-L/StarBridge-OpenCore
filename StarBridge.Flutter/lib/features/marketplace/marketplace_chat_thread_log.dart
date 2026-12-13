import 'dart:math' show max, min;

import 'marketplace_chat_operations.dart';
import 'marketplace_chat_periodic.dart';
import 'marketplace_port.dart';

/// Only history responses prove continuity. IDs need not be consecutive.
class TradeChatThreadLog {
  static const rowBudget = 1000;
  // Sending stores this flag on confirmed rows; outgoing status/reason stay
  // on MarketChatOutgoing and are never message-cache fields.
  static const localOnlyFields = {'attachmentMissing'};
  final periodic = TradeChatPeriodicPages();
  final _messages = <int, MarketRow>{};
  final _covered = <({int lo, int hi})>[];
  bool _stale = true;
  bool autoLoadPaused = false;
  bool get stale => _stale;
  set stale(bool value) {
    _stale = value;
    if (value) {
      periodic.reset();
      autoLoadPaused = false;
    }
  }

  /// Cached rows outside proven history stay hidden until their range is read.
  List<({int? gapStartId, List<MarketRow> messages})> get segments {
    final groups = List.generate(max(1, _covered.length), (_) => <MarketRow>[]);
    for (final row in _messages.values) {
      final key = id(row);
      if (_covered.isEmpty || key > _covered.last.hi) {
        groups.last.add(row);
        continue;
      }
      final index = _covered.indexWhere((r) => r.lo <= key && key <= r.hi);
      if (index >= 0) groups[index].add(row);
    }
    return [
      for (var i = 0; i < groups.length; i++)
        (
          gapStartId: i == 0 ? null : _covered[i].lo,
          messages: groups[i]..sort(compareTradeChatMessages),
        ),
    ];
  }

  List<MarketRow> get messages => [
    for (final segment in segments) ...segment.messages,
  ];
  bool contains(int id) => _messages.containsKey(id);
  List<({int lo, int hi})> get covered => List.unmodifiable(_covered);
  bool get hasHiddenEarlierRows =>
      _covered.isNotEmpty &&
      _messages.keys.any((key) => key < _covered.first.lo);
  bool get hasGap => _covered.length >= 2;
  int? get before => _covered.isEmpty ? null : _covered.last.lo;
  int? get gapStartId => hasGap ? before : null;
  Set<int> get gapStartIds => {
    for (final interval in _covered.skip(1)) interval.lo,
  };
  bool get end => _covered.length == 1 && before == 0;
  bool get uiEnd => end;
  bool get canAutoLoadOlder => !autoLoadPaused && (!uiEnd || hasGap);

  int? historyCursor(bool reconcile) =>
      stale || (reconcile ? !hasGap : end) ? null : before;

  static int id(MarketRow row) => (row['id'] as num?)?.toInt() ?? 0;

  void merge(MarketRow row) {
    final key = id(row);
    if (key <= 0) return;
    _messages[key] = {...?_messages[key], ...row};
    _trim();
  }

  void _trim() {
    if (_messages.length <= rowBudget) return;
    final keys = _messages.keys.toList()..sort();
    for (final key in keys) {
      if (_messages.length <= rowBudget) break;
      final row = _messages[key]!;
      if (localOnlyFields.any(row.containsKey)) continue;
      final index = _covered.indexWhere((r) => r.lo <= key && key <= r.hi);
      if (index < 0) continue;
      final interval = _covered[index];
      _messages.remove(key);
      if (key == interval.hi) {
        _covered.removeAt(index);
      } else {
        _covered[index] = (lo: key + 1, hi: interval.hi);
      }
    }
  }

  /// Only a non-empty short page proves the start. Empty pages carry no proof.
  /// Reject the entire page before mutating either messages or coverage.
  void apply(
    List<MarketRow> rows, {
    int? before,
    bool allowEmptyLatest = false,
  }) {
    if (rows.isEmpty) {
      autoLoadPaused = true;
      if (before == null) {
        if (!allowEmptyLatest &&
            (_covered.isNotEmpty || _messages.isNotEmpty)) {
          throw const FormatException('Empty trade chat latest page');
        }
      }
      return;
    }
    if (rows.any(
      (row) =>
          row['id'] is! num ||
          row['id'] != (row['id'] as num).toInt() ||
          id(row) <= 0 ||
          before != null && id(row) >= before,
    )) {
      throw const FormatException('Invalid trade chat history page');
    }
    final lo = rows.length < 20 ? 0 : rows.map(id).reduce(min);
    final hi = before != null ? before - 1 : rows.map(id).reduce(max);
    autoLoadPaused = false;
    for (final row in rows) {
      final cached = _messages[id(row)];
      _messages[id(row)] = {
        ...row,
        for (final field in localOnlyFields)
          if (!row.containsKey(field) && (cached?.containsKey(field) ?? false))
            field: cached![field],
      };
    }
    _covered.add((lo: lo, hi: hi));
    _covered.sort((a, b) => a.lo.compareTo(b.lo));
    for (var i = 1; i < _covered.length;) {
      final lower = _covered[i - 1], upper = _covered[i];
      if (lower.hi + 1 >= upper.lo) {
        _covered[i - 1] = (lo: lower.lo, hi: max(lower.hi, upper.hi));
        _covered.removeAt(i);
      } else {
        i++;
      }
    }
    if (before == null) {
      stale = false;
      // Paging older is the user's own expansion; only newer data trims.
      _trim();
    }
  }
}

/// Account-local LRU: evict messages and their proof together.
class TradeChatThreadLogs {
  final _logs = <String, TradeChatThreadLog>{};
  TradeChatThreadLog obtain(String reference, {String? keep}) {
    final log = _logs.remove(reference) ?? TradeChatThreadLog();
    _logs[reference] = log;
    if (_logs.length > 20) {
      _logs.remove(_logs.keys.firstWhere((key) => key != keep));
    }
    return log;
  }

  TradeChatThreadLog? operator [](String? reference) => _logs[reference];
  void markStale() {
    for (final log in _logs.values) {
      log.stale = true;
    }
  }

  void clear() => _logs.clear();
}

import 'dart:async';
import '../../app/runtime/automatic_update_guard.dart';

import 'package:flutter/foundation.dart';

import 'marketplace_hall_lists.dart';
import 'marketplace_port.dart';
import 'marketplace_pending_write.dart';
import 'marketplace_records_controller.dart';
import 'marketplace_recovery.dart';
import 'marketplace_row_changes.dart';

/// SCM contracts (0.7.2 G1): the public list with filters, the member's own
/// (created / participated) and one open detail. Every action is sent once;
/// confirmed changes are merged into the loaded snapshots.
class MarketplaceContractsController extends ChangeNotifier {
  MarketplaceContractsController(this.port, {this.onReceipt, MarketContractPendingWrites? pendingWrites})
      : _pending = pendingWrites ?? MarketContractPendingWrites() {
    _pending.addListener(_notify);
    _releaseUpdateGuard = AutomaticUpdateGuard.instance.register(
      () => acting != null || _pending.inFlight.isNotEmpty || _pending.writes.isNotEmpty, changes: this);
  }
  final MarketContractPendingWrites _pending;
  late final void Function() _releaseUpdateGuard;
  final void Function(MarketRow)? onReceipt;
  final _mutations = <int, int>{};
  final _listEdits = <MarketRecordList, Map<int, (int, MarketRow?, bool)>>{};
  int _listRevision = 0;
  int _mutation = 0, _detailRead = 0;
  static const _pendingId = -1;
  final MarketplaceContractsPort port;

  final public = MarketRecordList();
  final created = MarketRecordList();
  final participated = MarketRecordList();
  String? type; // BOUNTY | SERVICE | COOPERATION
  int? status = 1; // recruiting by default, like the preview
  String keyword = '';

  int? openId;
  MarketRow? detail;
  bool detailLoading = false, detailFailed = false;
  String? acting; // the action in flight
  String? actionError;
  bool _disposed = false;
  int _epoch = 0;

  bool get supported => port.contractsSupported;

  /// Count contracts with an available action, never cumulative applications.
  int get attention => [...created.rows, ...participated.rows]
      .where((row) => row['attention'] == true).map((row) => row['id']).toSet().length;
  bool get attentionIncomplete => [created, participated].any((list) =>
      list.page == 0 || list.more || list.failed ||
      list.rows.any((row) => row['attentionComplete'] != true));
  bool resultUnknown = false;
  Iterable<MarketPendingWrite> get pendingCreates =>
      _pending.writes.where((write) => write.operation == 'create');
  MarketPendingWrite? get pendingDetail => _pending.writes
      .where((write) => openId != null && write.target == '$openId').firstOrNull;
  bool get needsReconcile => pendingDetail != null;
  MarketPendingWrite? lastPendingCreate;

  void abandonUncertainWrite(MarketPendingWrite write) {
    if (!_pending.forget(write)) return;
    resultUnknown = false;
    actionError = marketAbandonedWriteWarning;
    _notify();
  }

  Future<void> refreshDetail() async {
    if (detailLoading || acting != null) return;
    final id = openId;
    final pendingWrite = pendingDetail;
    await _loadDetail();
    if (id == null || id != openId || detailFailed || detail == null ||
        pendingWrite == null || pendingWrite != pendingDetail) {
      return;
    }
    final fresh = detail!;
    final raw = fresh['contract'];
    if (raw is! Map || marketNumber(raw['id']) != id) return;
    final row = marketPresentFields(Map<String, Object?>.from(raw));
    final result = marketRequireFreshRejection(
        _checkContractWrite(pendingWrite.operation, pendingWrite.input, row, fresh, pendingWrite.before),
        row, pendingWrite);
    _mergeReadBack(id, row);
    if (result != MarketWriteCheck.unknown) {
      _pending.forget(pendingWrite);
      resultUnknown = needsReconcile;
      actionError = result == MarketWriteCheck.rejected ? 'marketplace.trade_rejected' : null;
    }
    _notify();
  }

  MarketWriteCheck _checkContractWrite(String operation, MarketRow input, MarketRow row,
      MarketRow fresh, MarketRow? before) {
    final rawBefore = before?['contract'];
    final previous = rawBefore is Map ? Map<String, Object?>.from(rawBefore) : null;
    final state = const {'start': 2, 'complete': 3, 'cancel': 4}[operation];
    if (operation == 'start' && row['status'] == 3) return MarketWriteCheck.confirmed;
    if (state != null) return marketCheckFields(row, {'status': state}, previous);
    if (operation == 'apply' || operation == 'quit') {
      return marketCheckFields(row, {'applied': operation == 'apply'}, previous);
    }
    final ref = input['participantRef'];
    if (ref != null && (operation == 'remove' || operation == 'review')) {
      MarketRow? person(MarketRow? data) {
        final page = data?['participants'];
        return page is Map ? marketRows(page['rows'])
            .where((candidate) => candidate['reference'] == ref).firstOrNull : null;
      }
      final prior = person(before), current = person(fresh);
      if (operation == 'review' && current != null) {
        return marketCheckFields(current, {'reviewedByCreator': true}, prior);
      }
      if (operation == 'remove' && prior != null) {
        final page = fresh['participants'];
        final total = page is Map ? marketNumber(page['total']) : null;
        if (current == null && page is Map && total != null && total <= marketRows(page['rows']).length) {
          return MarketWriteCheck.confirmed;
        }
        const active = [1, 3, 4, 5];
        if (active.contains(prior['status']) && const [2, 6].contains(current?['status'])) {
          return MarketWriteCheck.confirmed;
        }
      }
    }
    if (operation == 'review' && fresh['me'] is Map) {
      return marketCheckFields(Map<String, Object?>.from(fresh['me'] as Map),
          {'reviewedByParticipant': true},
          before?['me'] is Map ? Map<String, Object?>.from(before!['me'] as Map) : null);
    }
    return MarketWriteCheck.unknown;
  }

  bool _live(int epoch) => !_disposed && _pending.active && epoch == _epoch;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> loadPublic({bool more = false}) {
    final epoch = _epoch, revision = _listRevision;
    return loadHallPage(
      public,
      (page) => port.contracts('list', {
        'page': page,
        'type': ?type,
        'status': ?status,
        if (keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
      }),
      more: more,
      live: () => _live(epoch),
      notify: _notify,
      merge: (rows, total) => _mergePage(public, rows, total, revision),
    );
  }

  Future<void> filter({String? type, int? status, String? keyword}) {
    this.type = type;
    this.status = status;
    if (keyword != null) this.keyword = keyword;
    return loadPublic();
  }

  Future<void> loadMine(String scope, {bool more = false}) {
    final epoch = _epoch, revision = _listRevision;
    final list = scope == 'participated' ? participated : created;
    return loadHallPage(
      list,
      (page) => port.contracts('mine', {'scope': scope, 'page': page}),
      more: more,
      live: () => _live(epoch),
      notify: _notify,
      merge: (rows, total) => _mergePage(list, rows, total, revision),
    );
  }

  Future<void> open(int id) async {
    openId = id;
    detail = null;
    actionError = null;
    await _loadDetail();
  }

  void close() {
    openId = null;
    detail = null;
    actionError = null;
    _notify();
  }

  Future<void> _loadDetail() async {
    final id = openId;
    if (id == null) return;
    final epoch = _epoch, read = ++_detailRead;
    detailLoading = true;
    detailFailed = false;
    _notify();
    try {
      final data = await port.contracts('detail', {'id': id});
      if (!_live(epoch) || openId != id || read != _detailRead) return;
      detail = data;
    } on Object {
      if (!_live(epoch) || openId != id || read != _detailRead) return;
      detailFailed = true;
    } finally {
      if (_live(epoch) && openId == id && read == _detailRead) {
        detailLoading = false;
        _notify();
      }
    }
  }

  /// apply / quit / start / complete / cancel / dispute / review on the open
  /// contract, or create (with `contract`). True when SCM confirmed.
  Future<bool> act(String operation, [MarketRow input = const {}, Duration? createDuration]) =>
      AutomaticUpdateGuard.instance.write(false, () => _act(operation, input, createDuration));

  Future<bool> _act(String operation, MarketRow input, Duration? createDuration) async {
    if (_disposed || !_pending.active || acting != null) return false;
    final create = operation == 'create';
    final epoch = _epoch, target = create ? 0 : openId ?? 0;
    if (!create && target <= 0) return false;
    final before = detail;
    final draft = input['contract'] is Map ? Map<String, Object?>.from(input['contract'] as Map) : <String, Object?>{};
    final signature = create && createDuration != null
        ? {'contract': {
            for (final entry in draft.entries)
              if (entry.key != 'expireTime') entry.key: entry.value,
            'expiryDuration': createDuration.inSeconds,
          }}
        : input;
    final attempt = MarketPendingWrite(operation, signature, before,
        target: create ? null : '$target',
        knownIds: created.rows.map((row) => marketEntityId(row['id'])).nonNulls.toSet(),
        completeBaseline: created.page > 0 && !created.more && !created.failed,
        expectedCreate: create ? draft : const {});
    final previous = [..._pending.writes, ..._pending.inFlight].where((write) =>
        create ? write.matches(operation, signature) : write.target == '$target').firstOrNull;
    if (create) lastPendingCreate = null;
    if (previous != null) {
      if (create) lastPendingCreate = previous;
      resultUnknown = true;
      actionError = marketPreviousWritePending;
      _notify();
      return false;
    }
    _pending.inFlight.add(attempt);
    acting = operation;
    resultUnknown = false;
    actionError = null;
    if (create) {
      _putCreated(_pendingId, {
        ...draft, 'id': _pendingId, 'mine': true, 'status': 1, 'taken': 0,
        'applications': 0, 'pending': true,
      });
    }
    _notify();
    var confirmed = false;
    String? failure;
    try {
      final data = await port.contracts(operation, {
        ...input,
        if (!create) 'id': target,
      });
      final createdId = marketNumber(data['id'])?.toInt();
      confirmed = create ? createdId != null && createdId > 0 : data['confirmed'] == true;
      if (!_live(epoch)) return false;
      if (!confirmed) {
        actionError = failure = 'marketplace.unavailable';
      } else {
        onReceipt?.call(data);
        final id = create ? createdId! : target;
        if (create) {
          for (final pending in pendingCreates) {
            pending.knownIds.add('$id');
          }
          _putCreated(_pendingId, null);
          _putCreated(id, {
            ...draft, 'id': id, 'mine': true, 'status': 1, 'taken': 0, 'replaces': _pendingId,
            'applications': 0, 'attention': true, 'attentionComplete': true,
          });
        } else {
          _applyContract(id, operation, input);
        }
        final mutation = _mutations[id] = ++_mutation;
        unawaited(_reconcile(id, epoch, mutation, operation, input));
      }
    } on Object catch (error) {
      failure = marketplaceFailureCode(error);
      if (_live(epoch)) actionError = failure;
    } finally {
      final current = _pending.inFlight.remove(attempt);
      final uncertain = !confirmed && !const {
        ...marketplacePreflightFailures,
        'marketplace.busy', 'marketplace.trade_rejected',
        'marketplace.forbidden', 'marketplace.sign_in_required',
      }.contains(failure);
      if (current && _pending.active && uncertain) _pending.record(attempt);
      if (_live(epoch)) {
        if (create) _putCreated(_pendingId, null);
        resultUnknown = uncertain;
        if (create && uncertain) lastPendingCreate = attempt;
        acting = null;
        _notify();
      }
    }
    return confirmed;
  }

  Future<bool> inspectUnknownCreate([MarketPendingWrite? selected]) async {
    final write = selected ?? pendingCreates.firstOrNull;
    if (write == null || !pendingCreates.contains(write) || acting != null || created.loading) return false;
    final epoch = _epoch;
    await loadMine('created');
    if (!_live(epoch) || created.failed || !pendingCreates.contains(write) || _pending.inFlight.isNotEmpty) {
      return false;
    }
    final found = write.uniqueCreated(created.rows, 'id',
        (row) => write.matchesCreatedContract(row) &&
            !pendingCreates.any((other) => other != write && other.matchesCreatedContract(row)));
    if (found == null) return false;
    _pending.forget(write);
    for (final pending in pendingCreates) {
      pending.knownIds.add(found['id'].toString());
    }
    resultUnknown = false;
    actionError = null;
    _notify();
    return true;
  }

  void _merge(MarketRecordList list, int id, MarketRow? row, {bool insert = false}) {
    final previous = list.rows;
    list.rows = marketMergeRow(previous, 'id', id, row, insert: insert);
    list.total = (list.total + list.rows.length - previous.length).clamp(0, 1 << 31);
    final edits = _listEdits.putIfAbsent(list, () => {});
    edits[id] = (++_listRevision, row, insert || edits[id]?.$3 == true);
  }

  (List<MarketRow>, int) _mergePage(MarketRecordList list, List<MarketRow> read, int total, int revision) {
    final seen = <Object>{};
    var rows = read.where((row) => seen.add(row['id'] ?? row)).toList();
    for (final entry in _listEdits[list]?.entries ?? const <MapEntry<int, (int, MarketRow?, bool)>>[]) {
      final (updated, row, insert) = entry.value;
      if (updated <= revision && row?['pending'] != true) continue;
      final before = rows.length;
      rows = marketMergeRow(rows, 'id', entry.key, row, insert: insert);
      total = (total + rows.length - before).clamp(0, 1 << 31);
    }
    return (rows, total);
  }

  bool _matchesPublic(MarketRow row) =>
      (type == null || row['type'] == type) &&
      (status == null || row['status'] == status) &&
      (keyword.trim().isEmpty ||
          '${row['title'] ?? ''}'.toLowerCase().contains(keyword.trim().toLowerCase()));

  void _putCreated(int id, MarketRow? row) {
    _merge(created, id, row, insert: true);
    _merge(public, id, row != null && _matchesPublic(row) ? row : null, insert: true);
  }

  void _applyContract(int id, String operation, MarketRow input) {
    final opened = openId == id ? detail : null;
    final previous = opened?['contract'] is Map
        ? Map<String, Object?>.from(opened!['contract'] as Map)
        : [...created.rows, ...participated.rows, ...public.rows]
            .where((row) => row['id'] == id).firstOrNull;
    if (previous == null) return;
    final people = opened?['participants'] is Map
        ? Map<String, Object?>.from(opened!['participants'] as Map) : null;
    final participants = marketRows(people?['rows']);
    final total = marketNumber(people?['total']);
    final me = opened?['me'] is Map ? Map<String, Object?>.from(opened!['me'] as Map) : null;
    final ref = input['participantRef'];
    final removed = ref == null ? null : participants.where((row) => row['reference'] == ref).firstOrNull;
    final newStatus = const {'start': 2, 'complete': 3, 'cancel': 4}[operation];
    final count = marketNumber(previous['taken'])?.toInt();
    final applications = marketNumber(previous['applications'])?.toInt();
    final applying = operation == 'apply', quitting = operation == 'quit';
    final reviewing = operation == 'review', removing = operation == 'remove';
    final person = removing ? removed : me;
    final wasAccepted = const [3, 4, 5].contains(person?['status']);
    final row = {
      ...previous,
      'status': ?newStatus,
      if (applying || quitting) 'applied': applying,
      if (applying || quitting) 'myStatus': applying ? 1 : null,
      if (applying && applications != null) 'applications': applications + 1,
      if ((quitting || removing) && wasAccepted && count != null)
        'taken': (count - 1).clamp(0, count),
    };
    final state = row['status'];
    row['attention'] = row['mine'] == true &&
        (state == 1 || state == 2 && (marketNumber(row['taken']) ?? 0) > 0);
    _merge(public, id, _matchesPublic(row) ? row : null);
    _merge(created, id, row);
    _merge(participated, id, quitting ? null : row, insert: applying);
    if (opened == null) return;
    _detailRead++;
    detailLoading = false;
    detail = {
      ...opened,
      'contract': row,
      if (applying) 'me': {...?me, 'status': 1},
      if (quitting) 'me': null,
      if (reviewing && me != null && row['mine'] != true)
        'me': {...me, 'reviewedByParticipant': true},
      if (people != null && ref != null && (removing || reviewing))
        'participants': {
          ...people,
          'rows': marketMergeRow(participants, 'reference', ref, removing ? null : {
            if (row['mine'] == true) 'reviewedByCreator': true
            else 'reviewedByParticipant': true,
          }),
          if (removing && removed != null && total != null)
            'total': (total - 1).clamp(0, total),
        },
    };
  }

  void _mergeReadBack(int id, MarketRow row) {
    final listed = public.rows.where((entry) => entry['id'] == id).firstOrNull;
    _merge(public, id, _matchesPublic({...?listed, ...row}) ? row : null);
    _merge(created, id, row);
    _merge(participated, id, row['applied'] == false ? null : row);
  }

  Future<void> _reconcile(int id, int epoch, int mutation, String operation, MarketRow input) async {
    try {
      final data = await port.contracts('detail', {'id': id});
      if (!_live(epoch) || _mutations[id] != mutation || data['contract'] is! Map) return;
      final row = Map<String, Object?>.from(data['contract'] as Map);
      if (marketNumber(row['id']) != id) return;
      final expected = const {'start': 2, 'complete': 3, 'cancel': 4}[operation];
      if (expected != null && (marketNumber(row['status']) ?? expected) < expected) return;
      if (operation == 'apply' && row['applied'] == false ||
          operation == 'quit' && row['applied'] == true) {
        return;
      }
      if (operation == 'remove' && data['participants'] is Map) {
        final people = data['participants'] as Map;
        if (marketRows(people['rows']).any((person) =>
            person['reference'] == input['participantRef'] &&
            const [1, 3, 4, 5].contains(person['status']))) {
          return;
        }
      }
      _mergeReadBack(id, row);
      if (openId == id) {
        _detailRead++;
        detail = data;
        detailLoading = detailFailed = false;
      }
      _notify();
    } on Object {
      // Keep the confirmed local change.
    }
  }

  /// A new account starts empty.
  void reset() {
    _epoch++;
    _mutations.clear();
    _listEdits.clear();
    for (final list in [public, created, participated]) {
      clearHallList(list);
    }
    openId = null;
    detail = null;
    detailLoading = detailFailed = false;
    acting = actionError = null;
    resultUnknown = false;
    _pending.clear();
    lastPendingCreate = null;
    _notify();
  }

  @override
  void dispose() {
    _releaseUpdateGuard();
    _disposed = true;
    _pending.removeListener(_notify);
    super.dispose();
  }
}

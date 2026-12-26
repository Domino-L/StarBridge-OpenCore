import 'dart:async';
import 'dart:collection';

import '../common/management_member_table.dart';
import '../common/member_roster_reader.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_members_models.dart';
import 'official_fleet_members_port.dart';

class FleetManagementDirectory
    extends ManagementDirectory<OfficialFleetMember> {
  FleetManagementDirectory(
    this.summary,
    this.port,
    this.source,
    this.onFailure,
  ) {
    _invalidations = port.invalidations.listen((_) => invalidate());
    roster = MemberRosterReader(100, _fetch, (m) => m.memberRef, rosterChanged);
  }
  Future<RosterPage<OfficialFleetMember>> _fetch(int offset) async {
    final query = OfficialFleetMemberDirectoryQuery(
      sourceRef: source,
      pageNumber: offset ~/ 100 + 1,
      pageSize: 100,
    );
    final result = await summary!.readSummaryPage(query);
    final q = result.query;
    if (result.availability !=
            OfficialFleetMemberDirectoryAvailability.available ||
        q.sourceRef != source ||
        q.search.isNotEmpty ||
        q.filter != OfficialFleetMemberFilter.all ||
        q.pageNumber != query.pageNumber ||
        q.pageSize != 100 ||
        result.totalCount == null ||
        result.totalPages == null ||
        (query.pageNumber < result.totalPages! &&
            result.members.length != 100)) {
      throw const FormatException();
    }
    return (
      members: result.members,
      total: result.totalCount!,
      next: query.pageNumber < result.totalPages! ? offset + 100 : null,
    );
  }

  late final StreamSubscription<void> _invalidations;
  @override
  void dispose() {
    unawaited(_invalidations.cancel());
    super.dispose();
  }

  final selectedEpochs = <String, String>{};
  @override
  void toggle(String ref) {
    selectedEpochs.remove(ref);
    final epoch = observed[ref]?['membershipEpoch'];
    if (!selected.contains(ref) &&
        epoch is String &&
        epoch.isNotEmpty &&
        !errors.contains(ref)) {
      selectedEpochs[ref] = epoch;
    }
    super.toggle(ref);
  }

  @override
  void deselect() {
    selectedEpochs.clear();
    super.deselect();
  }

  @override
  void leave() {
    selectedEpochs.clear();
    super.leave();
  }

  @override
  void syncSelection(
    Map<String, OfficialFleetMember> rows, {
    required bool complete,
  }) {
    super.syncSelection(rows, complete: complete);
    selectedEpochs.removeWhere((ref, _) => !selected.contains(ref));
  }

  Future<String?> verifyMember(
    OfficialFleetMember original,
    bool Function() active,
  ) async {
    final epoch = generation;
    int offset = 0;
    int? totalCount;
    while (active() && generation == epoch) {
      final chunk = await _fetch(offset);
      if (!active() ||
          generation != epoch ||
          totalCount != null && totalCount != chunk.total) {
        return 'unverified';
      }
      totalCount = chunk.total;
      final matches = chunk.members.where(
        (m) => m.memberRef == original.memberRef,
      );
      if (matches.isNotEmpty) {
        final m = matches.single;
        if (m.isSelf) return 'self';
        if (m.officialFleetRoleEditable == false) return 'denied';
        if (m.officialFleetRoleEditable != true) return 'unverified';
        if (m.gameId != original.gameId ||
            m.officialRankName != original.officialRankName ||
            m.officialRankValue != original.officialRankValue) {
          return 'memberChanged';
        }
        return null;
      }
      if (chunk.next == null) {
        return offset + chunk.members.length == chunk.total
            ? 'missingMember'
            : 'unverified';
      }
      offset = chunk.next!;
    }
    return 'unverified';
  }

  final _held = <String, GovernanceRow>{};
  final _scheduled = <String>{};
  @override
  void rosterChanged() {
    if (!closed && visible && local) {
      total = roster!.total;
      for (final ref in roster!.items.keys) {
        if (_scheduled.add(ref)) _queue.add(ref);
      }
      pump();
    }
    super.rosterChanged();
  }

  @override
  void visibility(bool value) {
    super.visibility(value);
    if (value) {
      observed.addAll(_held);
      _held.clear();
      pump();
      if (!local) notifyListeners();
    }
  }

  final OfficialFleetMembersSummaryPort? summary;
  final OfficialFleetGovernanceManagementPort port;
  final String source;
  final Future<void> Function() onFailure;
  final observed = <String, GovernanceRow>{};
  final errors = <String>{};
  final _queue = Queue<String>();
  // Dialog reads share the same three physical permits and have priority over
  // queued background observations. Never release one merely on a page turn.
  final _waiting = Queue<Completer<void>>();
  int _active = 0;

  Future<GovernanceRow> readBinding(
    String ref, {
    bool Function()? active,
  }) async {
    final epoch = generation;
    if (_active >= 3) {
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
    } else {
      _active++;
    }
    try {
      if (closed || epoch != generation || active?.call() == false) {
        throw const FormatException();
      }
      final result = await port.read('readMemberRoles', source, {
        'targetRef': ref,
      });
      if (epoch != generation || result['targetRef'] != ref) {
        throw const FormatException();
      }
      return result;
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _active--;
        pump();
      }
    }
  }

  int? total;
  bool _authorized = true;
  @override
  void invalidate() {
    _authorized = false;
    super.invalidate();
  }

  @override
  bool get available => _authorized && summary != null;
  @override
  void reset() {
    _queue.clear();
    _held.clear();
    _scheduled.clear();
    observed.clear();
    errors.clear();
    total = null;
  }

  @override
  Future<({List<OfficialFleetMember> members, int pages})> read(
    int epoch,
  ) async {
    final result = await summary!.readSummaryPage(
      OfficialFleetMemberDirectoryQuery(
        sourceRef: source,
        search: search,
        pageNumber: page,
        pageSize: size,
      ),
    );
    if (epoch != generation ||
        result.availability !=
            OfficialFleetMemberDirectoryAvailability.available ||
        result.totalPages == null ||
        result.query.sourceRef != source ||
        result.query.pageNumber != page ||
        result.query.pageSize != size ||
        result.query.search != search) {
      throw const FormatException();
    }
    total = result.totalCount;
    return (members: result.members, pages: result.totalPages!);
  }

  @override
  void pageReady() {
    _scheduled.addAll(members.map((m) => m.memberRef));
    _queue.addAll(_scheduled);
    pump();
  }

  // Active slots survive a generation change until the physical reads finish.
  void pump() {
    while (visible && !closed && _active < 3 && _queue.isNotEmpty) {
      unawaited(_observe(_queue.removeFirst(), generation));
    }
  }

  Future<void> _observe(String ref, int epoch) async {
    try {
      final row = await readBinding(ref);
      if (epoch != generation) return;
      if (!visible) {
        _held[ref] = row;
        return;
      }
      observed[ref] = row;
    } on Object {
      if (epoch == generation && !visible) {
        _queue.addFirst(ref);
        return;
      }
      if (epoch == generation && errors.add(ref) && errors.length == 1) {
        unawaited(onFailure());
      }
    } finally {
      if (epoch == generation && visible) {
        if (local && (filters.roles.isNotEmpty || wholeSort == 'roles')) {
          project();
        }
        notifyListeners();
      }
    }
  }
}

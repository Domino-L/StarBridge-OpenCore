import 'official_fleet_members_models.dart';
import 'official_fleet_members_port.dart';
import 'official_fleet_members_query.dart';

bool isOfficialFleetSummaryPage(OfficialFleetMemberDirectoryQuery query) =>
    query.search.isEmpty &&
    query.filter == OfficialFleetMemberFilter.all &&
    query.pageNumber == 1 &&
    query.pageSize == 50;

/// One bounded pass; directory reconciliation can run between summary pages.
Future<void> readOfficialFleetSummary({
  required OfficialFleetMembersPort port,
  required OfficialFleetMemberDirectoryQuery query,
  required bool Function() current,
  required Future<(bool, OfficialFleetMemberDirectorySnapshot?, DateTime?)>
  Function()
  reconcile,
  required DateTime Function() now,
  required void Function() clear,
  required void Function(OfficialFleetMemberDirectorySnapshot) retainFailure,
  required void Function(
    List<OfficialFleetMember>,
    Map<String, DateTime>,
    OfficialFleetMemberDirectorySnapshot,
    DateTime,
    int,
  )
  publish,
  OfficialFleetMemberDirectorySnapshot? first,
  DateTime? readAt,
}) async {
  final root = OfficialFleetMemberDirectoryQuery(sourceRef: query.sourceRef);

  final read = switch (port) {
    OfficialFleetMembersSummaryPort summary => summary.readSummaryPage,
    _ => port.read,
  };

  try {
    final initial = await reconcile();
    if (!current() || !initial.$1) return;
    if (initial.$2 != null) {
      first = initial.$2;
      readAt = initial.$3;
    }
    final readsRoot = first == null;
    first ??= await read(root);
    if (!current()) return;
    if (!sameOfficialFleetMembersQuery(first.query, root)) {
      clear();
      return;
    }
    if (!first.runtimeCapabilities.presence) {
      retainFailure(first);
      return;
    }
    var firstReadAt = readAt ?? now().toUtc();
    final rows = {for (final row in first.members) row.memberRef: row};
    final pageReads = {
      for (final row in first.members) row.memberRef: firstReadAt,
    };
    final pages = first.totalPages ?? 1;
    // Replacement is atomic: remove the old first page before checking the
    // new rows against the other pages. Never restart this paging pass.
    Future<bool> checkpoint() async {
      final result = await reconcile();
      if (!current() || !result.$1) return false;
      final replacement = result.$2;
      if (replacement == null) return true;
      final oldFirst = first!;
      final oldRefs = oldFirst.members.map((row) => row.memberRef).toSet();
      if (!sameOfficialFleetMembersQuery(replacement.query, root) ||
          !replacement.runtimeCapabilities.presence ||
          replacement.totalCount != oldFirst.totalCount ||
          replacement.totalPages != oldFirst.totalPages ||
          replacement.members.any(
            (row) =>
                rows.containsKey(row.memberRef) &&
                !oldRefs.contains(row.memberRef),
          )) {
        clear();
        return false;
      }
      for (final ref in oldRefs) {
        rows.remove(ref);
        pageReads.remove(ref);
      }
      first = replacement;
      firstReadAt = result.$3 ?? now().toUtc();
      for (final row in replacement.members) {
        rows[row.memberRef] = row;
        pageReads[row.memberRef] = firstReadAt;
      }
      return true;
    }

    if (readsRoot && !await checkpoint()) return;
    // Keep the same page budget as the host overlay reader.
    for (var page = 2; page <= pages && page <= 256; page++) {
      final request = root.copyWith(pageNumber: page);
      final next = await read(request);
      if (!current()) return;
      if (next.availability !=
          OfficialFleetMemberDirectoryAvailability.available) {
        retainFailure(next);
        return;
      }
      if (!next.runtimeCapabilities.presence ||
          !sameOfficialFleetMembersQuery(next.query, request) ||
          next.totalCount != first!.totalCount ||
          next.totalPages != pages ||
          next.members.any((row) => rows.containsKey(row.memberRef))) {
        clear();
        return;
      }
      final pageReadAt = now().toUtc();
      for (final row in next.members) {
        rows[row.memberRef] = row;
        pageReads[row.memberRef] = pageReadAt;
      }
      if (!await checkpoint()) return;
    }

    publish(
      List.unmodifiable(rows.values),
      Map.unmodifiable(pageReads),
      first!,
      firstReadAt,
      pages,
    );
  } on Object {
    if (current()) clear();
  }
}

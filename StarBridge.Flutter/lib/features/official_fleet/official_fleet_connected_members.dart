import 'official_fleet_members_models.dart';

typedef FleetPageParser = OfficialFleetMemberDirectorySnapshot Function(
  Map<String, Object?> payload,
  OfficialFleetMemberDirectoryQuery query, {
  bool runtime,
});

/// Each frame stays within the existing bridge budget, including inline avatars.
/// All pages must belong to one Host read and one connected version.
Future<Map<String, Object?>?> readConnectedFleetPages(
  String source,
  Future<Map<String, Object?>> Function(Map<String, Object?>) request,
) async {
  final first = await request({'schemaVersion': 1, 'sourceRef': source});
  if (first['availability'] != 'available') return null;
  final total = first['totalCount'], reference = first['readRef'];
  if (total is! int ||
      total < 0 ||
      total > 10000 ||
      reference is! String ||
      first['offset'] != 0 ||
      first['members'] is! List) {
    return null;
  }
  final rows = <Object?>[];
  var page = first;
  while (true) {
    final batch = page['members'];
    final offset = rows.length;
    if (page['schemaVersion'] != 1 ||
        page['sourceRef'] != source ||
        page['availability'] != 'available' ||
        page['readRef'] != reference ||
        page['version'] != first['version'] ||
        page['totalCount'] != total ||
        page['onlineCount'] != first['onlineCount'] ||
        page['inGameCount'] != first['inGameCount'] ||
        page['awayCount'] != first['awayCount'] ||
        page['offset'] != offset ||
        batch is! List ||
        batch.length > 100 ||
        batch.length != (total - offset).clamp(0, 100)) {
      return null;
    }
    rows.addAll(batch);
    if (rows.length == total) {
      return page['nextOffset'] == null ? {...first, 'members': rows} : null;
    }
    if (page['nextOffset'] != rows.length) return null;
    page = await request({
      'schemaVersion': 1,
      'sourceRef': source,
      'readRef': reference,
      'offset': rows.length,
    });
  }
}

/// Host-resolved identities only; no SCM member IDs cross this boundary.
final class OfficialFleetConnectedMembers {
  OfficialFleetConnectedMembers(
    this.rows,
    this.members,
    this.onlineCount,
    this.inGameCount,
  );
  final List<Map<String, Object?>> rows;
  final List<OfficialFleetMember> members;
  final int onlineCount, inGameCount;

  static OfficialFleetConnectedMembers? parse(
    Map<String, Object?> payload,
    String source,
    FleetPageParser parser,
  ) {
    if (payload['schemaVersion'] != 1 ||
        payload['sourceRef'] != source ||
        payload['availability'] != 'available') {
      return null;
    }
    final raw = payload['members'];
    final online = payload['onlineCount'], playing = payload['inGameCount'];
    final away = payload['awayCount'];
    if (raw is! List ||
        raw.length > 10000 ||
        online is! int ||
        playing is! int ||
        away is! int ||
        online != raw.length ||
        playing < 0 ||
        away < 0 ||
        playing + away > online) {
      return null;
    }
    final rows = <Map<String, Object?>>[];
    for (final row in raw) {
      if (row is! Map) return null;
      rows.add(row.cast<String, Object?>());
    }
    if (rows.map((r) => r['memberRef']).toSet().length != rows.length ||
        rows.any(
          (r) => !const {'online', 'inGame', 'away'}.contains(r['presence']),
        ) ||
        rows.where((r) => r['presence'] == 'inGame').length != playing ||
        rows.where((r) => r['presence'] == 'away').length != away) {
      return null;
    }
    final members = <OfficialFleetMember>[];
    // Reuse the shipped identity/runtime validator without imposing a list cap.
    for (var start = 0; start < rows.length; start += 100) {
      final batch = rows.skip(start).take(100).toList();
      final query = OfficialFleetMemberDirectoryQuery(
        sourceRef: source,
        pageSize: 100,
      );
      members.addAll(
        parser(
          _page(query, batch, batch.length, online, playing),
          query,
          runtime: true,
        ).members,
      );
    }
    return OfficialFleetConnectedMembers(rows, members, online, playing);
  }

  OfficialFleetMemberDirectorySnapshot filtered(
    OfficialFleetMemberDirectoryQuery query,
    FleetPageParser parser,
  ) {
    final search = query.search.toLowerCase();
    final matches = rows
        .where(
          (row) =>
              (query.filter != OfficialFleetMemberFilter.inGame ||
                  row['presence'] == 'inGame') &&
              (row['callsign'] as String).toLowerCase().contains(search),
        )
        .toList();
    final page = matches
        .skip((query.pageNumber - 1) * query.pageSize)
        .take(query.pageSize)
        .toList();
    return attach(
      parser(
        _page(query, page, matches.length, onlineCount, inGameCount),
        query,
        runtime: true,
      ),
    );
  }

  OfficialFleetMemberDirectorySnapshot attach(
    OfficialFleetMemberDirectorySnapshot value,
  ) {
    // The members page read is newer than the r54 identities: where both have
    // the same member, the sidebar uses the page row (identity restrictions).
    final current = {for (final m in value.members) m.memberRef: m};
    return OfficialFleetMemberDirectorySnapshot.available(
      query: value.query,
      members: value.members,
      totalCount: value.totalCount,
      totalPages: value.totalPages,
      onlineCount: onlineCount,
      inGameCount: inGameCount,
      coverage: value.coverage,
      runtimeCapabilities: const OfficialFleetMemberRuntimeCapabilities.all(),
      supportedFilters: OfficialFleetMemberFilter.values.toSet(),
      connectedMembers: [for (final m in members) current[m.memberRef] ?? m],
    );
  }

  Map<String, Object?> overlay(Map<String, Object?> page) {
    final connected = {for (final row in rows) row['memberRef']: row};
    return {
      ...page,
      'schemaVersion': 2,
      'onlineCount': onlineCount,
      'inGameCount': inGameCount,
      'supportedFilters': ['all', 'online', 'inGame'],
      'runtimeCapabilities': _capabilities,
      'members': [
        for (final raw in page['members'] as List)
          _overlayRow((raw as Map).cast<String, Object?>(), connected),
      ],
    };
  }

  static Map<String, Object?> _overlayRow(
    Map<String, Object?> row,
    Map<Object?, Map<String, Object?>> connected,
  ) {
    final live = connected[row['memberRef']];
    // A current directory restriction wins over an earlier connected identity.
    final linked =
        row['identityState'] == 'starBridge' ||
        row['identityState'] == 'callsignModerated';
    if (!linked) {
      return {
        ...row,
        'presence': row['identityState'] == 'unavailable'
            ? 'unknown'
            : 'offline',
        for (final field in ['server', 'ship', 'location'])
          field: {
            'state': row['identityState'] == 'unavailable'
                ? 'unknown'
                : 'notInGame',
          },
      };
    }
    return {
      // Identity, avatar and profile entry stay with the current directory
      // row; r54 only contributes presence, server, ship and location.
      ...row,
      'officialRankName': row['officialRankName'],
      'presence': live?['presence'] ?? 'offline',
      for (final field in ['server', 'ship', 'location'])
        field: live?[field] ?? {'state': 'notInGame'},
      // These fields belong to the former runtime observation, not r54.
      'serverRegion': null, 'hasServerSession': null,
      'locationHiddenReason': null, 'arrivalTargetCode': null,
      'arrivalPending': false, 'lastOnlineDays': null,
    };
  }
}

const _capabilities = {
  'presence': true,
  'server': true,
  'ship': true,
  'location': true,
  'onlineCount': true,
  'inGameCount': true,
};

Map<String, Object?> _page(
  OfficialFleetMemberDirectoryQuery query,
  List<Map<String, Object?>> rows,
  int total,
  int online,
  int playing,
) => {
  'schemaVersion': 2,
  'sourceRef': query.sourceRef,
  'search': query.search,
  'filter': query.filter.name,
  'pageNumber': query.pageNumber,
  'pageSize': query.pageSize,
  'totalCount': total,
  'totalPages': total == 0 ? 1 : (total / query.pageSize).ceil(),
  'coverage': 'scmRegisteredMembers',
  'supportedFilters': ['all', 'online', 'inGame'],
  'runtimeCapabilities': _capabilities,
  'onlineCount': online,
  'inGameCount': playing,
  'members': rows,
};

OfficialFleetMemberDirectoryProjection connectedFleetSummary(
  OfficialFleetMemberDirectorySnapshot snapshot,
  DateTime? readAt,
) => OfficialFleetMemberDirectoryProjection.fromSnapshot(
  OfficialFleetMemberDirectorySnapshot.available(
    query: OfficialFleetMemberDirectoryQuery(
      sourceRef: snapshot.query.sourceRef,
    ),
    members: snapshot.connectedMembers!,
    totalCount: snapshot.connectedMembers!.length,
    totalPages: 1,
    onlineCount: snapshot.onlineCount,
    inGameCount: snapshot.inGameCount,
    coverage: snapshot.coverage,
    runtimeCapabilities: snapshot.runtimeCapabilities,
    connectedMembers: snapshot.connectedMembers,
  ),
  lastReadAtUtc: readAt,
  presenceWasShown: true,
);

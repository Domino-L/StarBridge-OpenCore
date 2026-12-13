import 'dart:math';

import '../bridge/activity_protocol.dart';

/// The menu only gets aliases scoped to its current activity reference.
final class MenuActivityMembers {
  // A newly opened scope must reject cursors from any earlier relay instance.
  late final String _cursorNamespace = _newCursorNamespace();
  final _aliases = <String, String>{};
  final _ids = <String, String>{};
  final _eventCursors = <(String, String), String>{};
  final _eventAliases = <(String, String), String>{};

  String _newCursorNamespace() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  String _alias(String id) => _aliases.putIfAbsent(id, () {
    final alias = 'member-${_aliases.length + 1}';
    _ids[alias] = id;
    return alias;
  });

  Map<String, Object?> response(String method, Map<String, Object?> body) {
    if (method == 'organizationActivities.read') return _events(body);
    if (body['activities'] case final Map activities
        when activityEventWrites.contains(method)) {
      return {
        ...body,
        'activities': _events(activities.cast<String, Object?>()),
      };
    }
    if (method != activityPermissionRead && method != activityPermissionSave) {
      return body;
    }
    final direct = body['editableMemberIds'] is List;
    final fields = direct ? body : body['activityPermissions'];
    if (fields is! Map || fields['editableMemberIds'] is! List) return body;
    final permission = fields.cast<String, Object?>();
    final ids = (permission['editableMemberIds'] as List)
        .whereType<String>()
        .toSet();
    Map<String, Object?> row(Map input) => {
      ...input.cast<String, Object?>(),
      'activityMemberRef': ids.contains(input['memberId'])
          ? _alias(input['memberId'] as String)
          : null,
    };
    final projected = {
      ...permission,
      'editableMemberIds': [for (final id in ids) _alias(id)],
      'editableMembers': [
        for (final input
            in (permission['editableMembers'] as List? ?? const [])
                .whereType<Map>())
          row(input),
      ],
      'memberOverrides': [
        for (final input
            in (permission['memberOverrides'] as List? ?? const [])
                .whereType<Map>())
          row(input),
      ],
    };
    return direct ? projected : {...body, 'activityPermissions': projected};
  }

  Map<String, Object?> _events(Map<String, Object?> body) {
    final organizations = body['organizations'];
    if (organizations is! List) return body;
    return {
      ...body,
      'organizations': [
        for (final organization in organizations)
          if (organization is Map && organization['events'] is List)
            {
              ...(Map<String, Object?>.from(organization)
                ..remove('eventIdentityEpochs')),
              'events': [
                for (final event
                    in (organization['events'] as List).whereType<Map>())
                  _event(event),
              ],
            }
          else
            organization,
      ],
    };
  }

  Map<String, Object?> _event(Map event) {
    final result = Map<String, Object?>.from(event)
      ..remove('authorAccountId')
      ..remove('goingAccountIds')
      ..remove('declinedAccountIds')
      ..remove('declinedDisplayNames');
    final id = result['eventId'], next = result['nextGoingAfter'];
    if (id is String && next is String) {
      final alias = _eventAliases.putIfAbsent((
        id,
        next,
      ), () => 'event-page-$_cursorNamespace-${_eventAliases.length + 1}');
      _eventCursors[(id, alias)] = next;
      result['nextGoingAfter'] = alias;
    }
    return result;
  }

  Map<String, Object?>? command(String method, Map<String, Object?> body) {
    if (method == 'organizationActivities.read' &&
        body.containsKey('eventGoingPage')) {
      final page = body['eventGoingPage'];
      if (page is! Map) return null;
      final id = page['eventId'], alias = page['afterAccountId'];
      if (id is! String || alias is! String) return null;
      final cursor = _eventCursors[(id, alias)];
      if (cursor == null) return null;
      return {
        ...body,
        'eventGoingPage': {'eventId': id, 'afterAccountId': cursor},
      };
    }
    if (method != activityPermissionSave) return body;
    final fields = body['activityPermissions'];
    if (fields is! Map || fields['memberOverrides'] is! List) return null;
    final rows = <Map<String, Object?>>[];
    for (final row in fields['memberOverrides'] as List) {
      if (row is! Map ||
          row['memberId'] is! String ||
          row['allowed'] is! bool) {
        return null;
      }
      final id = _ids[row['memberId']];
      if (id == null) return null;
      rows.add({'memberId': id, 'allowed': row['allowed']});
    }
    return {
      ...body,
      'activityPermissions': {
        ...fields.cast<String, Object?>(),
        'memberOverrides': rows,
      },
    };
  }
}

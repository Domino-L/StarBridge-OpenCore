import '../../platform/bridge/activity_protocol.dart';
import 'organization_event.dart';
import 'organization_poll.dart';

bool hasActivityEventsFeature(Map<String, Object?> body) {
  final features = body['features'];
  return features is List && features.contains('events');
}

(List, bool) readActivityResponseHeader(Map<String, Object?> body) {
  final rows = body['organizations'], full = body['complete'];
  if (rows is! List || full is! bool) {
    throw const FormatException('Invalid organizations');
  }
  return (rows, full);
}

Map? findActivityOrganizationRow(Object? rows, ActivityOrganization target) {
  if (rows is List) {
    for (final row in rows.whereType<Map>()) {
      if (row['scopeType'] == target.type && row['scopeId'] == target.id) {
        return row;
      }
    }
  }
  return null;
}

PollPage readActivityPollPage(
  Map<String, Object?> data,
  ActivityOrganization target,
  String? profileSourceRef,
) => PollPage.fromWire(
  findActivityOrganizationRow(data['organizations'], target) ?? const {},
  profileSourceRef: profileSourceRef,
  activitySource: data['activitySource'],
);

// Unreadable rows are dropped: the page then shows "not found" as before.
OrganizationEvent? readActivityNoticeRow(
  String? id,
  Map<String, Object?>? row,
) {
  if (id == null || row == null || row['eventId'] != id) return null;
  try {
    return OrganizationEvent.fromWire(row);
  } on Object {
    return null;
  }
}

/// Decodes the selected organization's pages from full and paged reads.
final class OrganizationActivityReadProjection {
  OrganizationActivityReadProjection(this._target, String? profileSourceRef)
    : _profileSourceRef = _target.type == 'OFFICIAL_FLEET'
          ? profileSourceRef
          : null;

  final ActivityOrganization _target;
  final String? _profileSourceRef;

  Map? targetRow(Map<String, Object?> body) =>
      findActivityOrganizationRow(body['organizations'], _target);

  PollPage pollPage(Map<String, Object?> body) =>
      readActivityPollPage(body, _target, _profileSourceRef);

  OrganizationEventPage eventPage(Map<String, Object?> body) =>
      OrganizationEventPage.fromWire(
        targetRow(body) ?? const {},
        profileSourceRef: _profileSourceRef,
        activitySource: body['activitySource'],
      );
}

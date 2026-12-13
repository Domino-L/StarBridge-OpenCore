import '../common/organization_activity_reader.dart';
import 'notification_inbox_controller.dart';

String? activityInboxRoute(String entityId, {String? reference}) {
  final target = activityTargetFromNotification(entityId);
  if (target == null) return null;
  return Uri(
    path: target.type == 'OFFICIAL_FLEET' ? '/fleet' : '/communities',
    queryParameters: {
      'section': 'activities:${target.id}',
      'notice': ?reference,
    },
  ).toString();
}

/// Resolve only an available destination present in the primary inbox.
String? resolveActivityInboxRoute(Iterable<InboxItem> items, String route) {
  for (final item in items) {
    if (!item.available || item.target != 'organization_activities') continue;
    final destination = activityInboxRoute(
      item.actionEntityId,
      reference: item.reference,
    );
    if (destination == route ||
        activityInboxRoute(item.actionEntityId) == route) {
      return route;
    }
  }
  return null;
}

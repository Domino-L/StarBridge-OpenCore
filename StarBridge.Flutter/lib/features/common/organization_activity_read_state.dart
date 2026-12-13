import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';

typedef OrganizationActivityTarget = ActivityOrganization;

OrganizationActivityTarget? activityTargetFromNotification(String value) {
  final colon = value.indexOf(':');
  if (colon < 1 || colon == value.length - 1) return null;
  final type = value.substring(0, colon);
  if (type != 'OFFICIAL_FLEET' && type != 'COMMUNITY') return null;
  return (type: type, id: value.substring(colon + 1));
}

enum OrganizationActivityStatus {
  loading,
  ready,
  unavailable,
  upgrade,
  signIn,
  notAllowed,

  /// The service has no activities for this organisation yet (for example
  /// communities before they move to Hong Kong): the page shows its
  /// "coming soon" rows and reads nothing more.
  notOffered,
}

const _scopeUnsupported = {
  'activities.scopeUnsupported',
  'ACTIVITIES_SCOPE_UNSUPPORTED',
};

bool isActivityScopeUnsupported(String code) =>
    _scopeUnsupported.contains(code);

String activityError(Object error) =>
    error is BridgeClientException ? error.code : '';

bool retryableActivityHistoryError(
  Object error, {
  required bool sessionClosed,
}) =>
    error is BridgeClientException &&
    error.retryable &&
    !sessionClosed &&
    !const {
      'activities.unavailable',
      'ACTIVITIES_UNAVAILABLE',
      'ACTIVITY_AUTHORITY_UNAVAILABLE',
      'activities.upgradeRequired',
      'activities.unauthenticated',
      'ACTIVITIES_UNAUTHENTICATED',
      'account.reauthorization_required',
      'activities.scopeRequired',
      'ACTIVITIES_SCOPE_REQUIRED',
      'ACTIVITY_MEMBERSHIP_REQUIRED',
      'ACTIVITY_FORBIDDEN',
      'activities.staleScope',
      'bridge.stale_generation',
      ..._scopeUnsupported,
    }.contains(error.code);

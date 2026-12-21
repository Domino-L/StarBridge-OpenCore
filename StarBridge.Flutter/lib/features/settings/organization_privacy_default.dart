import 'community_sharing.dart';

/// Equality of the four realtime bits is the only inheritance marker.
bool follows(CommunitySharingScope scope, int defaults) =>
    scope.fields == defaults;

List<CommunitySharingScope> applyDefault(
  int oldDefault,
  int newDefault,
  Iterable<CommunitySharingScope> scopes,
) => [
  for (final scope in scopes)
    follows(scope, oldDefault) ? scope.copyWith(fields: newDefault) : scope,
];

/// Most common complete value, rather than a majority vote per bit.
int majorityDefault(Iterable<CommunitySharingScope> scopes) {
  final counts = <int, int>{};
  for (final scope in scopes) {
    counts.update(scope.fields, (n) => n + 1, ifAbsent: () => 1);
  }
  var best = 0, count = 0;
  var tied = false;
  for (final entry in counts.entries) {
    if (entry.value > count) {
      best = entry.key;
      count = entry.value;
      tied = false;
    } else if (entry.value == count) {
      tied = true;
    }
  }
  return tied ? 0 : best;
}

List<CommunitySharingScope> fillNewOrganizations(
  Iterable<CommunitySharingTarget> targets,
  Iterable<CommunitySharingScope> scopes,
  int defaults,
) => [
  for (final target in targets)
    scopes.where(target.matches).firstOrNull ?? target.choice(fields: defaults),
];

/// Device storage is bound to the current signed-in privacy lease by the port.
abstract interface class OrganizationPrivacyDefaultPort {
  Future<int?> readOrganizationDefault();
  Future<void> writeOrganizationDefault(int fields);
}

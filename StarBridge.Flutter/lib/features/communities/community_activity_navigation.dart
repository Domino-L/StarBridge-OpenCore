import '../../platform/bridge/activity_protocol.dart';
import '../common/organization_activity_reader.dart';
import 'community_bridge_transport.dart';
import 'community_directory_models.dart';
import 'community_workspace_port.dart';

/// Keep the activation tied to the section change and current organization.
Future<void> selectCommunityActivitySection({
  required Object port,
  required bool activity,
  required Future<bool> Function() confirm,
  required bool Function() current,
  required String? Function() code,
  required bool Function() activitySelected,
  required void Function(ActivityOpening?) select,
}) async {
  final session = port is CommunityBridgeTransport ? port.session : null;
  final protocol = session == null ? null : ActivityProtocol.of(session);
  final stamp = protocol?.navigationStamp;
  final targetCode = code();
  if (!await confirm() || !current()) return;
  final opening =
      activity &&
          targetCode != null &&
          code() == targetCode &&
          protocol?.visible == true &&
          protocol?.navigationStamp == stamp
      ? protocol?.opening(
          (type: 'COMMUNITY', id: targetCode),
          current: () =>
              current() && activitySelected() && code() == targetCode,
        )
      : null;
  select(opening);
}

/// Capture the window and connection before resolving the card's opaque ref.
Future<void> Function(bool Function())? communityActivityReprobe(
  Object port,
  CommunityCard card,
) {
  if (port is! CommunityBridgeTransport ||
      port is! CommunityWorkspacePort ||
      !const {'owner', 'member'}.contains(card.relationship)) {
    return null;
  }
  final session = port.session;
  final workspace = port as CommunityWorkspacePort;
  final protocol = ActivityProtocol.of(session);
  if (!protocol.canReprobe) return null;
  final stamp = protocol.navigationStamp;
  return (current) async {
    bool valid() => current() && stamp == protocol.navigationStamp;
    if (!valid()) return;
    final String code;
    try {
      code = (await workspace.readWorkspace(card.targetRef, '', 0)).code;
    } on Object {
      return;
    }
    if (!valid()) return;
    final opening = protocol.opening((
      type: 'COMMUNITY',
      id: code,
    ), current: current);
    if (opening != null) await reprobeOrganizationActivities(session, opening);
  };
}

/// Joined directory cards have opaque references. A workspace read is the
/// existing authorized way to resolve a community code from one of them.
Future<CommunityCard?> findCommunityActivityTarget({
  required String code,
  required CommunityWorkspacePort workspace,
  required Iterable<CommunityCard> Function() cards,
  required bool Function() current,
  required Future<bool> Function() confirmLeave,
  required Future<void> Function() prepare,
  required String? Function() nextCursor,
  required Future<void> Function() refreshNext,
}) async {
  if (!await confirmLeave() || !current()) return null;
  await prepare();
  final checked = <String>{};
  while (current()) {
    for (final card in cards()) {
      if (!current()) return null;
      if (card.displayOnly ||
          !const {'owner', 'member'}.contains(card.relationship) ||
          !checked.add(card.key)) {
        continue;
      }
      try {
        final page = await workspace.readWorkspace(card.targetRef, '', 0);
        if (!current()) return null;
        if (page.code.toUpperCase() == code.toUpperCase()) return card;
      } on Object {
        if (!current()) return null;
      }
    }
    final cursor = nextCursor();
    if (!current() || cursor == null) return null;
    await refreshNext();
    if (nextCursor() == cursor) return null;
  }
  return null;
}

import 'package:flutter/material.dart';

import '../../platform/bridge/activity_protocol.dart';
import '../composition/app_composition.dart';
import '../composition/room_invitation_navigation.dart';
import '../composition/social_window_actions.dart';
import '../feature_registry.dart';
import '../routing/destination_section.dart';
import '../routing/room_invitation_destination.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import 'shell_navigation_controller.dart';

typedef SelectInboxDestination = Future<void> Function(
  FeatureDescriptor destination,
  NavigationInteraction interaction, {
  required VoidCallback onSelected,
  DestinationLeaveGuard? sameDestinationGuard,
  bool Function()? destinationCurrent,
});

final class ShellInboxNavigation {
  bool _openingRoomInvitation = false;

  Future<void> open(
    BuildContext context,
    AppComposition composition,
    String route, {
    required bool Function() isCurrent,
    required bool Function(FeatureDescriptor) isSelected,
    required int Function() selectionRevision,
    required SelectInboxDestination select,
    required VoidCallback onUnavailable,
  }) async {
    final invitations = isRoomInvitationDestination(route);
    if (invitations && _openingRoomInvitation) return;
    if (invitations) _openingRoomInvitation = true;
    try {
      final (path, section) = invitations
          ? ('/rooms', null)
          : destinationSection(route);
      final activity = section?.startsWith('activities:') == true;
      final session = composition.notificationInbox.session;
      final protocol = session == null ? null : ActivityProtocol.of(session);
      final beforeResolve = protocol?.navigationStamp;
      ActivityNavigationStamp? resolvedStamp;
      bool activityCurrent() =>
          isCurrent() &&
          currentInboxActivity(composition, route) &&
          (protocol == null ||
              protocol.visible &&
                  (resolvedStamp == null ||
                      protocol.navigationStamp == resolvedStamp));

      if (activity && !activityCurrent()) return;
      final inbox = composition.notificationInbox;
      final notice = activity && inbox.session != null
          ? Uri.tryParse(route)?.queryParameters['notice']
          : null;
      final resolved = notice == null
          ? null
          : await inbox.resolveActivity(notice);
      final afterResolve = protocol?.navigationStamp;
      if (notice != null &&
          (!context.mounted ||
              !activityCurrent() ||
              beforeResolve?.account != afterResolve?.account ||
              beforeResolve?.owner != afterResolve?.owner ||
              beforeResolve?.mode != afterResolve?.mode ||
              beforeResolve?.capability != afterResolve?.capability ||
              beforeResolve?.scope != afterResolve?.scope ||
              (resolved?['connectionGeneration'] is int &&
                  resolved?['connectionGeneration'] !=
                      afterResolve?.connection))) {
        return;
      }
      resolvedStamp = afterResolve;
      if (notice != null && resolved?['status'] != 'available') {
        final schedule = inbox.items.any(
          (item) => item.reference == notice && item.isSchedule,
        );
        final reason = switch (resolved?['status']) {
          'organizationUnavailable' => '这个组织已不可见',
          'eventUnavailable' => '这个日程已不可见',
          'eventVisibilityUnavailable' => '你现在看不到这场活动',
          'pollUnavailable' => '这个投票已不可见',
          'visibilityUnavailable' => schedule ? '你现在看不到这场活动' : '你现在看不到这条投票',
          // A throttled or slow read says so; it is not a visibility answer.
          'readBudgetExceeded' => '读取太频繁，请稍后再试',
          'readTimeout' => '读取超时，请稍后再试',
          _ => null,
        };
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (reason != null && messenger != null) {
          showStarBridgeSnackBar(
            context,
            starBridgeTimedSnackBar(
              content: Text(reason),
              duration: const Duration(seconds: 4),
              startOnVisible: true,
              tone: ActionTone.danger,
            ),
          );
        } else {
          onUnavailable();
        }
        return;
      }
      final destination = composition.features.byRoute(path);
      final deferSection = path == '/overlay';
      if (!deferSection && !activity && section != null) {
        destination.openSection?.call(section);
      }
      var selected = false;
      await select(
        destination,
        NavigationInteraction.pointer,
        // CommunitiesModule confirms leaving its selected workspace.
        sameDestinationGuard: !activity
            ? null
            : path == '/communities'
            ? confirmCommunityActivitySection
            : destination.confirmLeave,
        destinationCurrent: activity ? activityCurrent : null,
        onSelected: () {
          selected = true;
          if (deferSection &&
              section != null &&
              isCurrent() &&
              isSelected(destination)) {
            destination.openSection?.call(section);
          }
          if (activity) {
            final type = resolved?['scopeType'], id = resolved?['scopeId'];
            if (protocol != null && type is String && id is String) {
              if (!activityCurrent() ||
                  type != (path == '/fleet' ? 'OFFICIAL_FLEET' : 'COMMUNITY') ||
                  id != section!.substring('activities:'.length)) {
                return;
              }
              final revision = selectionRevision();
              final opening = protocol.opening(
                (type: type, id: id),
                current: () =>
                    isCurrent() &&
                    isSelected(destination) &&
                    selectionRevision() == revision &&
                    currentInboxActivity(composition, route),
                poll: resolved?['pollId'] as String?,
                event: protocol.eventsForwarded
                    ? (resolved?['eventId'] as String?)
                    : null,
                eventRow: protocol.eventsForwarded && resolved?['event'] is Map
                    ? (resolved!['event'] as Map).cast<String, Object?>()
                    : null,
              );
              if (opening != null) destination.openActivity?.call(opening);
            } else {
              destination.openSection?.call(section!);
            }
          }
        },
      );
      if (!context.mounted ||
          !selected ||
          !invitations ||
          !isCurrent() ||
          !isSelected(destination)) {
        return;
      }
      if (!await openRoomInvitationDestination(
        context,
        composition,
        route,
        isCurrent: () => isCurrent() && isSelected(destination),
      )) {
        if (isCurrent()) onUnavailable();
      }
    } finally {
      if (invitations) _openingRoomInvitation = false;
    }
  }
}

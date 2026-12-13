import 'package:flutter/foundation.dart';

import '../../platform/window/taskbar_attention_binding.dart';
import '../../features/communities/community_sidebar_status.dart';
import '../preferences/app_preferences.dart';
import '../preferences/chat_flash_preference.dart';
import 'app_composition.dart';
import 'chat_flash_composition.dart';
import 'official_fleet_rally_banner.dart';

/// Projects existing unread/work counts; it never marks business data as read.
///
/// ChatFlash074 (user 11-21): unread direct messages keep the badge, but no
/// longer keep the main window flashing on their own; a newly arrived one
/// flashes the separate chat window while it is shown (the native side
/// decides). With the chat window closed, the main window flashes for them as
/// before. Everything else flashes the main window as before.
TaskbarAttentionBinding composeTaskbarAttention(
  AppComposition composition, {
  required TaskbarAttentionScope scope,
  required int? Function() activeGeneration,
  ChatFlashPreference? chatFlash,
}) {
  final flash =
      chatFlash ?? chatFlashPreferenceFor(composition.notificationSettings);
  bool current() {
    final account = composition.account.projection.value;
    return (account.isSignedIn || account.isLegacyAccount) &&
        account.generation == activeGeneration();
  }

  bool messages() =>
      current() && (composition.directMessageRefresh?.unread.value ?? 0) > 0;
  List<int> workCounts() => [
    composition.friendRequestRefresh?.count.value ??
        composition.friends.incomingAttention.value,
    composition.partyRooms.activityCount.value,
    composition.communities.taskbarChatAttentionCount,
    composition.officialFleet.communication.attentionCount.value,
    composition.notificationInbox.unread.value,
    composition.notificationInbox.pendingManagement.value,
    if (composition.officialFleet.rally.alertPrompt != null &&
        rallyAlertsEnabled(composition) == true)
      1
    else
      0,
  ].map((count) => current() ? count : 0).toList();
  bool other() => workCounts().any((count) => count > 0);
  final refresh = composition.directMessageRefresh;
  return TaskbarAttentionBinding(
    scope: scope,
    changes: [
      composition.account.projection,
      composition.preferences.projection,
      composition.friends.incomingAttention,
      if (composition.friendRequestRefresh != null)
        composition.friendRequestRefresh!.count,
      if (refresh != null) refresh.unread,
      composition.partyRooms.activityCount,
      composition.communities.chatAttention,
      ?composition.communities.sidebarMuted,
      composition.officialFleet.communication.attentionCount,
      composition.notificationInbox.unread,
      composition.notificationInbox.pendingManagement,
      composition.officialFleet.rally,
      composition.notificationSettings.projection,
      flash,
      composition.globalQuiet,
    ],
    pending: () => messages() || other(),
    reduceMotion: () =>
        composition.preferences.projection.value.effective.motionPreference ==
        MotionPreference.reduce,
    chatFlash: TaskbarChatFlash(
      flashPending: other,
      workCounts: workCounts,
      quiet: () => composition.globalQuiet.value.active,
      postQuietBaselineActive: () =>
          composition.globalQuiet.postQuietBaselineActive,
      startupQuietPending: () =>
          composition.globalQuiet.value.awaitingInitialEvaluation,
      messagesPending: messages,
      mode: () => flash.value.name,
      arrivals: refresh?.arrivals ?? _noArrivals,
    ),
  );
}

final ValueListenable<int> _noArrivals = ValueNotifier(0);

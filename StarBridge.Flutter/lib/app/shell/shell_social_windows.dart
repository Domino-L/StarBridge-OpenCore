import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../localization/app_strings.dart';
import 'social_window_access.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/guide/guide_scope.dart';
import '../feature_registry.dart';
import '../friends_window/friends_window_binding.dart';
import 'desktop_windows.dart';
import '../diagnostics/social_window_open_diagnostics.dart';

import '../composition/app_composition.dart';
import '../composition/social_window_actions.dart';
import '../social_windows/social_window_binding.dart';

({SocialWindowBinding messages, SocialWindowBinding notifications})
composeShellSocialWindows({
  required AppComposition composition,
  required BuildContext context,
  required bool Function() mounted,
  required Future<void> Function(String) openDestination,
  required VoidCallback onOpeningFailed,
  required Future<void> Function(WidgetBuilder) openProfile,
}) {
  Future<void> navigate(String route) async {
    if (!mounted()) return;
    return openDestination(route);
  }

  final messages = composeSocialWindow(
    kind: 'messages',
    composition: composition,
    context: context,
    navigate: navigate,
    onOpeningFailed: onOpeningFailed,
    openProfile: (builder) async {
      if (mounted()) {
        await openProfile(builder);
      }
    },
  );
  final notifications = composeSocialWindow(
    kind: 'notifications',
    composition: composition,
    context: context,
    navigate: navigate,
    onOpeningFailed: onOpeningFailed,
    openProfile: (_) async {},
  );
  return (messages: messages, notifications: notifications);
}

FriendsWindowBinding composeShellFriendsWindow({
  required AppComposition composition,
  required BuildContext context,
  required GuideHub? guide,
  required bool Function() mounted,
  required Future<void> Function(bool Function()) openMessages,
  required SocialWindowBinding? Function() messages,
  required VoidCallback onOpeningFailed,
  required Future<bool> Function() confirmUserLeaves,
  required FeatureDescriptor Function() selected,
  required Future<void> Function(WidgetBuilder, String) pushUserPage,
}) {
  return FriendsWindowBinding(
    guide: guide,
    preferences: composition.preferences,
    create: composition.createFriendsWindowSession,
    openMessages: openMessages,
    onOpeningFailed: onOpeningFailed,
    openChat: (target, current) async {
      if (!current() || !mounted()) return;
      final conversation = friendWindowConversation(
        reference: target.reference,
        name: target.name,
        avatar: target.avatar,
        stableKey: target.stableKey,
        presence: target.presence,
        gameId: target.gameId,
      );
      if (!shellDesktopWindows ||
          await messages()?.open(target: conversation) != true) {
        onOpeningFailed();
      }
    },
    openProfile: (target) async {
      if (!mounted() ||
          !target.isCurrent() ||
          composition.userInteractions == null) {
        return;
      }
      if (!await confirmUserLeaves() || !mounted() || !target.isCurrent()) {
        return;
      }
      if (!context.mounted) return;
      final guard = selected().confirmLeave;
      if (guard != null && !await guard(context)) return;
      if (!mounted() || !target.isCurrent()) return;
      unawaited(
        pushUserPage(
          (_) => socialUserProfile(
            composition,
            source: target.source,
            reference: target.reference,
            query: target.query,
            avatar: target.avatar,
          ),
          'navigation.profile',
        ),
      );
    },
  );
}

/// Shared window-only activation keeps the workspace and pending target intact.
Future<bool> openShellSocialWindow({
  required BuildContext context,
  required AppComposition composition,
  required FeatureDescriptor descriptor,
  required bool Function() mounted,
  required FriendsWindowBinding? friendsWindow,
  required SocialWindowBinding? messagesWindow,
  required SocialWindowBinding? notificationsWindow,
  required VoidCallback onOpeningFailed,
}) async {
  // One local diagnostics line per attempt (D651); never affects the result.
  final diagnostic = SocialWindowOpenDiagnostics.begin(
    descriptor.id == 'friends'
        ? 'friends'
        : descriptor.route == '/messages'
        ? 'messages'
        : 'notifications',
  );
  try {
    if (!mounted()) return false;
    if (shellDesktopWindows) {
      final reason = socialWindowDisabledReason(
        descriptor.route,
        composition.shellChrome.projection.value,
      );
      if (reason != null) {
        diagnostic.result = reason;
        showStarBridgeSnackBar(
          context,
          SnackBar(content: Text(AppStrings.of(context).text(reason))),
        );
        return false;
      }
    }
    final Future<bool> Function()? open = descriptor.id == 'friends'
        ? friendsWindow?.open
        : switch (descriptor.route) {
            '/notifications' => notificationsWindow?.open,
            '/messages' =>
              messagesWindow == null ? null : () => messagesWindow.open(),
            _ => null,
          };
    final opened = shellDesktopWindows && open != null && await open();
    diagnostic.result = opened ? 'opened' : 'failed';
    if (!opened && mounted()) onOpeningFailed();
    return opened;
  } finally {
    unawaited(diagnostic.finish());
  }
}

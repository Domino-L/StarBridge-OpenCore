import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/window/method_channel_menu_window_lifetime.dart';
import '../routing/open_destination_intent.dart';

/// Forwards the menu's fixed client-page intents to shell navigation. Each
/// request is a fresh intent, so asking twice navigates twice. The caller
/// unbinds in dispose, before the navigation notifier can go away.
VoidCallback bindMenuToolPages(
  MenuWindowLifetime lifetime,
  ValueNotifier<OpenDestinationIntent?> navigation, {
  Future<void> Function()? openChatWindow,
}) {
  final pages = lifetime.toolPages;
  void hudSettings() => navigation.value = OpenDestinationIntent('/overlay');
  // The main fleet and organization pages, from "do this in the client";
  void requested() {
    final (route, _) = pages.requested.value ?? ('', 0);
    if (const {'/fleet', '/communities'}.contains(route)) {
      navigation.value = OpenDestinationIntent(route);
    }
  }

  void chat() {
    if (openChatWindow != null) unawaited(openChatWindow());
  }

  pages.chatWindow.addListener(chat);
  pages.hudSettings.addListener(hudSettings);
  pages.requested.addListener(requested);
  return () {
    pages.chatWindow.removeListener(chat);
    pages.hudSettings.removeListener(hudSettings);
    pages.requested.removeListener(requested);
  };
}

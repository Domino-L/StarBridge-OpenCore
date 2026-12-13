import 'dart:async';

import 'package:flutter/services.dart';

import 'menu_workspace_controller.dart';

Map<String, Object?> menuCommsActionArguments(
  int opening,
  String action,
  String key,
) => {'opening': opening, 'action': action, 'key': key};

void Function(bool, int?) menuCommsVisibilityNotifier(
  Future<void> Function(String, Map<String, Object?>) notify,
  int? Function() currentOpening,
) => (visible, request) => unawaited(
  notify('commsVisible', {
    'opening': currentOpening(),
    'visible': visible,
    if (visible && request != null) 'profileChatRequest': request,
  }),
);

typedef MenuProfileChatRequest =
    Future<void> Function(String window, void Function(int) onOpened);

MenuProfileChatRequest menuProfileChatRequest(
  MethodChannel channel,
  int? Function() currentOpening,
) => (window, onOpened) async {
  final opening = currentOpening();
  if (opening == null) return;
  final Object? reply;
  try {
    reply = await channel
        .invokeMethod<Object?>(
          'commsAction',
          menuCommsActionArguments(opening, 'profile', window),
        )
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
  } on PlatformException {
    return;
  } on MissingPluginException {
    return;
  } on FormatException {
    return;
  }
  if (currentOpening() == opening && reply is Map && reply['opened'] == true) {
    final request = reply['profileChatRequest'];
    if (request is int && request > 0) onOpened(request);
  }
};

final class MenuProfileChatOpen {
  final _pending = <MenuPanelLease, Object>{};
  int? _openingRequest;
  int? get openingRequest => _openingRequest;

  Future<void> open(
    MenuWorkspaceController controller,
    String window,
    MenuProfileChatRequest request,
  ) async {
    final lease = controller.openPanels
        .where((panel) => panel.id == window)
        .firstOrNull;
    if (lease == null || !controller.panelsVisible) return;
    final attempt = Object();
    _pending[lease] = attempt;
    try {
      await request(window, (requestId) {
        if (identical(_pending[lease], attempt) &&
            controller.panelsVisible &&
            controller.isCurrent(lease)) {
          _openingRequest = requestId;
          try {
            controller.open('comms');
          } finally {
            _openingRequest = null;
          }
        }
      });
    } finally {
      if (identical(_pending[lease], attempt)) _pending.remove(lease);
    }
  }
}

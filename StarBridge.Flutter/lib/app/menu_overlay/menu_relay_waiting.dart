import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../localization/app_strings.dart';
import 'menu_loading.dart';
import 'menu_page_relay.dart';

/// What a relay page shows while its greeting has not connected: the loading
/// mark, why it is still retrying, or, after five minutes of retries, that it
/// stopped and a button to try again (12-04 user: stop after 5 minutes).
class MenuRelayWaiting extends StatelessWidget {
  const MenuRelayWaiting({required this.relay, super.key});

  final MenuPageRelay relay;

  @override
  Widget build(BuildContext context) {
    final problem = relay.greetingProblem;
    if (problem == null) return const MenuLoading();
    final strings = AppStrings.of(context);
    if (!relay.greetingStopped) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MenuLoading(),
          Text(
            strings.text('menu.overlay.relay.$problem'),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          strings.text('menu.overlay.relay.stopped.$problem'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          controlKey: const Key('menu-relay-retry'),
          onActivate: (_) => relay.retryGreeting(),
          child: Text(strings.text('menu.overlay.relay.retry')),
        ),
      ],
    );
  }
}

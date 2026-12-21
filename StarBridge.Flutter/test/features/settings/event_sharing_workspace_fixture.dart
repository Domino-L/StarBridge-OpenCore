import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart'
    as product;

import 'package:starbridge_flutter/features/settings/privacy_sharing_suggestion.dart';

/// Internal regression workspace: room and independent organization editors
/// share one controller and its instant queue. This is not the product event page.
/// Keeping every scope mounted lets historical queue/conflict tests exercise
/// edits from multiple detail pages without losing their frozen save bases.
class EventSharingTestWorkspace extends StatefulWidget {
  const EventSharingTestWorkspace({
    required this.session,
    this.scmOnly,
    this.onSuggestionVisibilityChanged,
    super.key,
  });
  final BridgeClientSession session;
  final ValueListenable<bool>? scmOnly;
  final PrivacySuggestionVisibilityChanged? onSuggestionVisibilityChanged;

  @override
  State<EventSharingTestWorkspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<EventSharingTestWorkspace> {
  late final controller = EventSharingController(
    widget.session,
    scmOnly: widget.scmOnly,
  );
  @override
  void dispose() {
    controller.changes.settled.then((_) => controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SingleChildScrollView(
      child: Column(
        children: [
          SizedBox(
            height: 700,
            child: product.EventSharingPage(
              session: widget.session,
              controllerFactory: () => controller,
              scmOnly: widget.scmOnly,
              onSuggestionVisibilityChanged:
                  widget.onSuggestionVisibilityChanged,
            ),
          ),
          for (final target in controller.targets?.communities ?? [])
            product.EventSharingPage(
              key: ValueKey('${target.code}\n${target.joinedAt}'),
              session: widget.session,
              controllerFactory: () => controller,
              organization: target,
            ),
        ],
      ),
    ),
  );
}

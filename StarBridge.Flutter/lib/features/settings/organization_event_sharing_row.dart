import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import 'community_sharing.dart';
import 'event_sharing_page.dart';
import 'event_instant_editor.dart';
import 'organization_privacy_widgets.dart';
import 'privacy_bridge_editors.dart';

import 'v2/settings_layout.dart';

/// Event state belongs to its existing domain owner, separately from live data.
/// Constructing this row is the lazy boundary for event reads.
class OrganizationEventSharingRow extends StatefulWidget {
  const OrganizationEventSharingRow({
    required this.target,
    required this.editors,
    required this.enabled,
    this.disabledReason,
    super.key,
  });
  final CommunitySharingTarget target;
  final PrivacyBridgeEditors? editors;
  final bool enabled;
  final String? disabledReason;

  @override
  State<OrganizationEventSharingRow> createState() => _EventRowState();
}

class _EventRowState extends State<OrganizationEventSharingRow> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final owner = widget.editors;
    final c = owner?.session == null ? null : owner!.events;
    return ListenableBuilder(
      listenable: Listenable.merge([?c, ?c?.changes]),
      builder: (context, _) {
        final strings = AppStrings.of(context);
        final member =
            c?.targets?.communities.any(
              (t) =>
                  t.code == widget.target.code &&
                  t.joinedAt == widget.target.joinedAt,
            ) ==
            true;
        final ready = c?.editorReady == true && member;
        final enabled = widget.enabled && ready;
        final choice = c?.editorChoices[widget.target.code];
        final mask = choice?.effectiveTypes ?? 0;
        final count = [1, 2, 4, 8, 32].where((bit) => mask & bit != 0).length;
        final reason = !widget.enabled
            ? widget.disabledReason ?? 'privacy.sharingBlocked.paused'
            : c == null
            ? 'settings.privacy.events.unavailable'
            : c.scmOnlyUnavailable
            ? 'settings.privacy.events.scmOnly'
            : c.changes.busy
            ? 'privacy.local.saving'
            : c.busy || (c.snapshot == null && c.error == null)
            ? 'settings.privacy.loading'
            : !ready
            ? 'settings.privacy.events.unavailable'
            : null;
        return Column(
          children: [
            SettingsRow(
              id: 'org-privacy-events',
              title: orgText(context, 'events'),
              enabled: enabled,
              hint: reason == null ? null : strings.text(reason),
              trailing: SettingsChevron(
                value: !ready
                    ? null
                    : count == 0
                    ? orgText(context, 'none')
                    : orgText(context, 'eventTypes', count),
              ),
              onActivate: !enabled
                  ? null
                  : (_) => setState(() => expanded = !expanded),
            ),
            if (expanded && owner != null && c != null)
              IgnorePointer(
                ignoring: !widget.enabled,
                child: EventSharingPage(
                  session: owner.session!,
                  controllerFactory: () => c,
                  organization: widget.target,
                  enabled: widget.enabled,
                ),
              ),
          ],
        );
      },
    );
  }
}

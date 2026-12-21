import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../app/localization/account_card_title.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'event_scope_editor.dart';
import 'event_sharing_controller.dart';
import 'privacy_sharing_suggestion.dart';
import 'sharing_settings_waiting.dart';
import 'sharing_consent_view.dart';
import '../communities/community_logo.dart';
import 'community_sharing.dart';
import 'organization_privacy_widgets.dart';
import '../../design_system/interaction/starbridge_action_button.dart';

class EventSharingPage extends StatefulWidget {
  const EventSharingPage({
    required this.session,
    this.scmOnly,
    this.controllerFactory,
    this.onSuggestionVisibilityChanged,
    this.organization,
    this.onOpenOrganizations,
    this.enabled = true,
    this.embedded = false,
    super.key,
  });

  /// Inside a settings page that already shows the title and scrolls.
  final bool embedded;

  final BridgeClientSession session;
  final EventSharingController Function()? controllerFactory;
  final ValueListenable<bool>? scmOnly;
  final PrivacySuggestionVisibilityChanged? onSuggestionVisibilityChanged;

  /// A detail page embeds exactly one existing scope editor.
  final CommunitySharingTarget? organization;
  final VoidCallback? onOpenOrganizations;
  final bool enabled;
  @override
  State<EventSharingPage> createState() => _EventSharingPageState();
}

class _EventSharingPageState extends State<EventSharingPage> {
  late final controller =
      widget.controllerFactory?.call() ??
      EventSharingController(widget.session, scmOnly: widget.scmOnly);

  @override
  void dispose() {
    if (widget.controllerFactory == null) {
      controller.changes.settled.then((_) => controller.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller,
      controller.changes,
      if (sharingConsentViews[widget.session] case final view?) view.changes,
    ]),
    builder: (context, _) {
      final c = controller;
      final strings = AppStrings.of(context);
      final tokens = context.tokens;
      final widenBlocked = c.widening == EventWidening.serverUpgradeRequired;
      final blockedKey = !widget.enabled
          ? 'privacy.sharingBlocked.paused'
          : sharingBlockedKey(c.error) ??
                sharingConsentViews[widget.session]?.blockedKey ??
                (widenBlocked
                    ? 'settings.privacy.events.serverUpgradeRequired'
                    : null);
      final canEdit =
          widget.enabled &&
          c.editorReady &&
          blockedKey != 'privacy.sharingBlocked.paused' &&
          blockedKey != 'privacy.sharingBlocked.invisible';
      final choices = c.editorChoices;
      final firstUse =
          widget.organization == null &&
          c.snapshot?['revision'] == 0 &&
          c.accountKey != null &&
          c.targets != null;
      final targets = c.targets?.communities ?? [];
      final statusKey = c.changes.busy
          ? 'privacy.local.saving'
          : c.changes.errorKey;
      Widget status() => Semantics(
        liveRegion: true,
        child: Wrap(
          spacing: tokens.space.sm,
          children: [
            if (!c.changes.busy && statusKey != null)
              Text(strings.text('settings.v2.privacy.saveFailed')),
            Text(
              statusKey == null ? '' : strings.text(statusKey),
              key: const Key('event-sharing-status'),
            ),
          ],
        ),
      );
      Widget editor(
        String? code,
        String title,
        String help, {
        Widget? leading,
      }) => EventScopeEditor(
        scopeKey: 'event-${code ?? 'room'}',
        title: title,
        leading: leading,
        description: strings.text(help),
        choice: choices[code] ?? EventSharingChoice.unconfirmed,
        canEdit: canEdit,
        blockedKey: blockedKey,
        onChanged: (apply) {
          if (canEdit) c.editChoice(code, apply);
        },
      );
      if (widget.organization case final target?) {
        final current = targets
            .where(
              (t) => t.code == target.code && t.joinedAt == target.joinedAt,
            )
            .firstOrNull;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current != null)
              editor(
                current.code,
                current.name,
                'settings.privacy.events.organizationHelp',
                leading: CommunityLogo(
                  data: current.logoImageData,
                  size: 36,
                  framed: false,
                ),
              ),
            // An empty line can be shorter than the localized saving text.
            // Reserve its actual height so a bottom-aligned edit stays visible.
            if (statusKey == null)
              Visibility(
                visible: false,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: Text(strings.text('privacy.local.saving')),
              )
            else
              status(),
          ],
        );
      }
      Future<void> adopt() async {
        final owner = c.accountKey;
        final revision = c.snapshot?['revision'];
        final memberships = {for (final t in targets) t.code: t.joinedAt};
        final confirmed = await confirmPrivacySharingSuggestion(context, [
          strings.text('settings.privacy.events.room'),
          for (final target in targets) target.name,
          strings.text('settings.privacy.suggestion.allEventTypes'),
        ], saveImmediately: true);
        if (!confirmed ||
            !mounted ||
            !widget.enabled ||
            c.accountKey != owner) {
          return;
        }
        if (c.busy) await c.refresh();
        if (!mounted ||
            !c.canEdit ||
            c.changes.busy ||
            sharingConsentViews[widget.session]?.blockedKey != null) {
          return;
        }
        final latest = {
          for (final t in c.targets!.communities) t.code: t.joinedAt,
        };
        if (memberships.entries.any(
          (entry) => latest[entry.key] != entry.value,
        )) {
          c.changes.report('settings.privacy.suggestion.membershipsChanged');
          return;
        }
        if (c.snapshot?['revision'] != revision) {
          c.changes.report('settings.privacy.suggestion.savedElsewhere');
          return;
        }
        const initial = EventSharingChoice(
          enabled: true,
          selectedTypes: EventSharingChoice.allTypes,
        );
        c.editChoices({
          null: (_) => initial,
          for (final code in memberships.keys) code: (_) => initial,
        });
      }

      if (widget.embedded) {
        return DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.colors.textSecondary),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (firstUse)
                PrivacySharingSuggestion(
                  adoptKey: const Key('event-sharing-adopt-suggestion'),
                  onAdopt: canEdit && blockedKey == null && !c.changes.busy
                      ? adopt
                      : null,
                  onVisibilityChanged: widget.onSuggestionVisibilityChanged,
                ),
              if (blockedKey != null) Text(strings.text(blockedKey)),
              if (widenBlocked)
                Text(
                  strings.text('settings.privacy.events.serverUpgradeNotice'),
                  key: const Key('event-sharing-server-upgrade'),
                ),
              SizedBox(height: tokens.space.md),
              if (c.snapshot != null && c.targets != null) ...[
                editor(
                  null,
                  strings.text('settings.privacy.events.room'),
                  'settings.privacy.events.roomHelp',
                ),
                SizedBox(height: tokens.space.md),
                Text(orgText(context, 'eventsLocation')),
                if (widget.onOpenOrganizations != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: StarBridgeActionButton(
                      onActivate: (_) => widget.onOpenOrganizations!(),
                      child: Text(orgText(context, 'openOrganizations')),
                    ),
                  ),
              ],
              status(),
              SharingSettingsWaiting(
                owner: c,
                pending: () => c.busy && !c.changes.busy,
                titleKey: 'settings.privacy.events.title',
                labelKey: 'settings.privacy.events.pending',
              ),
              Text(
                withAccountCardTitle(
                  context,
                  strings.text(
                    c.scmOnlyUnavailable
                        ? 'settings.privacy.events.scmOnly'
                        : c.error != null
                        ? 'settings.privacy.events.unavailable'
                        : c.snapshot == null
                        ? 'settings.privacy.loading'
                        : !firstUse && c.state == 'unconfirmed'
                        ? 'settings.privacy.events.publicationUnconfirmed'
                        : c.snapshot!['publicationEnabled'] == false
                        ? (firstUse
                              ? 'settings.privacy.events.firstUseOff'
                              : 'settings.privacy.events.off')
                        : c.state == 'active'
                        ? 'settings.privacy.events.active'
                        : 'settings.privacy.events.savedPaused',
                  ),
                ),
              ),
            ],
          ),
        );
      }
      return Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(tokens.space.lg),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: tokens.density.contentMaxWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        strings.text('settings.privacy.events.title'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      SizedBox(height: tokens.space.sm),
                      Text(strings.text('settings.privacy.events.scopeHelp')),
                      if (firstUse)
                        PrivacySharingSuggestion(
                          adoptKey: const Key('event-sharing-adopt-suggestion'),
                          onAdopt:
                              canEdit && blockedKey == null && !c.changes.busy
                              ? adopt
                              : null,
                          onVisibilityChanged:
                              widget.onSuggestionVisibilityChanged,
                        ),
                      if (blockedKey != null) Text(strings.text(blockedKey)),
                      if (widenBlocked)
                        Text(
                          strings.text(
                            'settings.privacy.events.serverUpgradeNotice',
                          ),
                          key: const Key('event-sharing-server-upgrade'),
                        ),
                      SizedBox(height: tokens.space.md),
                      if (c.snapshot != null && c.targets != null) ...[
                        editor(
                          null,
                          strings.text('settings.privacy.events.room'),
                          'settings.privacy.events.roomHelp',
                        ),
                        SizedBox(height: tokens.space.md),
                        Text(orgText(context, 'eventsLocation')),
                        if (widget.onOpenOrganizations != null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: StarBridgeActionButton(
                              onActivate: (_) => widget.onOpenOrganizations!(),
                              child: Text(
                                orgText(context, 'openOrganizations'),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status(),
                SharingSettingsWaiting(
                  owner: c,
                  pending: () => c.busy && !c.changes.busy,
                  titleKey: 'settings.privacy.events.title',
                  labelKey: 'settings.privacy.events.pending',
                ),
                Text(
                  withAccountCardTitle(
                    context,
                    strings.text(
                      c.scmOnlyUnavailable
                          ? 'settings.privacy.events.scmOnly'
                          : c.error != null
                          ? 'settings.privacy.events.unavailable'
                          : c.snapshot == null
                          ? 'settings.privacy.loading'
                          : !firstUse && c.state == 'unconfirmed'
                          ? 'settings.privacy.events.publicationUnconfirmed'
                          : c.snapshot!['publicationEnabled'] == false
                          ? (firstUse
                                ? 'settings.privacy.events.firstUseOff'
                                : 'settings.privacy.events.off')
                          : c.state == 'active'
                          ? 'settings.privacy.events.active'
                          : 'settings.privacy.events.savedPaused',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

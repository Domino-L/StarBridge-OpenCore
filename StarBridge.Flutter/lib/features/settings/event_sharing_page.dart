import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/account_card_title.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'event_scope_editor.dart';
import 'event_save_settlement.dart';
import 'event_sharing_controller.dart';
import 'privacy_page_drafts.dart';
import 'privacy_sharing_suggestion.dart';
import 'sharing_settings_waiting.dart';
import 'sharing_consent_view.dart';
import '../communities/community_logo.dart';

class EventSharingPage extends StatefulWidget {
  const EventSharingPage({
    required this.session,
    this.scmOnly,
    this.onSuggestionVisibilityChanged,
    super.key,
  });

  final BridgeClientSession session;
  final ValueListenable<bool>? scmOnly;
  final PrivacySuggestionVisibilityChanged? onSuggestionVisibilityChanged;
  @override
  State<EventSharingPage> createState() => _EventSharingPageState();
}

typedef _EventDraftBasis = ({
  String? owner,
  Map<String, String> memberships,
  int? revision,
  bool? publicationEnabled,
  Map<String?, EventSharingChoice> choices,
  Map<String?, int> revisions,
  Set<String?> editedScopes,
});

class _EventSharingPageState extends State<EventSharingPage> {
  static const _draftKey = 'event-choices';
  late final controller = EventSharingController(
    widget.session,
    scmOnly: widget.scmOnly,
  );
  PrivacyPageDrafts? _drafts;
  bool _settlementConflict = false;

  @override
  void initState() {
    super.initState();
    controller.addListener(_reconcileReadback);
    _settlementConflict = eventSettlementNotices[widget.session] == true;
    eventSettlementNotices[widget.session] = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _drafts?.removeListener(_clearSettlementNoticeOnSave);
    _drafts = PrivacyDraftScope.of(context);
    _drafts?.addListener(_clearSettlementNoticeOnSave);
  }

  void _clearSettlementNoticeOnSave() {
    if (_drafts?.saving == true && _settlementConflict && mounted) {
      setState(() => _settlementConflict = false);
    }
  }

  void _reconcileReadback() {
    if (eventSettlementNotices[widget.session] == true) {
      _settlementConflict = true;
      eventSettlementNotices[widget.session] = null;
    }
    final drafts = _drafts;
    final basis = drafts?.basis<_EventDraftBasis>(_draftKey);
    if (controller.canEdit &&
        basis != null &&
        basis.owner != controller.accountKey) {
      drafts!.reconcileConflict(_draftKey);
    }
  }

  _EventDraftBasis _readBasis() {
    final c = controller;
    final communities = c.targets?.communities ?? [];
    return (
      owner: c.accountKey,
      memberships: {
        for (final target in communities) target.code: target.joinedAt,
      },
      revision: c.snapshot?['revision'] as int?,
      publicationEnabled: c.snapshot?['publicationEnabled'] as bool?,
      choices: {
        null: c.choice(null),
        for (final target in communities) target.code: c.choice(target.code),
      },
      revisions: {
        for (final code in <String?>[null, ...communities.map((t) => t.code)])
          if (c.snapshot?['revision'] case final int revision) code: revision,
      },
      editedScopes: const <String?>{},
    );
  }

  bool _sameSavedSettings(_EventDraftBasis before, _EventDraftBasis now) =>
      before.revision == now.revision &&
      before.publicationEnabled == now.publicationEnabled &&
      before.choices[null] == now.choices[null] &&
      now.memberships.entries.every(
        (entry) =>
            before.memberships[entry.key] != entry.value ||
            before.choices[entry.key] == now.choices[entry.key],
      );

  bool _matchesDraft(
    _EventDraftBasis base,
    _EventDraftBasis live,
    Map<String?, EventSharingChoice> value,
  ) =>
      live.revision != null &&
      live.revision != 0 &&
      base.owner == live.owner &&
      mapEquals(base.memberships, live.memberships) &&
      value.entries.every((entry) => live.choices[entry.key] == entry.value) &&
      live.publicationEnabled ==
          live.choices.values.any((choice) => choice.effectiveTypes != 0);

  bool _requiresStableMemberships(
    _EventDraftBasis base,
    Map<String?, EventSharingChoice> choices,
  ) {
    final adds = choices.entries.any(
      (entry) =>
          entry.value.effectiveTypes &
              ~(base.choices[entry.key]?.effectiveTypes ?? 0) !=
          0,
    );
    final narrows = choices.entries.any(
      (entry) =>
          (base.choices[entry.key]?.effectiveTypes ?? 0) &
              ~entry.value.effectiveTypes !=
          0,
    );
    // Mixed edits must reach the controller so withdrawals can be saved before
    // additions on expired memberships are rejected.
    return adds && !narrows;
  }

  @override
  void dispose() {
    _drafts?.removeListener(_clearSettlementNoticeOnSave);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller,
      if (sharingConsentViews[widget.session] case final view?) view.changes,
    ]),
    builder: (context, _) {
      final c = controller;
      // Until the relay accepts v2, saved sharing can only be narrowed or
      // turned off; the existing blocked state greys everything new.
      final widenBlocked = c.widening == EventWidening.serverUpgradeRequired;
      final blockedKey =
          sharingBlockedKey(c.error) ??
          sharingConsentViews[widget.session]?.blockedKey ??
          (widenBlocked
              ? 'settings.privacy.events.serverUpgradeRequired'
              : null);
      final strings = AppStrings.of(context);
      final tokens = context.tokens;
      final drafts = _drafts;
      const initial = EventSharingChoice(
        enabled: true,
        selectedTypes: EventSharingChoice.allTypes,
      );
      final current = _readBasis();
      final saved = current.choices;
      final owner = current.owner;
      final memberships = current.memberships;
      final firstUse =
          drafts != null &&
          current.revision == 0 &&
          owner != null &&
          c.targets != null;
      final draft = drafts?.value<Map<String?, EventSharingChoice>?>(
        _draftKey,
        null,
      );
      final basis = drafts?.basis<_EventDraftBasis>(_draftKey);
      final conflict = drafts?.conflict(_draftKey);
      final sameOwner = basis == null || basis.owner == owner;
      final sameMemberships =
          basis == null || mapEquals(basis.memberships, memberships);
      final requiresStableMemberships =
          basis != null &&
          draft != null &&
          _requiresStableMemberships(basis, draft);
      final targets = c.targets?.communities ?? [];

      Map<String?, EventSharingChoice> choicesWithDraft(
        Map<String?, EventSharingChoice>? pending,
        _EventDraftBasis? pendingBasis,
      ) {
        if (pending == null ||
            pendingBasis == null ||
            pendingBasis.owner != owner ||
            (pendingBasis.revision == 0 &&
                !mapEquals(pendingBasis.memberships, memberships))) {
          return saved;
        }
        return {
          null: pendingBasis.editedScopes.contains(null)
              ? pending[null] ?? saved[null]!
              : saved[null]!,
          for (final entry in memberships.entries)
            entry.key:
                pendingBasis.editedScopes.contains(entry.key) &&
                    pendingBasis.memberships[entry.key] == entry.value
                ? pending[entry.key] ?? saved[entry.key]!
                : saved[entry.key]!,
        };
      }

      final choices = choicesWithDraft(draft, basis);
      final canEdit =
          c.canEdit &&
          !(drafts?.saving ?? false) &&
          sameOwner &&
          (!requiresStableMemberships || sameMemberships);

      bool canApplyEdit(_EventDraftBasis base) {
        if (!canEdit || !c.canEdit || base.owner != c.accountKey) return false;
        final latest = _readBasis();
        return mapEquals(latest.memberships, base.memberships) &&
            _sameSavedSettings(base, latest);
      }

      void edit(
        Map<String?, EventSharingChoice> next,
        _EventDraftBasis base, {
        _EventDraftBasis? observed,
      }) {
        if (!canApplyEdit(observed ?? current)) return;
        setState(() => _settlementConflict = false);

        EventSaveOutcome? saveOutcome;

        drafts!.edit(
          _draftKey,
          // An absent preference differs from explicitly saving all scopes off.
          base.revision == 0
              ? const <String?, EventSharingChoice>{}
              : {for (final code in next.keys) code: base.choices[code]!},
          next,
          (value) async {
            if (mounted) setState(() => _settlementConflict = false);
            if (!c.canEdit || base.owner != c.accountKey) return false;
            final latest = _readBasis();

            // A lost receipt is confirmed by exact authoritative readback,
            // including edits of an existing settings document.
            if (_matchesDraft(base, latest, value) &&
                c.state != 'unconfirmed') {
              return true;
            }

            if (_requiresStableMemberships(base, value) &&
                !mapEquals(latest.memberships, base.memberships)) {
              if (mounted) setState(() => _settlementConflict = true);
              return false;
            }
            // A first-use write with a lost receipt is confirmed only by an
            // exact authoritative readback; never replay the preview.
            if (base.revision == 0 && latest.revision != 0) {
              return _matchesDraft(base, latest, value) &&
                  c.state != 'unconfirmed';
            }
            if (eventExplicitSave[widget.session] == null &&
                !_sameSavedSettings(base, latest)) {
              return false;
            }

            final changes = {
              for (final entry in value.entries)
                if (base.editedScopes.contains(entry.key) &&
                    (base.revision == 0 ||
                        entry.value != base.choices[entry.key]))
                  entry.key: entry.value,
            };
            // Freeze R0, per-membership B[s], and only the user's edits E[s].
            final attempt = EventSaveAttempt();
            saveOutcome = await c.saveChoicesOutcome(
              changes,
              omitUnconfirmedCommunities: base.revision == 0,
              displayedCodes: base.memberships.keys,
              attempt: attempt,
              basis: EventSaveBasis(
                revision: base.revision!,
                memberships: base.memberships,
                choices: base.choices,
                edits: changes,
                revisions: base.revisions,
              ),
            );
            if (attempt.conflict && saveOutcome == EventSaveOutcome.failed) {
              saveOutcome = EventSaveOutcome.conflict;
            }
            if (mounted && saveOutcome == EventSaveOutcome.conflict) {
              eventSettlementNotices[widget.session] = null;
              setState(() => _settlementConflict = true);
            }
            return saveOutcome == EventSaveOutcome.saved &&
                base.owner == c.accountKey;
          },
          basis: base,
          checkConflict: (value) {
            // Settlement adds a notice; it must not replace the reason that
            // invalidated a purely expanding editor, including second reads.
            if (c.canEdit &&
                c.accountKey == base.owner &&
                _requiresStableMemberships(base, value) &&
                !mapEquals(_readBasis().memberships, base.memberships)) {
              _settlementConflict = true;
              return PrivacyDraftConflict.membershipsChanged;
            }
            if (saveOutcome == EventSaveOutcome.conflict) {
              return PrivacyDraftConflict.savedElsewhere;
            }
            if (!c.canEdit) return null;
            if (c.accountKey != base.owner) {
              return PrivacyDraftConflict.savedElsewhere;
            }
            final latest = _readBasis();
            if (sharingBlockedKey(c.error) != null) return null;
            if (saveOutcome == EventSaveOutcome.stale) {
              return PrivacyDraftConflict.savedElsewhere;
            }
            if (!_sameSavedSettings(base, latest) &&
                (eventExplicitSave[widget.session] == null ||
                    base.revision == 0 && latest.revision != 0) &&
                !_matchesDraft(base, latest, value)) {
              return PrivacyDraftConflict.savedElsewhere;
            }
            return null;
          },
        );
      }

      void change(String? code, EventSharingChoiceEdit apply) {
        if (drafts == null) {
          if (canApplyEdit(current)) c.change(code, apply(c.choice(code)));
          return;
        }
        final latestChoices = choicesWithDraft(
          drafts.value(_draftKey, null),
          drafts.basis(_draftKey),
        );
        final pending = drafts.value<Map<String?, EventSharingChoice>>(
          _draftKey,
          const {},
        );
        final previous = drafts.basis<_EventDraftBasis>(_draftKey);
        // A confirmed first-use readback completes the old preview. A fresh
        // explicit edit starts at that document, even if publication is pending.
        final confirmedPreview =
            previous != null &&
            previous.revision == 0 &&
            _matchesDraft(previous, current, pending);
        // Full draft values are an editor contract, not evidence of an edit.
        // Retain B[s] and its receipt cursor only for scopes actually edited.
        final retained = confirmedPreview
            ? const <String?>{}
            : previous?.editedScopes ?? const <String?>{};
        final base = (
          owner: current.owner,
          memberships: {
            ...current.memberships,
            for (final key in retained.whereType<String>())
              if (previous?.memberships[key] case final String joinedAt)
                key: joinedAt,
          },
          revision: current.revision,
          publicationEnabled: current.publicationEnabled,
          choices: {
            ...current.choices,
            for (final key in retained) key: previous!.choices[key]!,
          },
          revisions: {
            ...current.revisions,
            for (final key in retained) key: previous!.revisions[key]!,
          },
          editedScopes: {...retained, code},
        );
        edit({...latestChoices, code: apply(latestChoices[code]!)}, base);
      }

      Future<void> adopt() async {
        final epoch = drafts!.epoch;
        final confirmed = await confirmPrivacySharingSuggestion(context, [
          strings.text('settings.privacy.events.room'),
          for (final target in targets) target.name,
          strings.text('settings.privacy.suggestion.allEventTypes'),
        ]);
        if (!confirmed || !mounted) return;
        if (c.busy) await c.refresh();
        if (!context.mounted ||
            !identical(PrivacyDraftScope.of(context), drafts) ||
            drafts.epoch != epoch ||
            !identical(
              drafts.value<Map<String?, EventSharingChoice>?>(_draftKey, null),
              draft,
            ) ||
            drafts.saving ||
            !c.canEdit ||
            c.accountKey != owner) {
          return;
        }
        final latest = _readBasis();
        if (memberships.entries.any(
          (entry) => latest.memberships[entry.key] != entry.value,
        )) {
          drafts.rejectEdit(_draftKey, PrivacyDraftConflict.membershipsChanged);
          return;
        }
        if (!_sameSavedSettings(current, latest)) {
          drafts.rejectEdit(_draftKey, PrivacyDraftConflict.savedElsewhere);
          return;
        }
        // Newly joined communities keep their actual choice. Only the
        // identities shown in the dialog can acquire an enabled choice.
        edit(
          {
            ...latest.choices,
            null: initial,
            for (final code in memberships.keys) code: initial,
          },
          (
            owner: latest.owner,
            memberships: latest.memberships,
            revision: latest.revision,
            publicationEnabled: latest.publicationEnabled,
            choices: latest.choices,
            revisions: latest.revisions,
            editedScopes: {null, ...memberships.keys},
          ),
          observed: latest,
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
                      if (conflict != null &&
                          (!_settlementConflict ||
                              conflict ==
                                  PrivacyDraftConflict.membershipsChanged))
                        Semantics(
                          liveRegion: true,
                          child: Text(strings.text(conflict.messageKey)),
                        ),
                      if (_settlementConflict)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            strings.text(
                              'settings.privacy.events.settlementConflict',
                            ),
                          ),
                        ),
                      if (firstUse)
                        PrivacySharingSuggestion(
                          adoptKey: const Key('event-sharing-adopt-suggestion'),
                          onAdopt: canEdit && blockedKey == null ? adopt : null,
                          onVisibilityChanged:
                              widget.onSuggestionVisibilityChanged,
                        ),
                      if (firstUse && blockedKey != null)
                        Text(
                          strings.text(blockedKey),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      if (widenBlocked) ...[
                        SizedBox(height: tokens.space.sm),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            strings.text(
                              'settings.privacy.events.serverUpgradeNotice',
                            ),
                            key: const Key('event-sharing-server-upgrade'),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: tokens.colors.textSecondary),
                          ),
                        ),
                      ],
                      SizedBox(height: tokens.space.md),
                      if (c.snapshot != null && c.targets != null) ...[
                        EventScopeEditor(
                          scopeKey: 'event-room',
                          title: strings.text('settings.privacy.events.room'),
                          description: strings.text(
                            'settings.privacy.events.roomHelp',
                          ),
                          choice: choices[null]!,
                          canEdit: canEdit,
                          blockedKey: blockedKey,
                          onChanged: (value) => change(null, value),
                        ),
                        for (final target in c.targets!.communities) ...[
                          SizedBox(height: tokens.space.md),
                          EventScopeEditor(
                            scopeKey: 'event-${target.code}',
                            title: target.name,
                            leading: CommunityLogo(
                              data: target.logoImageData,
                              size: 36,
                              framed: false,
                            ),
                            description: strings.text(
                              'settings.privacy.events.organizationHelp',
                            ),
                            choice: choices[target.code] ?? saved[target.code]!,
                            canEdit: canEdit,
                            blockedKey: blockedKey,
                            onChanged: (value) => change(target.code, value),
                          ),
                        ],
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
                SharingSettingsWaiting(
                  owner: c,
                  pending: () => c.busy,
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

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_compact_select.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_settings_surface.dart';
import '../official_fleet/official_fleet_audience_picker.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_page.dart';
import 'local_privacy_scope_sections.dart';
import 'local_privacy_settings.dart';
import 'local_privacy_scoped_save.dart';
import 'official_runtime_privacy_port.dart';

class MainFleetRuntimeSharing extends StatelessWidget {
  const MainFleetRuntimeSharing({
    required this.controller,
    required this.onSave,
    this.hangar,
    super.key,
  });

  final LocalPrivacyController controller;
  final Future<bool> Function() onSave;
  final Widget? hangar;

  String? _status(LocalPrivacyController c) => switch ((
    c.publicationView.state,
    c.savedPublicationEnabled,
    c.hasSaved || c.officialScope?.savedForCurrentSource == true,
  )) {
    ('withdrawalPending', _, _) => 'privacy.scope.live.withdrawalPending',
    ('withdrawn', _, _) ||
    (_, false, true) => 'privacy.official.workspace.paused',
    ('applied', _, _) => 'privacy.official.status.applied',
    (_, _, true) => 'privacy.official.status.pending',
    _ => null,
  };

  int _changeCount(LocalPrivacyController c) {
    final scope = c.officialScope;
    if (scope == null) return 1;
    final difference = scope.fields ^ (c.officialDraftFields ?? scope.fields);
    return [
      for (final field in [
        LocalPrivacySettings.presence,
        LocalPrivacySettings.ship,
        LocalPrivacySettings.location,
        LocalPrivacySettings.server,
      ])
        difference & field != 0,
      scope.audienceRankSupported &&
          c.officialDraftAudience != scope.maximumRankValue,
    ].where((changed) => changed).length.clamp(1, 5);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final strings = AppStrings.of(context);
      final status = c.publicationSupported ? _status(c) : null;
      final scope = c.officialScope;
      final loading =
          c.status == LocalPrivacyStatus.initial ||
          c.status == LocalPrivacyStatus.loading ||
          c.officialScopeReading;
      final readingFailed =
          !loading && (c.draft == null || c.officialScopeFailed);
      final canDiscard = !c.saving && !c.publicationBusy;
      final needsRead =
          readingFailed ||
          c.errorKey != null ||
          const {
            OfficialPrivacySaveStage.partial,
            OfficialPrivacySaveStage.unknown,
          }.contains(c.officialSaveStage);
      final busy = c.saving || c.publicationBusy;
      final fields =
          !loading &&
              !needsRead &&
              (scope?.state == 'available' || c.canCancelOfficial)
          ? privacyFieldChoices(
              context,
              fields: c.officialDraftFields ?? 0,
              enabled:
                  c.canEditOfficial ||
                  c.canCancelOfficial && !c.officialCancelSavedScope,
              onChanged: (fields) => c.canEditOfficial
                  ? c.editOfficialFields(fields)
                  : c.chooseCancelSavedOfficialScope(),
            )
          : const <Never>[];
      return Column(
        key: const Key('organization-privacy-pane'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OrganizationSettingsHeading(
                    strings.text('privacy.official.workspace.title'),
                    strings.text('privacy.official.workspace.description'),
                  ),
                  if (status != null && !readingFailed) ...[
                    OrganizationSettingsSurface(
                      padding: const EdgeInsets.all(12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          strings.text(status),
                          key: const Key('organization-privacy-status'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (loading) const LinearProgressIndicator(),
                  if (needsRead)
                    OrganizationSettingsSurface(
                      child: OrganizationSettingsFieldRow(
                        description: strings.text(
                          (c.officialModule.ownerPending
                              ? 'privacy.notice.localRecovering.title'
                              : c.errorKey) ??
                              (c.officialSaveStage ==
                                      OfficialPrivacySaveStage.unknown
                                  ? 'privacy.official.workspace.unknown'
                                  : 'privacy.official.workspace.readFailed'),
                        ),
                        control: TextButton(
                          key: Key(
                            readingFailed
                                ? 'organization-privacy-retry'
                                : 'organization-privacy-reload',
                          ),
                          onPressed: busy
                              ? null
                              : () async {
                                  if (await confirmLocalPrivacyLeave(
                                    context,
                                    c,
                                    save: onSave,
                                    discard: c.discardOfficial,
                                  )) {
                                    // A full reread rebuilds every privacy draft.
                                    // While a community edit is still unsaved,
                                    // reread only the main fleet scope so that
                                    // edit is never dropped (review R1/R2 P1).
                                    if (c.dirty ||
                                        c.draft != null &&
                                            c.officialScopeFailed &&
                                            c.errorKey == null) {
                                      await c.refreshOfficialRuntimePrivacy();
                                    } else {
                                      await c.refresh();
                                    }
                                  }
                                },
                          child: Text(
                            strings.text('privacy.official.workspace.reread'),
                          ),
                        ),
                      ),
                    ),
                  if (!loading && !needsRead && fields.isEmpty)
                    Text(strings.text('privacy.scope.fleet.unavailable')),
                  if (fields.isNotEmpty) ...[
                    _label(
                      context,
                      strings.text('privacy.official.workspace.live'),
                    ),
                    if (scope?.fleetChanged == true ||
                        scope?.canCancel == true &&
                            scope?.savedForCurrentSource != true)
                      Text(strings.text('privacy.official.workspace.previous')),
                    OrganizationSettingsSurface(
                      child: Column(
                        children: [
                          for (final (index, field) in fields.indexed) ...[
                            if (index > 0) const Divider(height: 1),
                            StarBridgeSwitch.tile(
                              controlKey: Key(
                                'privacy-official-fleet-${field.id}',
                              ),
                              label: field.label,
                              subtitle: field.description,
                              value: field.selected,
                              onChanged: field.enabled ? field.onChanged : null,
                              rowBuilder: (control) =>
                                  OrganizationSettingsFieldRow(
                                    title: field.label,
                                    description: field.description,
                                    control: control,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (scope?.audienceRankSupported == true) ...[
                      _label(
                        context,
                        strings.text('privacy.official.workspace.audience'),
                      ),
                      OrganizationSettingsSurface(
                        child: OrganizationSettingsFieldRow(
                          title: strings.text('privacy.official.audienceLabel'),
                          description: strings.text(
                            'privacy.official.workspace.audienceHint',
                          ),
                          control: _audience(context, strings),
                        ),
                      ),
                    ],
                    if (c.officialReconfirmRequired)
                      OrganizationSettingsFieldRow(
                        description: strings.text('privacy.official.reconfirm'),
                        control: TextButton(
                          key: const Key('organization-privacy-reconfirm'),
                          onPressed: c.canSaveOrganization(null)
                              ? () => onSave()
                              : null,
                          child: Text(
                            strings.text(
                              'settings.notification.organization.fleet.save',
                            ),
                          ),
                        ),
                      ),
                  ],
                  if (hangar != null) ...[
                    _label(
                      context,
                      strings.text('privacy.official.workspace.hangar'),
                    ),
                    hangar!,
                  ],
                ],
              ),
            ),
          ),
          if (c.officialDirty)
            OrganizationSettingsSaveBar(
              message: strings
                  .text(
                    'settings.notification.organization.fleet.pendingChanges',
                  )
                  .replaceAll('{count}', '${_changeCount(c)}'),
              discardLabel: strings.text(
                'settings.notification.organization.fleet.discard',
              ),
              saveLabel: strings.text(
                'settings.notification.organization.fleet.save',
              ),
              discardKey: const Key('organization-privacy-discard'),
              saveKey: const Key('organization-privacy-save'),
              onDiscard: canDiscard ? () => c.discardOrganization(null) : null,
              onSave: c.canSaveOrganization(null) ? () => onSave() : null,
            ),
        ],
      );
    },
  );

  Widget _audience(BuildContext context, AppStrings strings) =>
      OrganizationSettingsSurface(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: StarBridgeCompactSelect<int>(
          key: const Key('privacy-official-audience'),
          identity: 'privacy-official-audience',
          controlKey: const Key('privacy-official-audience-control'),
          semanticLabel: strings.text('privacy.official.audienceLabel'),
          value: controller.officialDraftAudience ?? 0,
          options: [
            for (final rank in OfficialFleetAudiencePicker.values)
              StarBridgeSelectOption(
                value: rank ?? 0,
                label: rank == null
                    ? strings.text('privacy.official.audience.all')
                    : strings
                          .text('privacy.official.workspace.atLeast')
                          .replaceAll('{count}', '${6 - rank}'),
              ),
          ],
          // Keep the app font: a bare TextStyle drops the theme family.
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
          onSelected: controller.canEditOfficial
              ? (rank, _) =>
                    controller.editOfficialAudience(rank == 0 ? null : rank)
              : null,
        ),
      );

  Widget _label(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 14,
        color: context.tokens.colors.textSecondary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

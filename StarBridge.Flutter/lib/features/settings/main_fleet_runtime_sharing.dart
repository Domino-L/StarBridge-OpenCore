import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_compact_select.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../shared/remote_image.dart';
import '../communities/community_logo.dart';
import '../official_fleet/official_fleet_audience_picker.dart';
import '../official_fleet/official_fleet_models.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_scoped_save.dart';
import 'local_privacy_settings.dart';
import 'official_runtime_privacy_port.dart';
import 'organization_privacy_editor.dart';
import 'organization_privacy_widgets.dart';
import 'v2/settings_layout.dart';

class MainFleetRuntimeSharing extends StatelessWidget {
  const MainFleetRuntimeSharing({
    required this.controller,
    required this.onSave,
    this.fleet,
    this.hangar,
    super.key,
  });

  final LocalPrivacyController controller;
  final Future<bool> Function() onSave;
  final OfficialFleetSummary? fleet;
  final Widget? hangar;

  static const _bits = [
    LocalPrivacySettings.presence,
    LocalPrivacySettings.server,
    LocalPrivacySettings.ship,
    LocalPrivacySettings.location,
  ];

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

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final queue = privacyQueueFor(c);
    final strings = AppStrings.of(context);
    String t(String key, [int? n]) => orgText(context, key, n);
    return ListenableBuilder(
      listenable: Listenable.merge([c, queue]),
      builder: (context, _) {
        final scope = c.officialScope;
        final epoch = c.scopeEpoch, fleetEpoch = c.officialModule.epoch;
        final group = 'main-fleet-$epoch-$fleetEpoch';
        bool pending(String id) => queue.pending('$group-$id');
        final writing = orgFieldNames.any(pending) || pending('rank');
        final busy = c.saving || c.publicationBusy || queue.busy;
        final loading =
            c.status == LocalPrivacyStatus.initial ||
            c.status == LocalPrivacyStatus.loading ||
            c.officialScopeReading;
        final failed = !loading && (c.draft == null || c.officialScopeFailed);
        final unknown = c.officialSaveStage == OfficialPrivacySaveStage.unknown;
        final needsRead =
            failed ||
            c.needsReload ||
            c.errorKey != null ||
            unknown ||
            c.officialSaveStage == OfficialPrivacySaveStage.partial;
        final available = scope?.state == 'available' && scope?.canSave == true;
        // Disable a pending control. Other fields can enqueue intent during
        // our own write, but never edit the controller until that write ends.
        final editable =
            !loading &&
            !needsRead &&
            available &&
            (writing || !busy && c.canEditOfficial);
        // The Host stores no audience for an empty scope.
        final empty = c.officialDraftFields == 0;
        final rankEnabled = editable && !empty && !pending('rank');
        final status = c.publicationSupported && !failed ? _status(c) : null;
        final failure = c.officialModule.ownerPending
            ? 'privacy.notice.localRecovering.title'
            : switch (c.errorKey ?? queue.errors[group]) {
                'privacy.local.saveFailed' =>
                  'privacy.official.workspace.unknown',
                final key? => key,
                null when unknown => 'privacy.official.workspace.unknown',
                null when needsRead => 'privacy.official.workspace.readFailed',
                _ => null,
              };

        bool current() =>
            epoch == c.scopeEpoch &&
            fleetEpoch == c.officialModule.epoch &&
            scope?.sourceRef == c.officialScope?.sourceRef &&
            scope?.scopeRef == c.officialScope?.scopeRef;

        void change(String id, VoidCallback edit, {bool cancel = false}) {
          if (!current() || pending(id)) return;
          queue.change(
            field: '$group-$id',
            group: group,
            value: true,
            confirmed: () => false,
            submit: (_) async {
              if (!current() ||
                  !(cancel ? c.canCancelOfficial : c.canEditOfficial)) {
                return false;
              }
              var saved = false;
              try {
                edit();
                saved = await onSave();
                return saved;
              } finally {
                if (!saved && current() && c.officialDirty) c.discardOfficial();
              }
            },
            failure: () => c.errorKey ?? 'settings.v2.privacy.saveFailed',
          );
        }

        Widget field(int index) {
          final name = orgFieldNames[index], bit = _bits[index];
          final label = strings.text('settings.v2.privacy.$name');
          final enabled = editable && !pending(name);
          return SettingsRow(
            title: label,
            enabled: enabled,
            trailing: SizedBox(
              width: 32,
              child: StarBridgeCheckboxTile(
                controlKey: Key('privacy-official-fleet-$name'),
                label: label,
                value: (c.officialDraftFields ?? 0) & bit != 0,
                rowBuilder: (control) => control,
                onChanged: !enabled
                    ? null
                    : (value) => change(name, () {
                        // Merge just this bit into the last acknowledged scope.
                        final fields = c.officialScope!.fields;
                        final next = value ? fields | bit : fields & ~bit;
                        c.editOfficialFields(next);
                        if (next == 0 && c.officialDraftAudience != null) {
                          c.editOfficialAudience(null);
                        }
                      }),
              ),
            ),
          );
        }

        return SettingsPageLayout(
          key: const Key('organization-privacy-pane'),
          title: fleet?.name ?? strings.text('privacy.scope.fleet.title'),
          leading: _avatar(),
          embedded: true,
          status: Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (status != null)
                  Text(
                    strings.text(status),
                    key: const Key('organization-privacy-status'),
                  ),
                if (loading) ...[
                  Text(strings.text('privacy.official.loading')),
                  const LinearProgressIndicator(),
                ] else ...[
                  if (busy) Text(strings.text('privacy.local.saving')),
                  if (failure != null) Text(strings.text(failure)),
                  if (needsRead)
                    StarBridgeActionButton(
                      controlKey: Key(
                        failed
                            ? 'organization-privacy-retry'
                            : 'organization-privacy-reload',
                      ),
                      onActivate: busy
                          ? null
                          : (_) async {
                              // A full read would replace unrelated community edits.
                              if (c.dirty ||
                                  c.draft != null &&
                                      c.officialScopeFailed &&
                                      c.errorKey == null) {
                                await c.refreshOfficialRuntimePrivacy();
                              } else {
                                await c.refresh();
                              }
                            },
                      child: Text(
                        strings.text('privacy.official.workspace.reread'),
                      ),
                    ),
                  if (!needsRead && !available)
                    Text(
                      strings.text(
                        c.officialRuntimePrivacySupported
                            ? 'privacy.scope.fleet.readUnavailable'
                            : 'privacy.scope.fleet.unavailable',
                      ),
                    ),
                  if (scope?.fleetChanged == true ||
                      scope?.canCancel == true &&
                          scope?.savedForCurrentSource != true)
                    Text(strings.text('privacy.official.workspace.previous')),
                  if (!needsRead && !available && scope?.canCancel == true)
                    StarBridgeActionButton(
                      onActivate: busy || !c.canCancelOfficial
                          ? null
                          : (_) => change(
                              'cancel',
                              c.chooseCancelSavedOfficialScope,
                              cancel: true,
                            ),
                      child: Text(strings.text('privacy.official.cancel')),
                    ),
                  if (c.officialReconfirmRequired) ...[
                    Text(strings.text('privacy.official.reconfirm')),
                    StarBridgeActionButton(
                      controlKey: const Key('organization-privacy-reconfirm'),
                      onActivate:
                          busy || needsRead || !c.canSaveOrganization(null)
                          ? null
                          : (_) => change('reconfirm', () {}),
                      child: Text(
                        strings.text(
                          'settings.notification.organization.fleet.save',
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          children: [
            Column(
              children: [
                SettingsGroup(
                  title: t('fields'),
                  rows: [for (var i = 0; i < _bits.length; i++) field(i)],
                ),
                const SizedBox(height: 24),
                SettingsGroup(
                  title: t('audience'),
                  footnote:
                      editable && empty && scope?.audienceRankSupported == true
                      ? strings.text('privacy.official.workspace.emptyAudience')
                      : null,
                  rows: [
                    if (scope?.audienceRankSupported == true)
                      SettingsRow(
                        title: t('viewers'),
                        hint: strings.text(
                          'privacy.official.workspace.audienceHint',
                        ),
                        enabled: rankEnabled,
                        trailing: _audience(
                          context,
                          strings,
                          rankEnabled
                              ? (rank) {
                                  if (rank != c.officialDraftAudience) {
                                    change(
                                      'rank',
                                      () => c.editOfficialAudience(rank),
                                    );
                                  }
                                }
                              : null,
                        ),
                      ),
                    SettingsRow(
                      title: t('exceptions'),
                      hint: strings.text(
                        'privacy.official.workspace.exceptionsHint',
                      ),
                      enabled: false,
                      trailing: SettingsChevron(value: t('people', 0)),
                    ),
                  ],
                ),
                if (hangar case final content?) ...[
                  const SizedBox(height: 24),
                  SettingsGroup(
                    title: t('other'),
                    rows: [
                      SettingsRow(
                        title: t('hangar'),
                        trailing: const SettingsChevron(),
                        enabled: !busy && !loading,
                        onActivate: busy || loading
                            ? null
                            : (source) => showStarBridgeDialog<void>(
                                context,
                                source: source,
                                useRootNavigator: false,
                                builder: (context) => StarBridgeAlertDialog(
                                  title: orgText(context, 'hangar'),
                                  maxWidth: 600,
                                  scrollable: true,
                                  content: content,
                                  actions: [
                                    StarBridgeDialogAction.close(
                                      label: strings.text('window.close'),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _avatar() {
    const fallback = CommunityLogo(size: 32, framed: false);
    final logo = fleet?.displayLogoUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox.square(
        dimension: 32,
        child: logo == null
            ? fallback
            : RemoteImage(
                logo,
                kind: RemoteImageResourceKind.organization,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }

  Widget _audience(
    BuildContext context,
    AppStrings strings,
    ValueChanged<int?>? select,
  ) => StarBridgeCompactSelect<int>(
    key: const Key('privacy-official-audience'),
    identity: 'privacy-official-audience',
    controlKey: const Key('privacy-official-audience-control'),
    semanticLabel: orgText(context, 'viewers'),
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
    style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
    onSelected: select == null
        ? null
        : (rank, _) => select(rank == 0 ? null : rank),
  );
}

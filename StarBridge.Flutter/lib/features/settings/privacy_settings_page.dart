import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'direct_message_privacy_module.dart';
import 'direct_message_privacy_setting.dart';
import 'friend_request_privacy_module.dart';
import 'friend_request_privacy_setting.dart';
import 'friend_sharing_controller.dart';
import 'recently_played_privacy_module.dart';
import 'recently_played_privacy_setting.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_page.dart';
import 'local_privacy_scope_sections.dart';
import 'local_privacy_settings.dart';
import 'sync_privacy_module.dart';
import 'organization_privacy_group.dart';
import 'organization_privacy_navigation.dart';
import 'organization_privacy_editor.dart';
import 'privacy_matrix_mapping.dart';
import 'privacy_page_drafts.dart';
import 'privacy_v2_scope.dart';
import 'privacy_bridge_editors.dart';
import 'sharing_consent_view.dart';
import '../communities/community_hangar_sharing_dialog.dart';
import '../communities/community_hangar_sharing_port.dart';
import '../personal_profile/profile_auto_zone.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'event_sharing_page.dart';
import 'game_id_visibility_setting.dart';
import 'v2/settings_layout.dart';
import 'v2/settings_visibility_matrix.dart';

/// One page; the existing account/domain owners still acknowledge each write.
class PrivacySettingsPage extends StatefulWidget {
  const PrivacySettingsPage({
    required this.localPrivacy,
    required this.syncPrivacy,
    this.directMessagePrivacy,
    this.friendRequestPrivacy,
    this.recentlyPlayedPrivacy,
    this.scmOnly,
    this.eventSession,
    this.leaderboardSetting,
    this.shipSharing,
    super.key,
  });
  final LocalPrivacyController localPrivacy;
  final SyncPrivacyModule syncPrivacy;
  final DirectMessagePrivacyModule? directMessagePrivacy;
  final FriendRequestPrivacyModule? friendRequestPrivacy;
  final RecentlyPlayedPrivacyModule? recentlyPlayedPrivacy;
  final ValueListenable<bool>? scmOnly;
  final BridgeClientSession? eventSession;
  final Widget? leaderboardSetting;
  final CommunityHangarSharingPort? shipSharing;
  @override
  State<PrivacySettingsPage> createState() => _PrivacySettingsPageState();
}

class _PrivacySettingsPageState extends State<PrivacySettingsPage> {
  late final queue = privacyQueueFor(widget.localPrivacy);
  late final PrivacyBridgeEditors bridgeEditors;
  FriendSharingController? get friends => bridgeEditors.friends;
  PrivacyPageDrafts get drafts => bridgeEditors.drafts;
  StreamSubscription? _events;
  bool _ownLocalEdit = false;
  int _observedEpoch = 0;
  final _navigation = OrganizationPrivacyNavigationController();
  Future<bool> _allowLeave() async => true;

  LocalPrivacyController get local => widget.localPrivacy;
  String t(String key) => AppStrings.of(context).text(key);
  String v(String key) => t('settings.v2.privacy.$key');

  @override
  void initState() {
    super.initState();
    bridgeEditors = privacyBridgeEditorsFor(
      local,
      widget.eventSession,
      widget.scmOnly,
    );
    bridgeEditors.acquire();
    // This guard belongs to the account editor, including while writes finish
    // after this route has been removed.
    privacyPageLeaveGuards[local] = _allowLeave;
    _observedEpoch = local.scopeEpoch;
    local.addListener(_localChanged);
    local.organizationPrivacy.initialize();
    local.open();
    unawaited(widget.syncPrivacy.initialize());
    unawaited(widget.directMessagePrivacy?.initialize());
    unawaited(widget.friendRequestPrivacy?.initialize());
    unawaited(widget.recentlyPlayedPrivacy?.initialize());
    unawaited(widget.friendRequestPrivacy?.refreshIfUnavailable());
    unawaited(widget.directMessagePrivacy?.refreshIfUnavailable());
    unawaited(widget.recentlyPlayedPrivacy?.refreshIfUnavailable());
    _events = widget.eventSession?.events.listen((event) {
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        queue.retire();
        drafts.discard();
        if (mounted) _navigation.reset();
      }
    });
  }

  // Existing advanced editors edit this same controller. Submit those edits
  // immediately, without bringing back their former page save bar.
  void _localChanged() {
    if (_observedEpoch != local.scopeEpoch) {
      _observedEpoch = local.scopeEpoch;
      queue.retire();
      drafts.discard();
    }
    if (!mounted) return;
    if (_ownLocalEdit ||
        local.organizationPrivacy.writing ||
        !local.dirty ||
        local.saving ||
        local.publicationBusy) {
      return;
    }
    final before = local.savedSettings ?? LocalPrivacySettings.editorDefaults;
    final edited = local.draft!;
    _change(
      'advanced-local',
      'more',
      true,
      () => false,
      (_) => _saveLocal(
        (settings) => privacyRebaseLocal(settings, before, edited),
      ),
    );
  }

  @override
  void dispose() {
    local.closeEditor();
    final leaveEpoch = local.scopeEpoch;
    // Domain owners and account barriers outlive the removed route until all
    // accepted writes have settled. Only then release editor-owned readers.
    unawaited(
      Future.wait([queue.settled, drafts.settled, bridgeEditors.editorsSettled])
          .then((_) async {
            local.removeListener(_localChanged);
            await _events?.cancel();

            if (privacyPageLeaveGuards[local] == _allowLeave) {
              privacyPageLeaveGuards[local] = null;
            }
            if (bridgeEditors.editorErrorKey != null &&
                local.scopeEpoch == leaveEpoch) {
              queue.reportFailure('more', bridgeEditors.editorErrorKey!);
            }
            if (drafts.failed && local.scopeEpoch == leaveEpoch) {
              queue.reportFailure('more', 'privacy.local.saveFailed');
            }
          }),
    );
    _navigation.dispose();
    bridgeEditors.release(
      Future.wait([queue.settled, drafts.settled, bridgeEditors.editorsSettled])
          .then((_) {}),
      () {},
    );
    super.dispose();
  }

  Future<bool> _saveLocal(
    LocalPrivacySettings Function(LocalPrivacySettings) edit, {
    int? officialFields,
  }) async {
    if (!local.canEdit || local.draft == null) return false;
    _ownLocalEdit = true;
    try {
      if (officialFields == null) {
        local.edit(
          edit(local.savedSettings ?? LocalPrivacySettings.editorDefaults),
        );
      } else {
        if (!local.canEditOfficial) return false;
        local.editOfficialFields(officialFields);
      }
      final ok = await local.save(
        explicitEditsOnly: true,
        officialOnly: officialFields != null,
      );
      if (!ok) {
        final reason = local.errorKey;
        local.discard();
        local.errorKey = reason;
      }
      return ok;
    } finally {
      _ownLocalEdit = false;
    }
  }

  void _change(
    String id,
    String group,
    bool next,
    bool Function() confirmed,
    Future<bool> Function(bool) submit, {
    String Function()? failure,
  }) {
    final epoch = local.scopeEpoch;
    queue.change(
      field: id,
      group: group,
      value: next,
      confirmed: confirmed,
      submit: (value) =>
          epoch == local.scopeEpoch ? submit(value) : Future.value(false),
      failure: failure ?? () => local.errorKey ?? 'privacy.local.saveFailed',
    );
  }

  bool _matrixValue(String row, int column) {
    final bit = privacyLocalBits[row]!;
    final settings = local.savedSettings ?? local.draft;
    if (column == 0) {
      if (friends != null) {
        return friends!.fields &
                (row == 'presence'
                    ? 1
                    : row == 'server'
                    ? 4
                    : privacyFriendBits[row]!) !=
            0;
      }
      final defaults =
          widget.syncPrivacy.projection.value.settings?.friendDefaults;
      return defaults != null && privacyFriendValue(defaults, row);
    }
    if (settings == null) return false;
    if (column == 1) return settings.roomFields & bit != 0;
    if (column == 2) return (local.officialScope?.fields ?? 0) & bit != 0;
    return local.organizationPrivacy.fields & bit != 0;
  }

  bool _offered(int column) => switch (column) {
    0 =>
      friends != null
          ? friends!.snapshot != null
          : widget.syncPrivacy.projection.value.settings != null,
    1 => local.draft != null,
    2 =>
      local.officialRuntimePrivacySupported &&
          local.officialScope?.state == 'available' &&
          local.officialScope?.canSave == true,
    _ =>
      local.organizationPrivacy.ready &&
          local.communitySharingSupported &&
          !local.communityTargetsFailed &&
          local.communityTargets != null &&
          local.communityTargets!.communities.isNotEmpty,
  };

  void _matrixChange(String row, int column, bool next) {
    final id = 'matrix-$row-$column';
    _change(
      id,
      'matrix',
      next,
      () => _matrixValue(row, column),
      (value) async {
        if (column == 0) {
          final owner = friends;
          if (owner != null) {
            if (!owner.canEdit) return false;
            final fields = privacySetBit(
              owner.fields,
              privacyFriendBits[row]!,
              value,
            );
            await owner.saveFields(fields);
            return owner.error == null && owner.fields == fields;
          }
          final current = widget.syncPrivacy.projection.value.settings;
          return current != null &&
              await widget.syncPrivacy.save(
                current.copyWith(
                  friendDefaults: privacyEditFriend(
                    current.friendDefaults,
                    row,
                    value,
                  ),
                ),
              );
        }
        if (column == 1) {
          return _saveLocal((s) => privacyEditRoom(s, row, value));
        }
        if (column == 2) {
          return _saveLocal(
            (s) => s,
            officialFields: privacySetBit(
              local.officialDraftFields ?? 0,
              privacyLocalBits[row]!,
              value,
            ),
          );
        }
        return local.organizationPrivacy.setDefault(
          privacySetBit(
            local.organizationPrivacy.fields,
            privacyLocalBits[row]!,
            value,
          ),
        );
      },
      failure: () {
        if (column == 0 && friends?.error != null) {
          return sharingBlockedKey(friends?.error) ??
              'settings.privacy.friends.unavailable';
        }
        return local.errorKey ?? 'privacy.local.saveFailed';
      },
    );
  }

  String _roomSummary(int fields) {
    final count = [1, 2, 4, 8].where((bit) => fields & bit != 0).length;
    return count == 0
        ? v('roomNone')
        : v('roomCount').replaceAll('{n}', '$count');
  }

  Widget _switch(
    String id,
    String title,
    String hint,
    bool confirmed,
    ValueChanged<bool>? onChanged,
  ) => SettingsRow(
    id: id,
    title: title,
    enabled: onChanged != null,
    hint: hint,
    trailing: StarBridgeSwitch(
      controlKey: Key(id),
      label: title,
      value: queue.value(id, confirmed),
      onChanged: onChanged,
    ),
    below: queue.pending(id) ? Text(t('privacy.local.saving')) : null,
  );

  String _columnReason(String column, String reason) =>
      Localizations.localeOf(context).languageCode == 'zh'
      ? '$column：$reason'
      : '$column: $reason';

  String? _error(String group) {
    final key = queue.errors[group];
    return key == null
        ? null
        : t(
            key == 'privacy.local.saveFailed'
                ? 'settings.v2.privacy.saveFailed'
                : key,
          );
  }

  @override
  Widget build(BuildContext context) => PrivacyV2Scope(
    queue: queue,
    child: PrivacyDraftScope(
      drafts: drafts,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          local,
          local.organizationPrivacy,
          queue,
          drafts,
          bridgeEditors,
          widget.syncPrivacy.projection,
          ?friends,
        ]),
        builder: (context, _) {
          final settings = local.savedSettings ?? local.draft;
          return OrganizationPrivacyNavigation(
            controller: _navigation,
            privacy: local,
            editors: bridgeEditors,
            hangar: widget.shipSharing,
            sections: {
              if (widget.eventSession case final session?) ...{
                'events': (
                  v('events'),
                  (_) => EventSharingPage(
                    session: session,
                    embedded: true,
                    controllerFactory: () => bridgeEditors.events,
                    scmOnly: widget.scmOnly,
                    enabled: settings?.publicationEnabled != false,
                    onOpenOrganizations: _navigation.openAll,
                  ),
                ),
                'gameId': (
                  v('gameId'),
                  (_) => GameIdVisibilitySetting(
                    session: session,
                    enabled: settings?.publicationEnabled != false,
                    controllerFactory: () => bridgeEditors.gameId,
                  ),
                ),
              },
              if (local.draft != null)
                'room': (
                  v('roomDisclosure'),
                  (_) => LocalPrivacyRoomSection(controller: local),
                ),
            },
            main: SettingsPageLayout(
              key: const Key('privacy-settings-page'),
              title: v('title'),
              description: v('description'),
              status: Semantics(
                liveRegion: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 24),
                  child: Text(
                    bridgeEditors.savingEditors
                        ? t('privacy.local.saving')
                        : bridgeEditors.editorErrorKey == null
                        ? ''
                        : '${v('saveFailed')} ${t(bridgeEditors.editorErrorKey!)}',
                  ),
                ),
              ),
              children: [
                SettingsGroup(
                  title: v('live'),
                  footnoteWarning: _error('live') != null,
                  footnote:
                      _error('live') ??
                      (local.status == LocalPrivacyStatus.ready ||
                              local.errorKey == null
                          ? null
                          : t(local.errorKey!)),
                  rows: [
                    _switch(
                      'privacy-live-sharing',
                      v('master'),
                      settings == null
                          ? t('settings.privacy.page.notLoaded')
                          : v('defaultOn'),
                      settings?.publicationEnabled ?? true,
                      settings == null
                          ? null
                          : (next) => _change(
                              'privacy-live-sharing',
                              'live',
                              next,
                              () =>
                                  local.savedSettings?.publicationEnabled ??
                                  true,
                              (value) => _saveLocal(
                                (s) => s.copyWith(publicationEnabled: value),
                              ),
                            ),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: v('matrix'),
                  footnoteWarning: _error('matrix') != null,
                  // Each reason names its column, so a greyed column is never
                  // left unexplained.
                  footnote: [
                    if (!_offered(0))
                      _columnReason(
                        v('friends'),
                        t('settings.privacy.friends.unavailable'),
                      ),
                    if (!_offered(1))
                      _columnReason(
                        v('room'),
                        t('settings.privacy.page.notLoaded'),
                      ),
                    if (local.officialReconfirmRequired) v('reconfirm'),
                    if (!_offered(2))
                      _columnReason(
                        v('fleet'),
                        t(
                          !local.officialRuntimePrivacySupported
                              ? 'privacy.scope.fleet.unavailable'
                              : local.officialScopeFailed
                              ? 'privacy.official.failed'
                              : local.officialScopeReading
                              ? 'privacy.official.loading'
                              : 'privacy.official.unavailable',
                        ),
                      ),
                    _columnReason(
                      v('organizationDefault'),
                      v(
                        !local.communitySharingSupported
                            ? 'organizationsUnsupported'
                            : local.communityTargetsFailed
                            ? 'organizationsFailed'
                            : local.communityTargets == null
                            ? 'organizationsLoading'
                            : local.communityTargets!.communities.isEmpty
                            ? 'organizationsNone'
                            : 'organizationsAppliesToAll',
                      ),
                    ),
                    if (_error('matrix') != null) _error('matrix')!,
                  ].join('\n'),
                  rows: [
                    KeyedSubtree(
                      key: settingsRowKey('privacy-matrix'),
                      child: SettingsVisibilityMatrix(
                        columns: [
                          v('friends'),
                          v('room'),
                          v('fleet'),
                          v('organizationDefault'),
                        ],
                        rows: [
                          for (final row in privacyMatrixRows) (row, v(row)),
                        ],
                        cell: (row, column) => !_offered(column)
                            ? VisibilityCell.unavailable
                            : queue.pending('matrix-$row-$column')
                            ? VisibilityCell.pending
                            : _matrixValue(row, column)
                            ? VisibilityCell.on
                            : VisibilityCell.off,
                        pendingValue: (row, column) => queue.value(
                          'matrix-$row-$column',
                          _matrixValue(row, column),
                        ),
                        semanticCell: (row, column) =>
                            '${[v('friends'), v('room'), v('fleet'), v('organizationDefault')][column]} · ${v(row)}',
                        onChanged: _matrixChange,
                      ),
                    ),
                  ],
                ),
                OrganizationPrivacyGroup(
                  controller: local,
                  onOpen: _navigation.openDetail,
                  onOpenAll: _navigation.openAll,
                ),
                SettingsGroup(
                  title: v('contact'),
                  footnote: _error('contact'),
                  rows: [
                    FriendRequestPrivacySetting(
                      module: widget.friendRequestPrivacy,
                    ),
                    DirectMessagePrivacySetting(
                      module: widget.directMessagePrivacy,
                    ),
                    RecentlyPlayedPrivacySetting(
                      module: widget.recentlyPlayedPrivacy,
                      scmOnly: widget.scmOnly,
                    ),
                    // Coming later: a greyed switch with the reason, not a
                    // bare sentence.
                    widget.leaderboardSetting ??
                        _switch(
                          'privacy-leaderboard',
                          v('leaderboard'),
                          v('leaderboardUnavailable'),
                          false,
                          null,
                        ),
                    if (ProfileAutoZoneScope.of(context) case final zone?)
                      _switch(
                        'privacy-auto-zone',
                        t('profile.collab.autoZone'),
                        t(
                          zone.inherited
                              ? 'profile.collab.autoZoneInherited'
                              : 'profile.collab.autoZoneHint',
                        ),
                        zone.enabled,
                        zone.onChanged,
                      ),
                  ],
                ),
                SettingsGroup(
                  footnote: queue.pending('advanced-local')
                      ? t('privacy.local.saving')
                      : _error('more') ??
                            (drafts.failed ? v('saveFailed') : null) ??
                            (widget.eventSession == null ||
                                    widget
                                            .shipSharing
                                            ?.hangarSharingAvailable !=
                                        true
                                ? v('greyUnavailable')
                                : null),
                  rows: [
                    KeyedSubtree(
                      key: settingsRowKey('privacy-more'),
                      child: SettingsMoreRows(
                        label: v('more'),
                        countLabel: v('five'),
                        rows: [
                          _switch(
                            'privacy-confirmed-location',
                            v('confirmedLocation'),
                            v('defaultOn'),
                            settings?.effectiveHideLowConfidenceLocation ??
                                true,
                            local.locationConfidenceSupported &&
                                    settings != null
                                ? (next) => _change(
                                    'privacy-confirmed-location',
                                    'more',
                                    next,
                                    () =>
                                        local
                                            .savedSettings
                                            ?.effectiveHideLowConfidenceLocation ??
                                        true,
                                    (value) => _saveLocal(
                                      (s) => s.copyWith(
                                        hideLowConfidenceLocation: value,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          SettingsRow(
                            id: 'privacy-events',
                            title: v('events'),
                            hint: v('eventsHint'),
                            enabled: widget.eventSession != null,
                            trailing: const SettingsChevron(),
                            onActivate: widget.eventSession == null
                                ? null
                                : (_) => _navigation.openSection('events'),
                          ),
                          SettingsRow(
                            id: 'privacy-game-id',
                            title: v('gameId'),
                            hint: v('gameIdHint'),
                            enabled: widget.eventSession != null,
                            trailing: const SettingsChevron(),
                            onActivate: widget.eventSession == null
                                ? null
                                : (_) => _navigation.openSection('gameId'),
                          ),
                          SettingsRow(
                            id: 'privacy-room-disclosure',
                            title: v('roomDisclosure'),
                            hint: v('roomDisclosureHint'),
                            enabled: local.draft != null,
                            trailing: SettingsChevron(
                              value: local.draft == null
                                  ? null
                                  : _roomSummary(local.draft!.roomFields),
                            ),
                            onActivate: local.draft == null
                                ? null
                                : (_) => _navigation.openSection('room'),
                          ),
                          SettingsRow(
                            title: v('ships'),
                            enabled:
                                widget.shipSharing?.hangarSharingAvailable ==
                                true,
                            trailing: const SettingsChevron(),
                            onActivate:
                                widget.shipSharing?.hangarSharingAvailable ==
                                    true
                                ? (_) => showStarBridgeDialog<bool>(
                                    context,
                                    barrierDismissible: false,
                                    builder: (_) =>
                                        CommunityHangarSharingDialog(
                                          port: widget.shipSharing!,
                                        ),
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

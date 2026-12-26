import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_danger_confirm.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../communities/communities_module.dart';
import '../communities/community_workspace_management_chrome.dart';
import '../communities/community_settings_workspace.dart'
    show communitySettingsText;
import 'organization_governance_port.dart';
import 'organization_governance_copy.dart';

export 'organization_governance_copy.dart' show organizationGovernanceText;
import 'organization_evidence_refresh.dart';
import 'organization_settings_layout.dart';
import 'organization_settings_surface.dart';
import 'organization_identity_card.dart';
import '../settings/organization_notification_leave_guard.dart';

/// One more left-hand section beside the permissions read.
@immutable
final class OrganizationGovernancePane {
  const OrganizationGovernancePane({
    required this.id,
    required this.icon,
    required this.builder,
    this.group,
    this.retainState = false,
    this.ownsScroll = false,
    this.confirmLeave,
  });
  final String id;
  final StandardIconSemantic icon;
  final String? group;
  final bool retainState, ownsScroll;
  final Future<bool> Function()? confirmLeave;

  /// Receives the way to switch to another section.
  final Widget Function(Future<void> Function(String) select) builder;
}

class OrganizationGovernanceSettings extends StatefulWidget {
  const OrganizationGovernanceSettings({
    required this.port,
    required this.sourceRef,
    required this.name,
    required this.onBack,
    this.panesBefore = const [],
    this.panesAfter = const [],
    this.label,
    this.initialPane = 'permissions',
    this.permissionsGroup,
    this.mainFleet = false,
    this.identity,
    this.buildExtraRoles,
    this.onAuthorityRead,
    this.onAuthorityUnavailable,
    super.key,
  });
  final OrganizationGovernancePort port;

  /// Every completed read of the viewer's rights, on entry and after enabling
  /// or revoking, for what the rest of the organization page derives from them.
  final ValueChanged<OrganizationGovernanceContext>? onAuthorityRead;
  final ValueChanged<String>? onAuthorityUnavailable;
  final String sourceRef, name;
  final Future<void> Function() onBack;
  final List<OrganizationGovernancePane> panesBefore, panesAfter;

  /// Names the extra panes and groups; permissions keep their own copy.
  final String Function(String)? label;
  final String initialPane;
  final String? permissionsGroup;
  final bool mainFleet;
  final OrganizationIdentityDisplay? identity;
  final Widget? Function(OrganizationGovernanceContext)? buildExtraRoles;
  @override
  State<OrganizationGovernanceSettings> createState() => _SettingsState();
}

class _SettingsState extends State<OrganizationGovernanceSettings> {
  late String _selected = widget.initialPane;
  late StreamSubscription<void> _subscription;
  OrganizationGovernanceContext? _context;
  String? _error;
  bool _loading = false, _writing = false;
  bool _refreshingEvidence = false;
  int _epoch = 0, _writeEpoch = 0;
  int _refreshIdentity = 0;
  final _visitedPanes = <String>{};
  bool _changingPane = false;

  /// The whole request whose outcome is unknown: a retry repeats exactly it
  /// (same id, same expected revision) instead of creating a second intent.
  ({bool active, String id, int revision, String source})? _pendingIntent;

  void _retireWrite() {
    ++_writeEpoch;
    _writing = false;
    _refreshingEvidence = false;
    _pendingIntent = null;
    _writeResult = null;
  }

  String? _writeResult;

  /// D8: the last write revoked your management; said once, above the panel.
  bool _revoked = false;
  void _bind() {
    final port = widget.port, source = widget.sourceRef;
    _subscription = port.invalidations.listen((_) {
      if (!mounted || widget.port != port || widget.sourceRef != source) return;
      ++_epoch;
      ++_refreshIdentity;
      setState(() {
        _retireWrite();
        _context = null;
        _error = 'identityUnavailable';
        _loading = false;
      });
    });
    unawaited(_read());
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant OrganizationGovernanceSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port ||
        oldWidget.sourceRef != widget.sourceRef) {
      ++_epoch;
      ++_refreshIdentity;
      unawaited(_subscription.cancel());
      _context = null;
      _visitedPanes.clear();
      _loading = false;
      _retireWrite();
      _bind();
    }
  }

  Future<void> _read() async {
    if (_loading || _writing || _refreshingEvidence) return;
    final epoch = ++_epoch, port = widget.port, source = widget.sourceRef;
    setState(() {
      _loading = true;
      _context = null;
      _error = null;
    });
    try {
      final result = await port.read(source);
      if (mounted &&
          epoch == _epoch &&
          widget.port == port &&
          widget.sourceRef == source) {
        setState(() => _context = result);
        widget.onAuthorityRead?.call(result);
      }
    } catch (error) {
      if (mounted && epoch == _epoch) {
        final code = error is CommunityFailure ? error.code : 'dataInvalid';
        setState(() => _error = code);
        widget.onAuthorityUnavailable?.call(code);
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    ++_epoch;
    unawaited(_subscription.cancel());
    super.dispose();
  }

  String t(String key) {
    if (key == 'title') return communitySettingsText(context, 'title');
    final copy =
        (widget.mainFleet ? organizationGovernanceCopy['fleet.$key'] : null) ??
        organizationGovernanceCopy[key];
    if (copy == null) throw StateError('Missing governance copy: $key');
    final locale = AppStrings.of(context).locale;
    return locale.languageCode == 'en'
        ? copy.$3
        : locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK'
        ? copy.$2
        : copy.$1;
  }

  static String _newOperationId() {
    final random = math.Random.secure();
    return List.generate(
      24,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
  }

  Future<void> _setActivation(bool active) async {
    final value = _context, port = widget.port, source = widget.sourceRef;
    if (value == null || _writing || _refreshingEvidence || !port.canActivate) {
      return;
    }
    final pending = _pendingIntent;
    final intent =
        pending != null && pending.active == active && pending.source == source
        ? pending
        : (
            active: active,
            id: _newOperationId(),
            revision: value.policyRevision,
            source: source,
          );
    final epoch = ++_writeEpoch;
    setState(() {
      _writing = true;
      _writeResult = null;
      _revoked = false;
    });
    String result;
    try {
      final outcome = await port.setActivation(
        source,
        active: active,
        operationId: intent.id,
        expectedPolicyRevision: intent.revision,
      );
      result = outcome.state;
    } on CommunityFailure catch (error) {
      result = error.code;
    } on Object {
      result = 'outcomeUnknown';
    }
    // An invalidation or a new source already retired this write.
    if (!mounted || epoch != _writeEpoch) return;
    setState(() {
      _writing = false;
      // 'unavailable' means this attempt never left Host, which says nothing
      // about an earlier unknown write: it stays pending with its original id.
      _pendingIntent = switch (result) {
        'outcomeUnknown' => intent,
        'unavailable' => pending,
        _ => null,
      };
      _writeResult = result;
      _revoked = !active && (result == 'accepted' || result == 'duplicate');
    });
    // Success, a stale revision or lost rights: show the server's view.
    if (const {
      'accepted',
      'duplicate',
      'conflict',
      'notAllowed',
    }.contains(result)) {
      await _read();
      if (mounted) setState(() => _writeResult = result);
    }
  }

  String? _decisionState(OrganizationGovernanceContext value, String action) {
    for (final d in value.rootControls) {
      if (d.key == action) return d.state.name;
    }
    return null;
  }

  Widget _leaderPanel(OrganizationGovernanceContext value) {
    final text = Theme.of(context).textTheme;
    final canActivate = _decisionState(value, 'activate') == 'allowed';
    final activated = _decisionState(value, 'delegate') == 'allowed';
    final writable =
        widget.port.canActivate &&
        !_writing &&
        !_loading &&
        !_refreshingEvidence;
    final unknown = _pendingIntent;
    final updated = value.membershipUpdatedAt;
    final showControls =
        widget.port.canActivate &&
        (canActivate || activated || unknown != null);
    if (widget.mainFleet &&
        !showControls &&
        _writeResult == null &&
        !_revoked &&
        !_writing) {
      return const SizedBox.shrink();
    }
    final hint = t(activated ? 'activeHint' : 'activateHint');
    final action = _activationButton(
      activated,
      enabled:
          writable && (activated || canActivate || unknown?.active == true),
    );
    final controls = Column(
      key: const Key('governance-leader-panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.mainFleet && value.role != null)
          Text(
            t('role.${value.role}'),
            key: const Key('governance-role'),
            style: text.titleMedium,
          ),
        if (!widget.mainFleet && value.evidenceStale) ...[
          const SizedBox(height: 6),
          Text(
            updated == null
                ? t('stale')
                : t('staleSince').replaceAll(
                    '{time}',
                    '${MaterialLocalizations.of(context).formatShortDate(updated.toLocal())} '
                        '${TimeOfDay.fromDateTime(updated.toLocal()).format(context)}',
                  ),
            key: const Key('governance-stale'),
            style: text.bodySmall,
          ),
        ],
        // Entries follow the relay's decisions; the role above is display.
        if (showControls)
          if (widget.mainFleet)
            OrganizationSettingsFieldRow(
              title: t(activated ? 'managementEnabled' : 'managementDisabled'),
              description: hint,
              control: action,
            )
          else ...[
            const SizedBox(height: 10),
            Text(hint, style: text.bodySmall),
            const SizedBox(height: 8),
            action,
          ],
        if (widget.mainFleet && _revoked)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _revokedText(),
          ),
        if (_writing) const LinearProgressIndicator(),
        if (_writeResult case final result?
            when result != 'accepted' && result != 'duplicate')
          Text(
            t(
              organizationGovernanceCopy.containsKey('write.$result')
                  ? 'write.$result'
                  : 'write.unavailable',
            ),
            key: const Key('governance-write-result'),
            style: text.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
    if (!widget.mainFleet) return controls;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        Text(t('leaderActions'), style: text.titleMedium),
        const SizedBox(height: 8),
        OrganizationSettingsSurface(
          border: context.tokens.colors.warning,
          child: controls,
        ),
      ],
    );
  }

  Widget _revokedText() =>
      Text(t('write.revoked'), key: const Key('governance-revoked'));

  Widget _activationButton(bool active, {required bool enabled}) {
    if (!active) {
      return StarBridgeActionButton(
        controlKey: const Key('governance-enable'),
        kind: StarBridgeActionKind.primary,
        onActivate: enabled ? (_) => _setActivation(true) : null,
        child: Text(t('activateMine')),
      );
    }
    return StarBridgeActionButton(
      controlKey: const Key('governance-disable'),
      kind: StarBridgeActionKind.secondary,
      nativeStyle: widget.mainFleet
          ? ButtonStyle(
              foregroundColor: WidgetStatePropertyAll(
                Theme.of(context).colorScheme.error,
              ),
            )
          : null,
      onActivate: enabled
          ? (source) async {
              final confirmed = await showStarBridgeDangerConfirm(
                context,
                source: source,
                title: t('revokeConfirmTitle'),
                message: t('activeHint'),
                actionLabel: t('revokeMine'),
              );
              if (confirmed && mounted) await _setActivation(false);
            }
          : null,
      child: Text(t('revokeMine')),
    );
  }

  Widget _frame(Widget child) => widget.mainFleet
      ? Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1008),
            child: Padding(padding: const EdgeInsets.all(24), child: child),
          ),
        )
      : child;

  Widget? _evidence() {
    final port = widget.port;
    if (port is! OrganizationEvidenceRefreshPort) return null;
    final refresh = port as OrganizationEvidenceRefreshPort;
    if (!refresh.canRefreshEvidence) return null;
    return OrganizationEvidenceRefresh(
      key: ValueKey((port, widget.sourceRef, _refreshIdentity)),
      port: refresh,
      text: t,
      alwaysShow: widget.mainFleet,
      enabled: !_loading && !_writing,
      onBusyChanged: (value) => setState(() => _refreshingEvidence = value),
      stale:
          _context?.evidenceStale == true ||
          _error == 'membershipEvidenceStale',
      onRequested: _read,
    );
  }

  Widget _decision(OrganizationGovernanceDecision decision) => ListTile(
    key: ValueKey('governance-${decision.key}'),
    dense: true,
    title: Text(t(decision.key)),
    subtitle: Text(t(decision.state.name)),
    trailing: decision.reason == 'notGranted' ? Text(t('notGranted')) : null,
  );
  Future<void> _select(
    String id,
    String selected,
    OrganizationGovernancePane? pane,
  ) async {
    if (id == selected || _changingPane) return;
    _changingPane = true;
    try {
      if (await _confirmPaneLeave(pane) && mounted) {
        setState(() => _selected = id);
      }
    } finally {
      _changingPane = false;
    }
  }

  Future<bool> _confirmPaneLeave(OrganizationGovernancePane? pane) async {
    if (widget.mainFleet && await pane?.confirmLeave?.call() == false) {
      return false;
    }
    return confirmOrganizationNotificationLeave();
  }

  @override
  Widget build(BuildContext context) {
    final panes = [...widget.panesBefore, ...widget.panesAfter];
    final extra = {for (final pane in panes) pane.id};
    // A pane the viewer lost (a permission changed) falls back to the first.
    final selected = _selected == 'permissions' || extra.contains(_selected)
        ? _selected
        : panes.isEmpty
        ? 'permissions'
        : panes.first.id;
    final selectedPane = panes.where((pane) => pane.id == selected).firstOrNull;
    _visitedPanes.add(selected);
    final evidence = _evidence();
    final authority = _context;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        communityWorkspaceManagementHeader(
          context,
          name: widget.name,
          onBack: () async {
            if (await _confirmPaneLeave(selectedPane) && mounted) {
              await widget.onBack();
            }
          },
          onRefresh: _loading || _writing || _refreshingEvidence
              ? () async {}
              : _read,
        ),
        const SizedBox(height: 12),
        Expanded(
          child: OrganizationSettingsLayout(
            identity: 'official-fleet-settings',
            mainFleet: widget.mainFleet,
            selected: selected,
            sections: [
              for (final pane in widget.panesBefore)
                (id: pane.id, icon: pane.icon, group: pane.group),
              (
                id: 'permissions',
                icon: StandardIconSemantic.adminPanelSettings,
                group: widget.permissionsGroup,
              ),
              for (final pane in widget.panesAfter)
                (id: pane.id, icon: pane.icon, group: pane.group),
            ],
            label: (key) =>
                key == 'title' ||
                    organizationGovernanceCopy.containsKey(key) &&
                        !extra.contains(key)
                ? t(key)
                : widget.label?.call(key) ?? t(key),
            onSelected: (id) => _select(id, selected, selectedPane),
            content: IndexedStack(
              index: selectedPane == null
                  ? panes.length
                  : panes.indexOf(selectedPane),
              children: [
                for (final pane in panes)
                  if (pane.id == selected ||
                      pane.retainState && _visitedPanes.contains(pane.id))
                    KeyedSubtree(
                      key: ValueKey('official-fleet-manage-${pane.id}'),
                      child: TickerMode(
                        enabled: pane.id == selected,
                        child: pane.ownsScroll
                            ? _frame(
                                pane.builder(
                                  (id) => _select(id, selected, selectedPane),
                                ),
                              )
                            : SingleChildScrollView(
                                padding: widget.mainFleet
                                    ? EdgeInsets.zero
                                    : const EdgeInsets.all(20),
                                child: _frame(
                                  pane.builder(
                                    (id) => _select(id, selected, selectedPane),
                                  ),
                                ),
                              ),
                      ),
                    )
                  else
                    SizedBox.shrink(key: ValueKey(pane.id)),
                SingleChildScrollView(
                  key: const Key('official-fleet-governance-content'),
                  padding: widget.mainFleet
                      ? EdgeInsets.zero
                      : const EdgeInsets.all(20),
                  child: _frame(
                    Column(
                      crossAxisAlignment: widget.mainFleet
                          ? CrossAxisAlignment.stretch
                          : CrossAxisAlignment.start,
                      children: [
                        if (widget.mainFleet)
                          OrganizationSettingsHeading(
                            t('permissions'),
                            t('identityHelp'),
                          ),
                        if (_loading) const LinearProgressIndicator(),
                        if (_error != null)
                          Text(
                            t(switch (_error) {
                              'upgradeRequired' => 'oldHost',
                              'membershipEvidenceStale' => 'stale',
                              _ => 'readUnavailable',
                            }),
                            key: const Key('governance-unavailable'),
                          ),
                        // D5: a read that failed or was retired can be retried
                        // here, not only from the header icon.
                        if (_error != null && !_loading)
                          StarBridgeActionButton(
                            controlKey: const Key('governance-reload'),
                            kind: StarBridgeActionKind.quiet,
                            onActivate: (_) => _read(),
                            child: Text(t('reload')),
                          ),
                        if (_revoked &&
                            (!widget.mainFleet || authority == null))
                          _revokedText(),
                        if (widget.mainFleet) ...[
                          if (widget.identity != null ||
                              evidence != null ||
                              authority != null)
                            OrganizationIdentityCard(
                              value: authority,
                              identity: widget.identity,
                              text: t,
                              refresh: evidence,
                              extraRoles:
                                  selected == 'permissions' && authority != null
                                  ? widget.buildExtraRoles?.call(authority)
                                  : null,
                            ),
                          if (authority case final value?) ...[
                            OrganizationIdentityCapabilities(
                              value: value,
                              text: t,
                            ),
                            _leaderPanel(value),
                          ],
                        ] else ...[
                          if (_context case final value?) _leaderPanel(value),
                          ?evidence,
                          if (_context case final value?) ...[
                            Text(
                              t('permissions'),
                              key: const Key('governance-permissions'),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(t('useOnly')),
                            for (final decision in value.capabilities)
                              _decision(decision),
                            const Divider(),
                            Text(
                              t('rootAuthority'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              t(value.rootProviderState),
                              key: const Key('governance-root-provider'),
                            ),
                            for (final decision in value.rootControls)
                              _decision(decision),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

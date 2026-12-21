import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_switch.dart';
import '../../app/localization/app_strings.dart';
import '../communities/community_hangar_sharing_port.dart';
import '../communities/community_organization_sharing_adapter.dart';
import 'community_sharing.dart';
import 'organization_privacy_widgets.dart';
import 'sharing_consent_view.dart';
import 'v2/settings_layout.dart';

/// One organization's hangar sharing as a switch. The full list of
/// organizations stays on the privacy page (机库共享).
class OrganizationHangarSwitchRow extends StatefulWidget {
  const OrganizationHangarSwitchRow({
    required this.port,
    required this.target,
    required this.enabled,
    super.key,
  });
  final CommunityHangarSharingPort? port;
  final CommunitySharingTarget target;
  final bool enabled;

  @override
  State<OrganizationHangarSwitchRow> createState() => _HangarSwitchState();
}

class _HangarSwitchState extends State<OrganizationHangarSwitchRow> {
  CommunityHangarSharing? _sharing;
  CommunityOrganizationSharingAdapter? _adapter;
  StreamSubscription<void>? _changes;
  bool _busy = false, _failed = false, _readFailed = false;

  bool get _available => widget.port?.hangarSharingAvailable == true;

  SharingConsentView? get _consent =>
      widget.port == null ? null : sharingConsentViews[widget.port!];

  CommunityHangarOption? get _option => _sharing?.options
      .where(
        (o) =>
            o.communityCode?.toLowerCase() == widget.target.code.toLowerCase(),
      )
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    if (_available) {
      _adapter = CommunityOrganizationSharingAdapter(widget.port!);
      _changes = widget.port!.invalidations.listen((_) => unawaited(_read()));
      unawaited(_read());
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    unawaited(_adapter?.close());
    super.dispose();
  }

  /// Display only: a plain read, without the first-use pending capture.
  Future<void> _read() async {
    try {
      final sharing = await widget.port!.readHangarSharing();
      if (mounted) {
        setState(() {
          _sharing = sharing;
          _readFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _readFailed = true);
    }
  }

  /// Saves through the community adapter like the 机库共享 dialog: a fresh
  /// read (edit references expire), the pending first-use choice wrapped,
  /// memberships checked. Images are not re-sent.
  Future<void> _set(bool value) async {
    final adapter = _adapter;
    if (adapter == null || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    var failed = true;
    try {
      final draft = await adapter.read(null);
      final ref = adapter.referenceFor(widget.target.code);
      if (ref != null && draft.explicit) {
        final refs = draft.selectedRefs.toSet();
        value ? refs.add(ref) : refs.remove(ref);
        final outcome = await adapter.save(
          draft.editRef,
          null,
          null,
          refs.toList(),
        );
        failed = outcome.status != 'accepted';
      }
    } catch (_) {}
    await _read();
    if (mounted) {
      setState(() {
        _busy = false;
        _failed = failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final consent = _consent;
    if (consent == null) return _row(context, null);
    return ListenableBuilder(
      listenable: consent.changes,
      builder: (context, _) => _row(context, consent.blockedKey),
    );
  }

  Widget _row(BuildContext context, String? blockedKey) {
    final option = _option;
    final selected = option?.selected ?? false;
    // Old all-or-nothing sharing: one switch would narrow it to this
    // organization alone, so the choice is made on the full list first.
    final legacy = _sharing != null && !_sharing!.usesExplicitTargets;
    final enabled =
        widget.enabled &&
        _available &&
        option != null &&
        !legacy &&
        !_busy &&
        (selected || blockedKey == null);
    final hint = !_available
        ? orgText(context, 'hangarUnavailable')
        : _failed
        ? orgText(context, 'hangarFailed')
        : _readFailed
        ? orgText(context, 'hangarReadFailed')
        : legacy
        ? orgText(context, 'hangarLegacy')
        : blockedKey != null && !selected
        ? AppStrings.of(context).text(blockedKey)
        : orgText(context, 'hangarHint');
    return SettingsRow(
      id: 'org-privacy-hangar',
      title: orgText(context, 'hangar'),
      hint: hint,
      enabled: enabled,
      trailing: StarBridgeSwitch(
        controlKey: const Key('org-privacy-hangar'),
        label: orgText(context, 'hangar'),
        value: selected,
        onChanged: enabled ? (value) => unawaited(_set(value)) : null,
      ),
    );
  }
}

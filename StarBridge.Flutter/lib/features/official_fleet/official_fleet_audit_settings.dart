import '../../shared/visible_surface.dart';
import '../common/organization_audit_log.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../communities/communities_module.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_copy.dart';

class OfficialFleetAuditSettings extends StatefulWidget {
  const OfficialFleetAuditSettings({
    required this.port,
    required this.source,
    this.onAuthorityRead,
    super.key,
  });
  final OfficialFleetGovernanceManagementPort port;
  final String source;

  /// A refused read can mean rights were revoked: the section decides again.
  final Future<void> Function()? onAuthorityRead;
  @override
  State<OfficialFleetAuditSettings> createState() => _AuditState();
}

class _AuditState extends State<OfficialFleetAuditSettings>
    with VisibleSurface<OfficialFleetAuditSettings> {
  final _search = TextEditingController();
  String _type = 'All', _query = '';
  bool _pending = true;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  final _items = <GovernanceRow>[];
  GovernanceRow? _page;
  bool _loading = false;
  String? _error;
  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    if (visible && _pending) unawaited(_read());
  }

  Future<void> _read({bool next = false}) async {
    if (_loading || !surfaceVisible) return;
    _pending = false;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.port.read(
        'readGovernanceAudit',
        widget.source,
        {
          'offset': next ? _page!['nextOffset'] : 0,
          if (next) 'expectedPolicyRevision': _page!['policyRevision'],
        },
      );
      if (!mounted) return;
      setState(() {
        if (!next) _items.clear();
        _items.addAll(governanceRows(page['items']));
        _page = page;
      });
    } on Object catch (error) {
      if (!mounted) return;
      if (next &&
          error is CommunityFailure &&
          error.code == 'refreshRequired') {
        setState(() {
          _loading = false;
          _items.clear();
          _page = null;
        });
        _pending = true;
        await _read();
        if (mounted) setState(() => _error = 'conflict');
        return;
      }
      setState(() {
        _error = 'unavailable';
        _items.clear();
        _page = null;
      });
      if (surfaceVisible) unawaited(widget.onAuthorityRead?.call());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => fleetGovernanceText(context, key);
    final types = {
      'All': auditText(context, 'all'),
      for (final kind in [
        'ranks.permissions',
        'roles.metadata',
        'roles.permissions',
        'grant.assign',
        'grant.revoke',
        'root.activate',
        'root.recover',
        'other',
      ])
        kind: fleetGovernanceAuditKind(context, kind),
    };
    final entries = <OrganizationAuditEntry>[];
    for (final row in _items) {
      final kind = row['kind'];
      final action = fleetGovernanceAuditKind(context, kind);
      if (_type != 'All' && types[_type] != action) continue;
      final actor = _display(row['actorDisplay']),
          target = _display(row['targetDisplay']);
      if (![
        action,
        actor,
        target,
      ].any((value) => value.toLowerCase().contains(_query.toLowerCase()))) {
        continue;
      }
      entries.add(
        OrganizationAuditEntry(
          at: DateTime.tryParse('${row["occurredAtUtc"]}'),
          action: action,
          actor: actor,
          target: target,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading) const LinearProgressIndicator(),
        OrganizationAuditLog(
          entries: entries,
          types: types,
          type: _type,
          query: _query,
          search: _search,
          onFilter: (type, query) => setState(() {
            _type = type;
            _query = query.trim();
          }),
          count: auditText(context, 'loaded')
              .replaceAll('#', '${_items.length}')
              .replaceAll('@', '${entries.length}'),
          loading: _loading,
          error: _error == null ? null : t(_error!),
          onRetry: _read,
          onMore: _page?['nextOffset'] == null ? null : () => _read(next: true),
        ),
      ],
    );
  }

  String _display(Object? value) => switch (value) {
    'Unavailable member' => fleetGovernanceText(context, 'member'),
    'Affected members' => fleetGovernanceText(context, 'members'),
    'Main fleet' => fleetGovernanceText(context, 'fleet'),
    String text => text,
    _ => '',
  };
}

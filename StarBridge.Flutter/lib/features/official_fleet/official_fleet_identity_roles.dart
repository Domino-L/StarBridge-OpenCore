import 'package:flutter/material.dart';

import '../../design_system/styles/member_role_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_governance_port.dart';
import '../common/organization_identity_card.dart';
import 'official_fleet_governance_management.dart';

/// Uses the existing role reads only when the viewer has a verified self row
/// and the Host exposes role reads. The management port still gates access.
class OfficialFleetIdentityRoles extends StatefulWidget {
  const OfficialFleetIdentityRoles({
    required this.port,
    required this.authority,
    required this.memberRef,
    required this.fallback,
    super.key,
  });

  final OrganizationGovernancePort port;
  final OrganizationGovernanceContext authority;
  final String memberRef;
  final List<OrganizationIdentityRole> fallback;

  @override
  State<OfficialFleetIdentityRoles> createState() => _RolesState();
}

class _RolesState extends State<OfficialFleetIdentityRoles> {
  late Future<List<OrganizationIdentityRole>> _readback = _read();

  @override
  void didUpdateWidget(OfficialFleetIdentityRoles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.port, widget.port) ||
        !identical(oldWidget.authority, widget.authority) ||
        oldWidget.memberRef != widget.memberRef) {
      _readback = _read();
    }
  }

  Future<List<OrganizationIdentityRole>> _read() async {
    final fallbackColor = context.tokens.colors.textSecondary;
    final port = widget.port;
    final authority = widget.authority;
    final target = widget.memberRef;
    if (port is! OfficialFleetGovernanceManagementProvider ||
        ![
          ...authority.rootControls.where((d) => d.key == 'delegate'),
          ...authority.capabilities.where(
            (d) => d.key == 'organization.roles.manage',
          ),
        ].any((d) => d.state == OrganizationDecisionState.allowed)) {
      return [];
    }
    final management =
        (port as OfficialFleetGovernanceManagementProvider).management;
    if (!management.supports('readMemberRoles') ||
        !management.supports('readRoleTemplates')) {
      return [];
    }
    try {
      final grants = await management.read(
        'readMemberRoles',
        authority.sourceRef,
        {'targetRef': target},
      );
      if (grants['targetRef'] != target ||
          grants['policyRevision'] != authority.policyRevision ||
          !mounted ||
          !identical(authority, widget.authority) ||
          target != widget.memberRef ||
          !identical(port, widget.port)) {
        return [];
      }
      final active = {
        for (final grant in governanceRows(grants['grants']))
          if (grant['revoked'] == false)
            (grant['roleKey'], grant['permissionVersion']),
      };
      if (active.isEmpty) return [];
      final templates = await management.read(
        'readRoleTemplates',
        authority.sourceRef,
      );
      final roles = <OrganizationIdentityRole>[];
      for (final role in governanceRows(templates['roles'])) {
        if (role['enabled'] != true ||
            !active.contains((role['roleKey'], role['permissionVersion'])) ||
            role['metadata'] is! Map) {
          continue;
        }
        final metadata = role['metadata'] as Map;
        final name = metadata['displayName'], color = metadata['color'];
        if (name is String &&
            name.trim().isNotEmpty &&
            color is String &&
            RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
          roles.add((
            name: name,
            color: memberRoleColor(color, fallback: fallbackColor),
          ));
        }
      }
      return roles;
    } on Object {
      return [];
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _readback,
    builder: (context, snapshot) {
      final roles = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return OrganizationIdentityRoleTags(
        roles: roles != null && roles.isNotEmpty ? roles : widget.fallback,
      );
    },
  );
}

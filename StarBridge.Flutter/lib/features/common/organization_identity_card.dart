import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_governance_port.dart';
import 'organization_settings_surface.dart';

typedef OrganizationIdentityRole = ({String name, Color color});

typedef OrganizationIdentityDisplay = ({
  String? callsign,
  int? stars,
  String? position,
  List<OrganizationIdentityRole> roles,
});

class OrganizationIdentityCard extends StatelessWidget {
  const OrganizationIdentityCard({
    required this.value,
    required this.identity,
    required this.text,
    this.refresh,
    this.extraRoles,
    super.key,
  });

  final OrganizationGovernanceContext? value;
  final OrganizationIdentityDisplay? identity;
  final String Function(String) text;
  final Widget? refresh, extraRoles;

  String _age(DateTime updated) {
    final elapsed = DateTime.now().difference(updated);
    final (unit, count) = switch (elapsed) {
      Duration(inDays: final n) when n > 0 => ('rankDays', n),
      Duration(inHours: final n) when n > 0 => ('rankHours', n),
      _ => ('rankMinutes', elapsed.inMinutes.clamp(0, 59)),
    };
    return text(unit).replaceAll('{count}', '$count');
  }

  @override
  Widget build(BuildContext context) {
    final info = identity;
    final position = info?.position;
    final updated = value?.membershipUpdatedAt;
    final stale = value?.evidenceStale == true;
    return OrganizationSettingsSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (info?.callsign case final callsign?)
                Text(callsign, style: Theme.of(context).textTheme.titleMedium),
              if (info?.stars case final stars?)
                Text(text('rankStars').replaceAll('{count}', '$stars')),
            ],
          ),
          if (position != null)
            Text(text('position').replaceAll('{position}', position)),
          if (extraRoles case final roles?)
            roles
          else if (info != null)
            OrganizationIdentityRoleTags(roles: info.roles),
          if (info?.stars != null ||
              updated != null ||
              refresh != null ||
              stale) ...[
            if (info != null || extraRoles != null) const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (stale)
                        Text(
                          text('stale'),
                          key: const Key('governance-stale'),
                          style: TextStyle(
                            color: context.tokens.colors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (updated != null || info?.stars != null)
                        Text(
                          updated != null
                              ? text('rankUpdated')
                                    .replaceAll('{time}', _age(updated))
                              : text('rankSource'),
                          style: TextStyle(
                            color: context.tokens.colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (refresh != null) ...[
                  const SizedBox(width: 12),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: refresh!,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class OrganizationIdentityRoleTags extends StatelessWidget {
  const OrganizationIdentityRoleTags({required this.roles, super.key});

  final List<OrganizationIdentityRole> roles;

  @override
  Widget build(BuildContext context) => roles.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final role in roles)
                OrganizationSettingsSurface(
                  cut: 6,
                  border: role.color,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(role.name),
                ),
            ],
          ),
        );
}

class OrganizationIdentityCapabilities extends StatelessWidget {
  const OrganizationIdentityCapabilities({
    required this.value,
    required this.text,
    super.key,
  });

  final OrganizationGovernanceContext value;
  final String Function(String) text;

  /// Only confirmed decisions: an unavailable one (stale evidence) is not
  /// shown as "没有".
  Iterable<OrganizationGovernanceDecision> get _shown => value.capabilities
      .where((d) => d.state != OrganizationDecisionState.unavailable);

  String _group(String key) => switch (key) {
    'announcements.manage' || 'rally.manage' => 'communication',
    'polls.create' || 'events.create' => 'activities',
    _ => 'management',
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 20),
      Text(
        text('canDo'),
        key: const Key('governance-permissions'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      // A group with no capability (e.g. activities not offered) is not shown.
      for (final group in ['communication', 'activities', 'management'])
        if (_shown.any((d) => _group(d.key) == group)) ...[
          const SizedBox(height: 8),
          OrganizationSettingsSurface(
            key: ValueKey('governance-group-$group'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    text(group),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final decision in _shown.where(
                  (d) => _group(d.key) == group,
                )) ...[
                  const Divider(height: 1),
                  Builder(
                    builder: (context) {
                      final allowed =
                          decision.state == OrganizationDecisionState.allowed;
                      return ListTile(
                        key: ValueKey('governance-${decision.key}'),
                        dense: true,
                        leading: StandardIcon(
                          allowed
                              ? StandardIconSemantic.checkCircle
                              : StandardIconSemantic.circleOutline,
                          size: 18,
                          semanticLabel: text(
                            allowed
                                ? 'capabilityAvailable'
                                : 'capabilityMissing',
                          ),
                          color: allowed
                              ? Theme.of(context).colorScheme.primary
                              : context.tokens.colors.textSecondary,
                        ),
                        title: Text(
                          text(decision.key),
                          style: const TextStyle(fontSize: 14),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
    ],
  );
}

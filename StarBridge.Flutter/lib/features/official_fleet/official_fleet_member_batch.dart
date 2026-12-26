import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../common/management_member_copy.dart';
import '../common/member_batch_controller.dart';
import 'official_fleet_governance_copy.dart';
import 'official_fleet_governance_management.dart';
import 'official_fleet_governance_writer.dart';
import 'official_fleet_management_directory.dart';
import 'official_fleet_member_role_dialog.dart';
import 'official_fleet_members_models.dart';
import 'official_fleet_role_editor.dart';

// Whether an existing grant is still in force. The page epoch identifies the
// member, not the grant. false only on clear evidence (another permission
// version, another membership epoch, an expiry in the past); null when a
// field is missing or unreadable (the current Host omits binding and expiry),
// because sending another assignment then could add a second grant.
bool? _currentGrant(GovernanceRow grant, GovernanceRow role, String epoch) {
  final version = grant['permissionVersion'];
  final want = role['permissionVersion'];
  if (version != null && want != null && version != want) return false;
  final bound = grant['membershipEpoch'];
  if (bound is String && bound.isNotEmpty && bound != epoch) return false;
  final expiry = grant['expiresAt'];
  final end = expiry is String ? DateTime.tryParse(expiry) : null;
  final hasZone =
      expiry is String && RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(expiry);
  if (end != null && hasZone && !end.isAfter(DateTime.now().toUtc())) {
    return false;
  }
  if (version == null || want == null) return null;
  if (bound is! String || bound.isEmpty) return null;
  if (!grant.containsKey('expiresAt')) return null;
  if (expiry == null) return true;
  return end != null && hasZone ? true : null;
}

/// All grants of one role judged together: one grant in force is enough;
/// otherwise anything undecided keeps the result undecided; only when every
/// grant is clearly out of force is a new assignment sent.
bool? _roleInForce(Iterable<bool?> states) => states.contains(true)
    ? true
    : states.contains(null)
    ? null
    : false;

MemberBatchPlan fleetBatchPlan(
  BuildContext context,
  FleetManagementDirectory directory,
  Map<String, OfficialFleetMember> people,
  bool revoke,
  List<GovernanceRow> roles,
  FleetGovernanceWriter Function(String) acquire,
  ValueChanged<String> release,
  bool Function(String) pending,
  void Function(Object?, GovernanceRow?) updateRole,
) {
  String t(String k) => managementText(context, k);
  String error(String k) => fleetGovernanceText(context, k);
  final command = revoke ? 'revokeRole' : 'assignRole';
  final locked = <String, String>{};
  final port = directory.port;
  final source = directory.source;
  final epochs = Map.of(directory.selectedEpochs);
  final names = <String, String>{};
  for (final m in people.values) {
    final ref = m.memberRef;
    names[ref] = directory.describe!(m).name;
    if (m.officialFleetRoleEditable == false) {
      locked[ref] = error('roleEdit.${m.officialFleetRoleEditReason}');
    } else if (m.isSelf) {
      locked[ref] = t('self');
    } else if (!port.supports(command)) {
      locked[ref] = t('denied');
    } else if (pending(ref)) {
      locked[ref] = t('pending');
    }
  }
  final options = {
    for (final role in roles)
      if (role['enabled'] == true &&
          (revoke || fleetAssignablePermissions(role).isNotEmpty))
        role['roleKey'] as String: fleetRoleName(context, role),
  };
  // Bind the confirmation to the options shown, including nested permissions.
  final frozen = {
    for (final r in roles)
      if (options.containsKey(r['roleKey']))
        r['roleKey']: <String, Object?>{
          ...r,
          'permissions': [
            for (final p in fleetAssignablePermissions(r)) {...p},
          ],
        },
  };
  final changed = <String>{};
  bool matches(String key, GovernanceRow? live) {
    final role = frozen[key];
    Set<Object?> caps(GovernanceRow row) =>
        fleetAssignablePermissions(row).map((p) => p['capability']).toSet();
    return role != null &&
        live != null &&
        live['enabled'] == true &&
        role['permissionVersion'] != null &&
        role['permissionVersion'] == live['permissionVersion'] &&
        setEquals(caps(role), caps(live));
  }

  bool blocked(String key) {
    if (!matches(key, roles.where((r) => r['roleKey'] == key).firstOrNull)) {
      changed.add(key);
    }
    return changed.contains(key);
  }

  final history = <String, Map<String, BatchReceipt>>{};
  Future<BatchResult> send(
    String ref,
    String key,
    bool Function() active,
  ) async {
    final unsent = batchResult(BatchStatus.unsent);
    final unknown = batchResult(BatchStatus.pending);
    final failed = batchResult(BatchStatus.skipped, t('unverified'));
    final epoch = epochs[ref];
    if (epoch == null) return failed;
    try {
      final reason = await directory.verifyMember(people[ref]!, active);
      if (!active()) return unsent;
      if (reason != null) return batchResult(BatchStatus.skipped, t(reason));
    } on Object {
      return active() ? failed : unsent;
    }
    if (!active()) return unsent;
    final writer = acquire(ref);
    if (writer.pending != null || writer.busy) return unknown;
    GovernanceRow? page;
    Future<void> reload() async {
      if (!active()) return;
      page = null;
      try {
        final fresh = await directory.readBinding(ref, active: active);
        if (!active()) return;
        page = fresh;
        directory.observed[ref] = fresh;
        directory.errors.remove(ref);
      } on Object {
        if (active()) {
          directory.observed.remove(ref);
          directory.errors.add(ref);
        }
      }
    }

    try {
      await reload();
      if (!active()) return unsent;
      if (page == null) return failed;
      if (page!['membershipEpoch'] != epoch) {
        return batchResult(BatchStatus.skipped, t('memberChanged'));
      }
      if (blocked(key)) {
        return batchResult(BatchStatus.reconfirm, t('roleChanged'));
      }
      final role = frozen[key]!;
      final grants = governanceRows(page!['grants'])
          .where((g) => g['revoked'] == false && g['roleKey'] == key)
          .toList();
      final existing = !revoke && grants.isNotEmpty;
      if (!port.supports(command) || writer.retired) {
        return existing
            ? unknown
            : batchResult(BatchStatus.skipped, t('denied'));
      }
      if (existing) {
        final inForce = _roleInForce([
          for (final g in grants) _currentGrant(g, role, epoch),
        ]);
        if (inForce == true) return batchResult(BatchStatus.success);
        if (inForce == null) return unknown;
      }
      for (final original in revoke ? grants : [<String, Object?>{}]) {
        if (!active()) return unsent;
        if (page == null || page!['membershipEpoch'] != epoch) {
          return failed;
        }
        final grant = governanceRows(page!['grants'])
            .where(
              (g) =>
                  g['grantId'] == original['grantId'] &&
                  g['roleKey'] == key &&
                  g['revoked'] == false,
            )
            .firstOrNull;
        if (revoke && grant == null) continue;
        final fields = revoke
            ? fleetRevocationFields(page!, grant!)
            : fleetAssignmentFields(page!, role, ref);
        if (fields == null) {
          if (existing) return unknown;
          return batchResult(BatchStatus.failure, t('noPermission'));
        }
        if (blocked(key)) {
          return batchResult(BatchStatus.reconfirm, t('roleChanged'));
        }
        writer.onChanged = reload;
        final outcome = await writer.submit(command, fields);
        if (writer.pending != null) {
          await reload();
          return unknown;
        }
        if (outcome == null || existing && outcome == 'unavailable') {
          return unknown;
        }
        if (outcome == 'accepted' || outcome == 'duplicate') continue;
        if (!active()) return batchResult(BatchStatus.failure);
        if (outcome == 'conflict') {
          try {
            final result = await readFleetRoleTemplatePage(port, source, key);
            if (active()) {
              final fresh = governanceRows(result['roles'])
                  .where((r) => r['roleKey'] == key)
                  .firstOrNull;
              if (!matches(key, fresh)) changed.add(key);
              updateRole(key, fresh);
            }
          } on Object {
            changed.add(key);
          }
        }
        if (active() && changed.contains(key)) {
          return batchResult(BatchStatus.reconfirm, t('roleChanged'));
        }
        return batchResult(BatchStatus.failure, active() ? error(outcome) : '');
      }
      return batchResult(BatchStatus.success);
    } finally {
      if (!directory.closed) release(ref);
    }
  }

  return MemberBatchPlan(
    names: names,
    locked: locked,
    options: options,
    prepare: (ref, active) async {
      if (epochs.containsKey(ref)) return;
      bool visible() => active() && directory.visible && !directory.closed;
      try {
        final binding = await directory.readBinding(ref, active: visible);
        final epoch = binding['membershipEpoch'];
        if (visible() && epoch is String && epoch.isNotEmpty) {
          epochs[ref] = epoch;
        }
      } on Object {
        // Leave the plan unbound. send reports an unverified skip per role.
      }
    },
    write: (ref, keys, active) async {
      final receipts = history.putIfAbsent(ref, () => {});
      bool stop = false;
      for (final key in keys) {
        final previous = receipts[key];
        if (previous != null && previous.status != BatchStatus.failure) {
          continue;
        }
        BatchResult result;
        try {
          result = stop || !active()
              ? batchResult(BatchStatus.unsent)
              : await send(ref, key, active);
        } on Object {
          result = batchResult(BatchStatus.pending);
        }
        if (result.status == BatchStatus.pending) stop = true;
        receipts[key] = (
          status: result.status,
          reason: result.reason,
          label: options[key] ?? '',
        );
      }
      return summarizeBatch(receipts);
    },
    finish: () async {
      directory.rosterChanged();
      await directory.onFailure();
    },
  );
}

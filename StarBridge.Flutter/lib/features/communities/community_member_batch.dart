import 'package:flutter/widgets.dart';

import '../common/member_batch_controller.dart';
import '../common/management_member_copy.dart';
import 'community_member_role_port.dart';
import 'community_member_role_controller.dart';
import 'community_member_role_copy.dart';
import 'community_member_removal_port.dart';
import 'community_member_removal_controller.dart';
import 'community_member_removal_copy.dart';
import 'community_workspace_port.dart';

MemberBatchPlan communityBatchPlan(
  BuildContext context,
  CommunityWorkspacePort port,
  String target,
  Map<String, CommunityWorkspaceMember> people,
  bool remove,
  String? Function(CommunityWorkspaceMember) lock,
  Set<(String, bool)> uncertain,
  Future<void> Function() refresh,
) {
  String t(String k) => managementText(context, k);
  final names = <String, String>{},
      locked = <String, String>{},
      options = <String, String>{};
  final assignments = <String, CommunityMemberRoleController>{};
  final removals = <String, CommunityMemberRemovalController>{};
  for (final m in people.values) {
    final ref = m.memberRef;
    names[ref] = m.displayName;
    final reason =
        lock(m) ?? (uncertain.contains((ref, remove)) ? t('pending') : null);
    if (reason != null) locked[ref] = reason;
  }
  Future<void> prepare(String ref, bool Function() active) async {
    if (!active() || !context.mounted) return;
    if (remove) {
      final c = removals[ref] = CommunityMemberRemovalController(
        port as CommunityMemberRemovalPort,
        target,
        ref,
      );
      await c.load();
      if (active() && context.mounted && !c.canRemove) {
        locked[ref] = c.error == null
            ? t('denied')
            : memberRemovalText(context, c.error!);
      }
    } else {
      final c = assignments[ref] = CommunityMemberRoleController(
        port as CommunityMemberRolePort,
        target,
        ref,
      );
      await c.load();
      if (!active() || !context.mounted) return;
      final snapshot = c.snapshot;
      if (snapshot == null || !snapshot.canAssign) {
        locked[ref] = c.error == null
            ? t('denied')
            : memberRoleText(context, c.error!);
      } else {
        for (final role in snapshot.roles) {
          options[role.key] = role.name;
        }
      }
    }
  }

  Future<String?> verify(String ref, bool Function() active) async {
    final original = people[ref]!;
    int offset = 0;
    int? count;
    while (active()) {
      final page = await port.readWorkspace(target, '', offset);
      if (!active() || !context.mounted) return null;
      if (page.targetRef != target ||
          page.query.isNotEmpty ||
          page.offset != offset ||
          count != null && count != page.matchedCount) {
        return t('unverified');
      }
      count = page.matchedCount;
      final fresh = page.members.where((m) => m.memberRef == ref).firstOrNull;
      if (fresh != null) {
        if (fresh.joinedAt == null) return t('unverified');
        if (fresh.joinedAt != original.joinedAt ||
            fresh.gameName != original.gameName ||
            fresh.roleTitle != original.roleTitle) {
          return t('memberChanged');
        }
        if (page.access['isOwner'] != true &&
            !(remove && page.access['canRemoveMembers'] == true)) {
          return t('denied');
        }
        return lock(fresh);
      }
      if (page.next == null) return t('missingMember');
      offset = page.next!;
    }
    return null;
  }

  Future<BatchResult> send(
    String ref,
    Set<String> keys,
    bool Function() active,
  ) async {
    final unsent = batchResult(BatchStatus.unsent);
    final success = batchResult(BatchStatus.success);
    final pending = batchResult(BatchStatus.pending);
    if (!active()) return unsent;
    final reason = lock(people[ref]!);
    if (reason != null) return batchResult(BatchStatus.skipped, reason);
    final id = (ref, remove);
    if (uncertain.contains(id)) return pending;
    final unverified = batchResult(BatchStatus.skipped, t('unverified'));
    try {
      final issue = await verify(ref, active);
      if (!active() || !context.mounted) return unsent;
      if (issue != null) return batchResult(BatchStatus.skipped, issue);
    } on Object {
      return active() ? unverified : unsent;
    }
    if (remove) {
      final c = removals[ref]!;
      await c.load();
      if (!active()) return unsent;
      if (!c.canRemove) return unverified;
      uncertain.add(id);
      await c.remove();
      if (c.requiresRetryConfirmation || c.invalidated && !active()) {
        if (active()) await c.load();
        return pending;
      }
      uncertain.remove(id);
      if (c.removed) return success;
      return batchResult(
        BatchStatus.failure,
        active() && context.mounted
            ? memberRemovalText(context, c.error ?? 'unavailable')
            : '',
      );
    }
    final c = assignments[ref]!;
    final before = c.snapshot;
    await c.load(discardChanges: true);
    if (!active()) return unsent;
    if (c.locked || c.snapshot?.canAssign != true) return unverified;
    if (c.snapshot?.roleKey != before?.roleKey) {
      return batchResult(BatchStatus.skipped, t('memberChanged'));
    }
    if (c.snapshot?.roleKey == keys.single) return success;
    c.select(keys.single);
    if (c.selectedKey != keys.single || !c.canSave) {
      return batchResult(BatchStatus.failure, t('roleChanged'));
    }
    uncertain.add(id);
    await c.save(mayRead: active);
    if (c.requiresRetryConfirmation || c.invalidated && !active()) {
      if (active()) await c.load(discardChanges: true);
      return pending;
    }
    uncertain.remove(id);
    if (c.saved) return success;
    if (c.writeAccepted) {
      return batchResult(
        BatchStatus.pending,
        active() && context.mounted ? t('refreshFailed') : '',
      );
    }
    return batchResult(
      BatchStatus.failure,
      active() && context.mounted
          ? memberRoleText(context, c.error ?? 'assignmentUnavailable')
          : '',
    );
  }

  return MemberBatchPlan(
    names: names,
    locked: locked,
    options: options,
    prepare: prepare,
    finish: refresh,
    dispose: () {
      for (final c in assignments.values) {
        c.dispose();
      }
      for (final c in removals.values) {
        c.dispose();
      }
    },
    write: (ref, keys, active) async {
      final key = remove ? 'remove' : keys.single;
      final label = remove ? t('remove') : options[key] ?? t('assign');
      final result = await send(ref, keys, active);
      return summarizeBatch({
        key: (label: label, status: result.status, reason: result.reason),
      });
    },
  );
}

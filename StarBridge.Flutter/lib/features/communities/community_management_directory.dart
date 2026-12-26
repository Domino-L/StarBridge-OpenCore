import 'dart:async';
import 'dart:typed_data';

import '../common/member_filters.dart';
import '../common/member_roster_reader.dart';
import 'community_member_batch.dart';
import 'community_member_management.dart';

import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../common/management_member_copy.dart';
import '../common/management_member_row.dart';
import '../common/management_member_table.dart';
import '../common/organization_member_row.dart';
import '../common/user_avatar_menu.dart';
import 'community_member_removal_dialog.dart';
import 'community_member_removal_port.dart';
import 'community_member_role_dialog.dart';
import 'community_member_role_port.dart';
import 'community_own_avatar.dart';
import 'community_workspace_controller.dart';
import 'community_workspace_copy.dart';
import 'community_workspace_image.dart';
import 'community_workspace_port.dart';

class CommunityManagementPages
    extends ManagementDirectory<CommunityWorkspaceMember> {
  CommunityManagementPages(this.port, this.target) {
    roster = MemberRosterReader(20, _fetch, (m) => m.memberRef, rosterChanged);
  }
  Future<RosterPage<CommunityWorkspaceMember>> _fetch(int offset) async {
    final epoch = generation;
    final chunk = await port.readWorkspace(target, '', offset);
    if (epoch != generation) throw const FormatException();
    if (chunk.targetRef != target ||
        chunk.query.isNotEmpty ||
        chunk.offset != offset) {
      throw const FormatException();
    }
    if (!CommunityManagementAccess(port, chunk).members) {
      invalidate();
      throw const FormatException();
    }
    access = chunk.access;
    return (
      members: chunk.members,
      total: chunk.matchedCount,
      next: chunk.next,
    );
  }

  bool _authorized = true;
  @override
  bool get available => _authorized;
  @override
  void invalidate() {
    _authorized = false;
    access = const {};
    super.invalidate();
  }

  @override
  void leave() {
    _tail = null;
    super.leave();
  }

  final CommunityWorkspacePort port;
  final String target;
  CommunityWorkspace? _tail;
  bool _recount = false;
  Map<String, bool> access = const {};
  Future<void> refresh({String? removed}) {
    final restart = local;
    generation++;
    roster!.clear();
    _tail = null;
    if (removed != null) {
      selected.remove(removed);
      picked.remove(removed);
      _recount = true;
    }
    if (restart && visible) {
      _recount = false;
      startRoster();
      return Future.value();
    }
    if (!visible) {
      needsPage = true;
      return Future.value();
    }
    return load();
  }

  @override
  Future<({List<CommunityWorkspaceMember> members, int pages})> read(
    int epoch,
  ) async {
    final start = (page - 1) * size;
    final result = <CommunityWorkspaceMember>[];
    int offset = _recount ? 0 : start ~/ 20 * 20;
    while (true) {
      if (!visible || epoch != generation) throw const FormatException();
      final cached = _tail;
      final chunk =
          cached != null &&
              cached.query == search &&
              cached.offset == offset &&
              offset < start
          ? cached
          : await port.readWorkspace(target, search, offset);
      if (epoch != generation ||
          chunk.targetRef != target ||
          chunk.query != search ||
          chunk.offset != offset) {
        throw const FormatException();
      }
      _tail = chunk;
      access = chunk.access;
      final count = (chunk.matchedCount + size - 1) ~/ size;
      if (_recount) {
        _recount = false;
        if (page > count && page > 1) return (members: result, pages: count);
        if (start >= 20) {
          offset = start ~/ 20 * 20;
          continue;
        }
      }
      result.addAll(
        chunk.members
            .skip((start - offset).clamp(0, 20))
            .take(size - result.length),
      );
      if (chunk.next == null || result.length == size) {
        if (result.map((m) => m.memberRef).toSet().length != result.length) {
          throw const FormatException();
        }
        return (members: result, pages: count);
      }
      offset = chunk.next!;
    }
  }
}

String? communityManagementLock(
  BuildContext context,
  CommunityWorkspaceMember m,
  bool allowed,
) => m.isOwner
    ? managementText(context, 'owner')
    : m.isSelf
    ? managementText(context, 'self')
    : allowed
    ? null
    : managementText(context, 'denied');

class CommunityManagementDirectory extends StatefulWidget {
  const CommunityManagementDirectory({
    required this.model,
    required this.port,
    required this.openDialog,
    required this.contextInvalidations,
    super.key,
  });
  final CommunityWorkspaceController model;
  final CommunityWorkspacePort port;
  final Future<bool?> Function(WidgetBuilder) openDialog;
  final Stream<void> contextInvalidations;
  @override
  State<CommunityManagementDirectory> createState() => _CommunityState();
}

class _CommunityState extends State<CommunityManagementDirectory> {
  late final directory = CommunityManagementPages(
    widget.port,
    widget.model.targetRef,
  );
  final avatars = <String, Uint8List?>{};
  final failedAvatars = <String>{};
  late final void Function() stopWatching;
  int lastPage = -1;
  final uncertain = <(String, bool)>{};
  late final StreamSubscription<void> invalidations;
  @override
  void initState() {
    super.initState();
    directory.describe = (m) {
      final role = m.roleTitle.isNotEmpty
          ? m.roleTitle
          : workspaceText(context, m.isOwner ? 'owner' : 'member');
      return MemberFacts(
        m.memberRef,
        m.displayName,
        online: m.publicOnline,
        days: m.filterOfflineDays,
        roles: {role: role},
      );
    };
    invalidations = widget.contextInvalidations.listen((_) {
      directory.invalidate();
      avatars.clear();
      uncertain.clear();
      if (mounted) setState(() {});
    });
    stopWatching = widget.model.avatars.watchWithdrawals((ref) {
      if (!mounted || !avatars.containsKey(ref)) return;
      setState(() => avatars[ref] = null);
    });
    directory.addListener(_images);
    directory.load();
  }

  @override
  void didUpdateWidget(CommunityManagementDirectory oldWidget) {
    super.didUpdateWidget(oldWidget);
    final workspace = widget.model.workspace;
    if (workspace == null ||
        !CommunityManagementAccess(widget.port, workspace).members) {
      directory.leave();
      directory.batch.clear();
      avatars.clear();
    }
  }

  void _images() {
    final epoch = directory.displayVersion;
    widget.model.avatars.pausePortraits(this, !directory.visible);
    // Visibility changes arrive while building; other rows listen to this.
    if (directory.failed) {
      scheduleMicrotask(widget.model.avatars.expireUnconfirmed);
    }
    if (!directory.visible) {
      avatars.clear();
      return;
    }
    if (directory.loading || lastPage == epoch) return;
    lastPage = epoch;
    avatars.clear();
    failedAvatars.clear();
    for (final member in directory.members.where(
      (m) => memberHasPortrait(widget.port, m),
    )) {
      widget.model.avatars
          .member(widget.port, directory.target, member, group: this)
          .then(
            (bytes) {
              if (mounted &&
                  epoch == directory.displayVersion &&
                  directory.visible) {
                setState(() => avatars[member.memberRef] = bytes);
              }
            },
            onError: (Object _) {
              if (mounted &&
                  epoch == directory.displayVersion &&
                  directory.visible) {
                setState(() {
                  avatars[member.memberRef] = null;
                  failedAvatars.add(member.memberRef);
                });
              }
            },
          );
    }
  }

  @override
  void dispose() {
    stopWatching();
    widget.model.avatars.releasePortraits(this);
    invalidations.cancel();
    directory.dispose();
    super.dispose();
  }

  bool allowed(bool remove) {
    final port = widget.port;
    bool permission(Map<String, bool>? access) =>
        access?['isOwner'] == true ||
        remove && access?['canRemoveMembers'] == true;
    return permission(widget.model.workspace?.access) &&
        permission(directory.access) &&
        widget.model.error == null &&
        (remove
            ? port is CommunityMemberRemovalPort &&
                  (port as CommunityMemberRemovalPort).memberRemovalAvailable
            : port is CommunityMemberRolePort &&
                  (port as CommunityMemberRolePort).memberRoleAvailable);
  }

  Future<void> edit(CommunityWorkspaceMember m, bool remove) async {
    if (!mounted ||
        !directory.members.contains(m) ||
        communityManagementLock(context, m, allowed(remove)) != null) {
      return;
    }
    final workspace = widget.model.workspace!;
    final changed = await widget.openDialog(
      (_) => remove
          ? CommunityMemberRemovalDialog(
              port: widget.port as CommunityMemberRemovalPort,
              targetRef: directory.target,
              memberRef: m.memberRef,
              organizationName: workspace.name,
              uncertain: uncertain.contains((m.memberRef, remove)),
              contextInvalidations: widget.contextInvalidations,
            )
          : CommunityMemberRoleDialog(
              port: widget.port as CommunityMemberRolePort,
              targetRef: directory.target,
              memberRef: m.memberRef,
              uncertain: uncertain.contains((m.memberRef, remove)),
              contextInvalidations: widget.contextInvalidations,
            ),
    );
    if (!mounted || changed != true) return;
    uncertain.remove((m.memberRef, remove));
    await widget.model.load(offset: remove ? 0 : workspace.offset);
    if (mounted && widget.model.workspace != null) {
      await directory.refresh(removed: remove ? m.memberRef : null);
    }
  }

  ManagementMember row(BuildContext context, CommunityWorkspaceMember m) {
    final ref = m.memberRef;
    final pictured = memberHasPortrait(widget.port, m);
    // A picture already held shows at once; only an empty row waits.
    final bytes = pictured
        ? widget.model.avatars.portrait(widget.port, m) ?? avatars[ref]
        : null;
    return ManagementMember(
      ref: ref,
      identity: OrganizationMemberIdentity(
        name: m.displayName,
        isSelf: m.isSelf,
        avatarBytes: bytes,
        target: widget.model.error != null
            ? null
            : UserTarget.community(directory.target, ref, query: m.gameName),
        listPresenceKey: 'presence.${m.publicPresence}',
        avatar: CommunityWorkspaceImage(
          bytes: bytes,
          decoder: widget.model.avatars.images.decode,
          peek: widget.model.avatars.images.peek,
          maxWidth: 96,
          loading: pictured && bytes == null && !avatars.containsKey(ref),
          loadFailed: bytes == null && failedAvatars.contains(ref),
          fadeOnChange: true,
          icon: StandardIconSemantic.person,
        ),
      ),
      online: m.publicOnline,
      days: m.lastOnlineDays,
      roles: [
        (
          label: m.roleTitle.isNotEmpty
              ? m.roleTitle
              : workspaceText(context, m.isOwner ? 'owner' : 'member'),
          color: m.roleColor.toUpperCase() == '#9DAAB3'
              ? null
              : Color(int.parse('ff${m.roleColor.substring(1)}', radix: 16)),
        ),
      ],
      actions: [
        for (final remove in [false, true])
          managementAction(
            context,
            remove ? 'remove' : 'assign',
            communityManagementLock(context, m, allowed(remove)),
            () => edit(m, remove),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ManagementMemberTable(
    directory: directory,
    namespace: 'community-management',
    row: row,
    batchPlan: (people, remove) => communityBatchPlan(
      context,
      widget.port,
      directory.target,
      people,
      remove,
      (m) => communityManagementLock(context, m, allowed(remove)),
      uncertain,
      () async {
        if (!mounted || !directory.visible) return;
        await widget.model.load(offset: 0);
        if (mounted && directory.visible && widget.model.workspace != null) {
          if (remove) directory._recount = true;
          await directory.refresh();
        }
      },
    ),
  );
}

import 'dart:async';
import 'dart:typed_data';

import 'package:starbridge_flutter/features/communities/community_member_avatar_batch_port.dart';
import 'package:starbridge_flutter/features/communities/community_own_avatar.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import 'community_workspace_test.dart'
    show WorkspaceTestPort, workspacePayload, mediaChunk;

const CommunityMemberAvatar avatarNone = (
  status: CommunityMemberAvatarStatus.none,
  bytes: null,
);
const CommunityMemberAvatar avatarFailed = (
  status: CommunityMemberAvatarStatus.failed,
  bytes: null,
);
const CommunityMemberAvatar avatarLater = (
  status: CommunityMemberAvatarStatus.later,
  bytes: null,
);
CommunityMemberAvatar avatarOk(List<int> bytes) =>
    (status: CommunityMemberAvatarStatus.ok, bytes: Uint8List.fromList(bytes));

/// Member zero is the reader's own row.
String memberRefOf(int index) =>
    index == 0 ? 'b' * 32 : (index + 11).toRadixString(16).padLeft(32, '0');

CommunityWorkspace rosterPage(
  int count, {
  String target = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  String query = '',
  String? version,
  Set<int> withoutAvatar = const {},
  Set<int> absent = const {},
}) {
  final payload = workspacePayload(target: target, query: query);
  final row = (payload['members'] as List).single as Map<String, Object?>;
  final members = [
    for (var i = 0; i < count; i++)
      if (!absent.contains(i))
        {
          ...row,
          'memberRef': memberRefOf(i),
          'isSelf': i == 0,
          'hasAvatar': !withoutAvatar.contains(i),
          'avatarVersion': version,
        },
  ];
  return CommunityWorkspace.parse({
    ...payload,
    'totalCount': members.length,
    'matchedCount': members.length,
    'members': members,
  });
}

CommunityWorkspaceMember rosterMember(int index, {String? version}) =>
    CommunityWorkspaceMember.parse({
      'memberRef': memberRefOf(index),
      'gameName': 'fixture',
      'callsign': '',
      'roleTitle': '',
      'roleColor': '#FFFFFF',
      'isSelf': false,
      'isOwner': false,
      'online': true,
      'hasAvatar': true,
      'avatarVersion': version,
      'liveStatus': 'online',
      'arrivalPendingConfirmation': false,
    });

class BatchAvatarPort extends WorkspaceTestPort
    implements CommunityMemberAvatarBatchPort, CommunityOwnAvatarSource {
  @override
  bool memberAvatarBatchAvailable = true;
  @override
  String? ownAvatarImageData;
  final batches = <List<String>>[];
  int singles = 0, active = 0, maximumActive = 0;
  Completer<void>? gate;
  Object? failure;

  /// Members whose presence fails the whole batch, with the failure.
  final refused = <String, Object>{};
  CommunityMemberAvatar Function(String ref) answer = (ref) =>
      avatarOk(ref.codeUnits);

  @override
  Future<List<CommunityMemberAvatar>> readMemberAvatars(
    String targetRef,
    List<String> memberRefs,
  ) async {
    batches.add(memberRefs);
    active++;
    if (active > maximumActive) maximumActive = active;
    try {
      await gate?.future;
      if (failure case final error?) throw error;
      for (final ref in memberRefs) {
        if (refused[ref] case final error?) throw error;
      }
      return [for (final ref in memberRefs) answer(ref)];
    } finally {
      active--;
    }
  }

  @override
  Future<Map<String, Object?>> readMedia(
    String targetRef,
    String kind, {
    String? memberRef,
    required int offset,
    String? version,
  }) async {
    singles++;
    return mediaChunk(
      Uint8List.fromList((memberRef ?? kind).codeUnits),
      offset,
      kind: kind,
      memberRef: memberRef,
    );
  }
}

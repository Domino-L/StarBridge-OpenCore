import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'community_bridge_transport.dart';
import 'community_member_avatar_batch_port.dart';

mixin CommunityBridgeMemberAvatars on CommunityBridgeTransport
    implements CommunityMemberAvatarBatchPort {
  @override
  bool get memberAvatarBatchAvailable =>
      !isClosed &&
      session.hostCapabilities.contains('communities.memberAvatars');

  @override
  Future<List<CommunityMemberAvatar>> readMemberAvatars(
    String targetRef,
    List<String> memberRefs,
  ) => workspaceRead(() async {
    final reference = RegExp(r'^[a-f0-9]{32}$');
    if (!reference.hasMatch(targetRef) ||
        memberRefs.isEmpty ||
        memberRefs.length > CommunityMemberAvatarBatchPort.maximumPeople ||
        memberRefs.toSet().length != memberRefs.length ||
        memberRefs.any((ref) => !reference.hasMatch(ref))) {
      throw const FormatException();
    }
    return parseCommunityMemberAvatars(
      await sendRequest('communities.memberAvatars', {
        'targetRef': targetRef,
        'memberRefs': memberRefs,
      }),
      targetRef,
      memberRefs,
    );
  }, media: true);
}

const _maximumAvatarBytes = 512 * 1024;
const _avatarTypes = {
  'image/png',
  'image/jpeg',
  'image/bmp',
  'image/gif',
  'image/webp',
};

/// A malformed batch is rejected whole. Bytes that do not match their own
/// digest only fail that person.
List<CommunityMemberAvatar> parseCommunityMemberAvatars(
  Map<String, Object?> payload,
  String targetRef,
  List<String> memberRefs,
) {
  final items = payload['items'];
  if (payload['schemaVersion'] != 1 ||
      payload['targetRef'] != targetRef ||
      items is! List ||
      items.length != memberRefs.length) {
    throw const FormatException();
  }
  return [
    for (final (index, item) in items.indexed) _parse(item, memberRefs[index]),
  ];
}

CommunityMemberAvatar _parse(Object? item, String memberRef) {
  if (item is! Map || item['memberRef'] != memberRef) {
    throw const FormatException();
  }
  final status = switch (item['status']) {
    'ok' => CommunityMemberAvatarStatus.ok,
    'none' => CommunityMemberAvatarStatus.none,
    'failed' => CommunityMemberAvatarStatus.failed,
    'later' => CommunityMemberAvatarStatus.later,
    _ => throw const FormatException(),
  };
  if (status != CommunityMemberAvatarStatus.ok) {
    if (item['data'] != null) throw const FormatException();
    return (status: status, bytes: null);
  }
  final version = item['version'],
      total = item['totalBytes'],
      data = item['data'];
  if (version is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(version) ||
      !_avatarTypes.contains(item['mimeType']) ||
      total is! int ||
      total < 1 ||
      total > _maximumAvatarBytes ||
      data is! String ||
      data.length != (total + 2) ~/ 3 * 4) {
    throw const FormatException();
  }
  final bytes = base64Decode(data);
  if (bytes.length != total) throw const FormatException();
  return sha256.convert(bytes).toString() == version
      ? (status: status, bytes: bytes)
      : (status: CommunityMemberAvatarStatus.failed, bytes: null);
}

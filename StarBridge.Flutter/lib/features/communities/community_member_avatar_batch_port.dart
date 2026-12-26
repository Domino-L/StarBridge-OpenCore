import 'dart:typed_data';

enum CommunityMemberAvatarStatus { ok, none, failed, later }

/// One person of a batch. [bytes] is present and verified only for `ok`.
typedef CommunityMemberAvatar = ({
  CommunityMemberAvatarStatus status,
  Uint8List? bytes,
});

/// Optional page read of member portraits. Kept apart from the workspace port:
/// older Hosts and example data only have the single read.
abstract interface class CommunityMemberAvatarBatchPort {
  static const maximumPeople = 20;

  bool get memberAvatarBatchAvailable;

  /// Same order and count as [memberRefs], which are distinct.
  Future<List<CommunityMemberAvatar>> readMemberAvatars(
    String targetRef,
    List<String> memberRefs,
  );
}

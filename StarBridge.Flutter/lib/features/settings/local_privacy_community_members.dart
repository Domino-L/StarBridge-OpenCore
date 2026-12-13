import '../../platform/bridge/bridge_client_session.dart';
import 'community_member_sharing.dart';
import 'community_sharing.dart';
import 'local_privacy_port.dart';
import 'local_privacy_read_helpers.dart';

/// Tracks in-flight roster reads while the controller owns scope authorization.
final class LocalPrivacyCommunityMembers {
  LocalPrivacyCommunityMembers(this._port);

  final LocalPrivacyPort _port;
  int _inFlight = 0;

  bool get supported =>
      _port is CommunityMemberSharingPort &&
      (_port as CommunityMemberSharingPort).communityMemberSharingSupported;

  bool get isReading => _inFlight > 0;

  Future<List<CommunitySharingMember>> read(
    CommunitySharingScope scope, {
    required bool Function() isCurrent,
  }) async {
    _inFlight++;
    try {
      if (!supported) {
        throw const BridgeClientException('host.capability_missing');
      }
      return await readCommunityMemberSnapshot(
        _port as CommunityMemberSharingPort,
        scope,
        requireCurrent: () {
          if (!isCurrent()) {
            throw const BridgeClientException('privacy_local.account_changed');
          }
        },
      );
    } finally {
      _inFlight--;
    }
  }
}

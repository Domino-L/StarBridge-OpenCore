import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/direct_message_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/friend_request_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/recently_played_privacy_module.dart';

void main() {
  test(
    'friend request exception restores confirmed snapshot and editing',
    () async {
      final module = FriendRequestPrivacyModule(_Friends());
      addTearDown(module.dispose);
      await module.initialize();
      expect(await module.save(false), isFalse);
      expect(module.projection.value.snapshot.allowFriendRequests, isTrue);
      expect(module.projection.value.canEdit, isTrue);
      expect(
        module.projection.value.failure,
        FriendRequestPrivacyFailure.writeFailed,
      );
    },
  );
  test(
    'direct message exception restores confirmed snapshot and editing',
    () async {
      final module = DirectMessagePrivacyModule(_Messages());
      addTearDown(module.dispose);
      await module.initialize();
      expect(await module.save(false), isFalse);
      expect(
        module.projection.value.snapshot.allowStrangerDirectMessages,
        isTrue,
      );
      expect(module.projection.value.canEdit, isTrue);
      expect(
        module.projection.value.failure,
        DirectMessagePrivacyFailure.writeFailed,
      );
    },
  );
  test(
    'recently played exception restores confirmed snapshot and editing',
    () async {
      final module = RecentlyPlayedPrivacyModule(_Recent());
      addTearDown(module.dispose);
      await module.initialize();
      expect(await module.save(false), isFalse);
      expect(module.projection.value.snapshot.enabled, isTrue);
      expect(module.projection.value.canEdit, isTrue);
      expect(
        module.projection.value.failure,
        RecentlyPlayedPrivacyFailure.writeFailed,
      );
    },
  );
}

class _Friends implements FriendRequestPrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<FriendRequestPrivacySnapshot> read() async =>
      const FriendRequestPrivacySnapshot.available(
        allowFriendRequests: true,
        updatedAt: null,
      );
  @override
  Future<FriendRequestPrivacyWriteResult> save(bool value) async =>
      throw StateError('synthetic failure');
  @override
  Future<void> close() async {}
}

class _Messages implements DirectMessagePrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<DirectMessagePrivacySnapshot> read() async =>
      const DirectMessagePrivacySnapshot.available(
        allowStrangerDirectMessages: true,
        updatedAt: null,
      );
  @override
  Future<DirectMessagePrivacyWriteResult> save(bool value) async =>
      throw StateError('synthetic failure');
  @override
  Future<void> close() async {}
}

class _Recent implements RecentlyPlayedPrivacyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<RecentlyPlayedPrivacySnapshot> read() async =>
      const RecentlyPlayedPrivacySnapshot.available(
        enabled: true,
        enabledAt: null,
        disabledAt: null,
        revision: 1,
      );
  @override
  Future<RecentlyPlayedPrivacyWriteResult> save(
    bool value,
    int revision,
  ) async => throw StateError('synthetic failure');
  @override
  Future<void> close() async {}
}

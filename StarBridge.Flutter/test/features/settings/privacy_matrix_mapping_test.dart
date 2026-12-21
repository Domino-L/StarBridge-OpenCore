import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_matrix_mapping.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_models.dart';

void main() {
  test(
    'queued advanced edits rebase field bits and preserve other audiences',
    () {
      CommunitySharingScope scope(String code, int fields) =>
          CommunitySharingScope(
            code: code,
            joinedAt: '2026-01-01T00:00:00Z',
            fields: fields,
            administratorsCanView: false,
            allMembersCanView: true,
          );
      final before = LocalPrivacySettings.editorDefaults.copyWith(
        roomFields: 0,
        communities: [scope('A', 0), scope('B', 0)],
      );
      final current = before.copyWith(
        roomFields: 1,
        communities: [scope('A', 8), scope('B', 2)],
      );
      final edited = before.copyWith(
        roomFields: 2,
        communities: [scope('A', 4), scope('B', 0)],
      );
      final rebased = privacyRebaseLocal(current, before, edited);
      expect(rebased.roomFields, 3);
      expect(rebased.communities!.first.fields, 12);
      expect(rebased.communities!.last.fields, 2);
      expect(rebased.publicationEnabled, current.publicationEnabled);
    },
  );
  for (final row in privacyMatrixRows) {
    test('$row friend defaults round-trip without changing other rows', () {
      const initial = FriendVisibilityDefaults.newAccount();
      for (final value in [false, true]) {
        final next = privacyEditFriend(initial, row, value);
        expect(privacyFriendValue(next, row), value);
        for (final other in privacyMatrixRows.where((r) => r != row)) {
          expect(
            privacyFriendValue(next, other),
            privacyFriendValue(initial, other),
          );
        }
        expect(
          next.serverRelation,
          row == 'server' ? value : initial.serverRelation,
        );
      }
    });
    test(
      '$row room fields round-trip preserves other fields and audiences',
      () {
        final initial = LocalPrivacySettings.editorDefaults.copyWith(
          roomFields: 63,
          fleetFields: 37,
        );
        for (final value in [false, true]) {
          final next = privacyEditRoom(initial, row, value);
          final restored = LocalPrivacySettings.fromJson(next.toJson());
          final bit = privacyLocalBits[row]!;
          expect(restored.roomFields & bit != 0, value);
          expect(restored.roomFields & ~bit, initial.roomFields & ~bit);
          expect(restored.fleetFields, 37);
          expect(restored.publicationEnabled, initial.publicationEnabled);
        }
      },
    );
    test('$row friend and local field bit contracts stay distinct', () {
      const expectedFriend = {
        'presence': 33,
        'server': 6,
        'ship': 8,
        'location': 16,
      };
      const expectedLocal = {
        'presence': 1,
        'server': 8,
        'ship': 2,
        'location': 4,
      };
      expect(privacyFriendBits[row], expectedFriend[row]);
      expect(privacyLocalBits[row], expectedLocal[row]);
      for (final value in [false, true]) {
        final fields = privacySetBit(63, expectedLocal[row]!, value);
        expect(fields & expectedLocal[row]! != 0, value);
      }
    });
  }
}

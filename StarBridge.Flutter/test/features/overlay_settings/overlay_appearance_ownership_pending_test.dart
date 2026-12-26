import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance.dart';

/// 0.7.5.1: hosts may add `isOwnershipPending` while the account's points
/// ownership is still being read. Older hosts never send it.
Map<String, Object?> _source({Object? pending, bool available = false}) => {
  'id': 'NightShadow',
  'displayNameZh': '夜影',
  'displayNameEn': 'Night Shadow',
  'summaryZh': 'fixture',
  'summaryEn': 'fixture',
  'traitsZh': ['fixture'],
  'traitsEn': ['fixture'],
  'previewSurface': '#102020',
  'previewPrimary': '#5599AA',
  'previewSecondary': '#FFFFFF',
  'locksTheme': true,
  'supportsBloom': false,
  'startupTransition': 'None',
  'requiresEntitlement': true,
  'isReleased': true,
  'isAvailable': available,
  'isPreviewAvailable': true,
  'isOwnershipPending': ?pending,
};

void main() {
  test('a host without the field reads as not pending', () {
    expect(
      OverlayWorkspaceAppearance.fromMap(_source()).isOwnershipPending,
      isFalse,
    );
  });

  test('a pending owned appearance is kept apart from unavailable', () {
    final pending = OverlayWorkspaceAppearance.fromMap(_source(pending: true));
    expect(pending.isOwnershipPending, isTrue);
    expect(pending.isAvailable, isFalse);
    expect(pending.copyWith(isAvailable: true).isOwnershipPending, isFalse);
  });

  test('pending must be a bool and never sits on an available one', () {
    for (final bad in [
      _source(pending: 'yes'),
      _source(pending: true, available: true),
      {..._source(), 'unknownField': true},
    ]) {
      expect(
        () => OverlayWorkspaceAppearance.fromMap(bad),
        throwsFormatException,
      );
    }
  });
}

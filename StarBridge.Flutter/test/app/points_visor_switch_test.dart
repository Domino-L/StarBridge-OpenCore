import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/points_visor_switch.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';

import '../features/overlay_settings/overlay_appearance_preview_page_test.dart'
    show Workspace, appearance;

/// D415 review: 夜影 / 裁决 are saved as the visor plus `requestedSkin`, so
/// 使用中 must follow what the overlay shows, not the raw `skin`.
void main() {
  test('wearing 裁决 and 夜影 from 我的 moves 使用中 with it', () async {
    final owner = OverlayWorkspaceModule(
      Workspace(
        appearances: [
          appearance('Default'),
          appearance('Visor'),
          appearance('NightShadow').copyWith(isAvailable: true),
          appearance('Verdict').copyWith(isAvailable: true),
        ],
      ),
    );
    addTearDown(owner.dispose);
    await owner.initialize();
    final visors = OverlayPointsVisorSwitch(owner);
    var changes = 0;
    visors.addListener(() => changes++);

    for (final item in [
      'visor.verdict-v2',
      'visor.nightshade-v2',
      'visor.default',
    ]) {
      expect(visors.blockedReason(item), isNull, reason: item);
      visors.wear(item);
      expect(visors.worn, item);
    }
    expect(changes, greaterThan(0));
  });

  test('an appearance you cannot use stays visible with its reason', () async {
    final owner = OverlayWorkspaceModule(Workspace());
    addTearDown(owner.dispose);
    await owner.initialize();
    final visors = OverlayPointsVisorSwitch(owner);

    expect(visors.blockedReason('visor.verdict-v2'), 'mineVisorUnavailable');
    visors.wear('visor.verdict-v2');
    expect(visors.worn, 'visor.default');
  });

  test('an owned visor still being read says 正在读取, not unavailable', () async {
    final owner = OverlayWorkspaceModule(
      Workspace(
        appearances: [
          appearance('Default'),
          appearance('Visor'),
          appearance('NightShadow').copyWith(isOwnershipPending: true),
          appearance('Verdict'),
        ],
      ),
    );
    addTearDown(owner.dispose);
    await owner.initialize();
    final visors = OverlayPointsVisorSwitch(owner);

    expect(visors.blockedReason('visor.nightshade-v2'), 'mineVisorReading');
    expect(visors.blockedReason('visor.verdict-v2'), 'mineVisorUnavailable');
    visors.wear('visor.nightshade-v2');
    expect(visors.worn, 'visor.default');
  });
}

import 'package:flutter/foundation.dart';

import '../../features/overlay_settings/overlay_workspace_appearance_table.dart';
import '../../features/overlay_settings/overlay_workspace_module.dart';
import '../../features/overlay_settings/overlay_workspace_rules.dart';
import '../../features/points_shop/points_shop_mine.dart';

/// 我的 (D415) wears a visor through the same overlay setting as the
/// appearance page and "立即装备".
final class OverlayPointsVisorSwitch implements PointsVisorSwitch {
  OverlayPointsVisorSwitch(this._workspace);

  final OverlayWorkspaceModule _workspace;

  OverlayWorkspaceProjection get _view => _workspace.projection.value;

  @override
  void addListener(VoidCallback listener) =>
      _workspace.projection.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _workspace.projection.removeListener(listener);

  /// The visor the overlay shows, read the way the appearance page reads it:
  /// 夜影 and 裁决 are saved as the visor plus `requestedSkin`.
  @override
  String? get worn {
    final settings = _view.settings;
    final snapshot = _view.snapshot;
    if (settings == null || snapshot == null) return null;
    final id = overlayWorkspaceCurrentAppearanceId(
      settings,
      snapshot.appearances,
    );
    return overlayAppearancesById[id]?.itemId;
  }

  String? _skinOf(String itemId) {
    for (final entry in overlayAppearanceTable) {
      if (entry.itemId == itemId) return entry.id;
    }
    return null;
  }

  @override
  String? blockedReason(String itemId) {
    final view = _view;
    if (!view.available || view.snapshot == null) return 'mineVisorBlocked';
    if (view.busy) return 'mineVisorBusy';
    final skin = _skinOf(itemId);
    if (skin == null || overlayAppearancesHiddenUntilV2.contains(skin)) {
      return 'mineVisorUnavailable';
    }
    final entry = view.snapshot!.appearances
        .where((entry) => entry.id == skin)
        .firstOrNull;
    if (entry != null && entry.isAvailable && entry.isReleased) return null;
    // Owned visors read as unavailable until the host has the account's
    // points ownership; say it is still reading instead (0.7.5.1).
    return entry?.isOwnershipPending == true
        ? 'mineVisorReading'
        : 'mineVisorUnavailable';
  }

  @override
  void wear(String itemId) {
    final skin = _skinOf(itemId);
    if (skin != null && blockedReason(itemId) == null) {
      _workspace.updateSetting('skin', skin);
    }
  }
}

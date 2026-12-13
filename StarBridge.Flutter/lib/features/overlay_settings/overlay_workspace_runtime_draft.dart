import 'package:flutter/foundation.dart';

import 'overlay_workspace_models.dart';

// Moved out of overlay_workspace_models.dart for the 800-line size gate.

@immutable
final class OverlayWorkspaceRuntimeDraft {
  const OverlayWorkspaceRuntimeDraft({
    required this.expectedRevision,
    required this.settings,
    required this.layout,
    required this.hotkey,
    this.sources,
    this.appearanceOptions,
  });

  final int expectedRevision;
  final OverlayWorkspaceSettings settings;
  final List<OverlayWorkspaceLayoutItem> layout;
  final OverlayWorkspaceHotkey hotkey;
  final OverlayPresetSources? sources;
  final OverlayAppearanceOptions? appearanceOptions;

  Map<String, Object?> toMap() => <String, Object?>{
    'expectedRevision': expectedRevision,
    'settings': settings.toMap(),
    'layout': layout.map((item) => item.toMap()).toList(growable: false),
    'hotkey': hotkey.toUpdateMap(),
    if (sources != null) 'sources': sources!.toMap(),
    if (appearanceOptions != null)
      'appearanceOptions': appearanceOptions!.toMap(),
  };
}

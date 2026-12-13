import 'package:flutter/foundation.dart';

import 'overlay_workspace_models.dart';
import 'overlay_workspace_projection.dart';

/// The module's preset actions (moved out of overlay_workspace_module.dart for
/// the 800-line size gate; behaviour unchanged).
mixin OverlayWorkspaceModulePresets {
  ValueListenable<OverlayWorkspaceProjection> get projection;
  Future<bool> save();

  /// Applies [mutation] as a preset action.
  @protected
  Future<bool> applyPresetMutation(
    OverlayWorkspaceMutation mutation, {
    bool preserveDraft = false,
  });

  Future<bool> createPreset(String name) =>
      applyPresetMutation(OverlayWorkspaceMutation.createPreset(name));

  Future<bool> duplicatePreset(String presetId, String name) =>
      applyPresetMutation(
        OverlayWorkspaceMutation.duplicatePreset(presetId, name),
      );

  Future<bool> renamePreset(String presetId, String name) =>
      applyPresetMutation(
        OverlayWorkspaceMutation.renamePreset(presetId, name),
        preserveDraft: true,
      );

  Future<bool> configurePreset(
    String presetId,
    String name,
    OverlaySourceBinding binding,
    bool autoSwitch, {
    String? replaceAutoSwitchPresetId,
    int? expectedRevision,
  }) async {
    // Pending edits save first and the write is built from that saved plan,
    // so it never writes older module sources back over them.
    if (projection.value.dirty && !await save()) return false;
    final current = projection.value;
    final preset = current.snapshot?.presets
        .where((p) => p.id == presetId)
        .firstOrNull;
    if (current.snapshot?.sourcePresetsEnabled != true ||
        preset?.sources == null ||
        expectedRevision != null &&
            current.snapshot?.revision != expectedRevision) {
      return false;
    }
    return applyPresetMutation(
      OverlayWorkspaceMutation.configurePresetSources(
        presetId,
        OverlayPresetSources(
          binding: binding,
          autoSwitch: autoSwitch,
          modules: preset!.sources!.modules,
          chatSources: preset.sources!.chatSources,
        ),
        name: name,
        replaceAutoSwitchPresetId: replaceAutoSwitchPresetId,
      ),
      preserveDraft: true,
    );
  }

  Future<bool> deletePreset(String presetId) =>
      applyPresetMutation(OverlayWorkspaceMutation.deletePreset(presetId));

  Future<bool> resetPreset(String presetId) =>
      applyPresetMutation(OverlayWorkspaceMutation.resetPreset(presetId));

  Future<bool> importPreset({
    required String name,
    required OverlayWorkspaceSettings settings,
    required List<OverlayWorkspaceLayoutItem> layout,
    OverlayPresetSources? sources,
  }) => applyPresetMutation(
    OverlayWorkspaceMutation.importPreset(
      name: name,
      settings: settings,
      layout: layout,
      sources: sources,
    ),
    preserveDraft: true,
  );
}

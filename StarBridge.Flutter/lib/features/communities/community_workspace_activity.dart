import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../platform/bridge/activity_protocol.dart';
import 'community_activity_navigation.dart';
import 'community_settings_workspace.dart';
import 'community_workspace_controller.dart';
import 'community_workspace_view.dart';

/// Section selection of the community workspace, kept in its own library (no `part`).
mixin CommunitySectionSelection on State<CommunityWorkspaceView> {
  CommunityWorkspaceController get model;
  Future<bool> confirmLeave();
  void setSectionSource(InteractionSource source);

  String workspaceSection = 'members';
  ActivityOpening? sectionOpening;
  int sectionNavigation = 0;
  int? openedActivitySerial;

  Future<void> selectWorkspaceSection(String section) => runStarBridgeActivation(
    StarBridgeActivationOrigin.sourceOf(context),
    () => _selectSectionWithOrigin(section),
  );

  Future<void> _selectSectionWithOrigin(String section) async {
    if (section == workspaceSection && section != 'broadcast') return;
    final owner = model, navigation = ++sectionNavigation;
    await selectCommunityActivitySection(
      port: widget.port,
      activity: section == 'broadcast',
      confirm: confirmLeave,
      current: () =>
          mounted && owner == model && navigation == sectionNavigation,
      code: () => model.workspace?.code,
      activitySelected: () => workspaceSection == 'broadcast',
      select: (opening) => setState(() {
        sectionOpening = opening;
        workspaceSection = section;
        setSectionSource(currentStarBridgeActivationSource);
        if (section != 'manage') model.selectedSection = section;
      }),
    );
  }

  /// A settings page asked for from the sidebar menu; the settings
  /// workspace opens it once.
  CommunitySettingsRequest? settingsRequest;

  @override
  void didUpdateWidget(covariant CommunityWorkspaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // This State is kept across organizations: an untaken request belongs to
    // the one it was asked for (R1 P2-2).
    if (oldWidget.organizationKey != widget.organizationKey ||
        oldWidget.port != widget.port) {
      settingsRequest?.taken = true;
    }
  }

  int _settingsLower = 0;

  Future<void> openSettingsTab(String tab) async {
    final request = settingsRequest = CommunitySettingsRequest(tab);
    if (workspaceSection != 'manage') {
      await selectWorkspaceSection('manage');
      // Leaving was declined: a later visit to settings must not jump.
      if (!mounted || workspaceSection != 'manage') {
        request.taken = true;
        return;
      }
    }
    // The holo shell shows sections on its lower screen and opens it when
    // this serial changes; negative values never meet an activity serial.
    setState(() => openedActivitySerial = --_settingsLower);
  }

  void acceptActivityDestination() {
    final serial = widget.activityOpen;
    if (serial == null ||
        widget.opening?.current == false ||
        widget.consumeActivityDestination?.call(serial) == false) {
      return;
    }
    sectionOpening = null;
    sectionNavigation++;
    openedActivitySerial = serial;
    workspaceSection = model.selectedSection = 'broadcast';
  }
}

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import 'help_support_action.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'organization_privacy_detail_page.dart';
import '../communities/community_hangar_sharing_port.dart';
import '../official_fleet/official_fleet_models.dart';
import 'organization_privacy_editor.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_page.dart';
import 'local_privacy_scope_sections.dart';
import 'local_privacy_scoped_save.dart';
import 'main_fleet_runtime_sharing.dart';
import 'organization_notification_leave_guard.dart';
import 'organization_personal_settings.dart';
import 'privacy_bridge_editors.dart';

/// One organization's complete privacy on its own settings page: the same
/// shared controller, draft and save as the privacy settings page, so the two
/// cannot disagree. [communityCode] is null for the main fleet. The page around
/// it scrolls.
class OrganizationPrivacyPane extends StatefulWidget {
  const OrganizationPrivacyPane({
    required this.controller,
    this.communityCode,
    this.mainFleet = false,
    this.fleet,
    this.hangar,
    this.hangarSharing,
    super.key,
  });

  final LocalPrivacyController controller;
  final String? communityCode;
  final bool mainFleet;
  final OfficialFleetSummary? fleet;
  final Widget? hangar;
  final CommunityHangarSharingPort? hangarSharing;

  @override
  OrganizationPrivacyPaneState createState() => OrganizationPrivacyPaneState();
}

class OrganizationPrivacyPaneState extends State<OrganizationPrivacyPane> {
  late Future<bool> Function() _saveAction;
  VoidCallback? _removeLeaveGuard;
  PrivacyBridgeEditors? _events;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindEvents();
  }

  void _bindEvents() {
    final personal = OrganizationPersonalSettings.of(context);
    final next = personal?.eventSession == null
        ? null
        : privacyBridgeEditorsFor(
            widget.controller,
            personal!.eventSession,
            personal.scmOnly,
          );
    if (identical(next, _events)) return;
    _releaseEvents();
    _events = next;
    _events?.acquire();
  }

  void _releaseEvents() {
    final events = _events;
    if (events != null) events.release(events.drafts.settled, () {});
  }

  void _bindLeaveGuard() {
    _removeLeaveGuard?.call();
    _removeLeaveGuard = widget.mainFleet
        ? registerOrganizationNotificationLeaveGuard(confirmLeave)
        : null;
  }

  Future<bool> confirmLeave() async {
    await privacyQueueFor(widget.controller).settled;
    return true;
  }

  void _registerSave() {
    final controller = widget.controller;
    final code = widget.communityCode;
    _saveAction = () => controller.saveOrganization(code);
    if (!widget.mainFleet) privacyPageSaveActions[controller] = _saveAction;
  }

  @override
  void initState() {
    super.initState();
    _registerSave();
    _bindLeaveGuard();
    if (!widget.mainFleet) {
      widget.controller.organizationPrivacy.initialize();
    }
    widget.controller.open();
  }

  @override
  void didUpdateWidget(OrganizationPrivacyPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindEvents();
    if (oldWidget.mainFleet != widget.mainFleet) _bindLeaveGuard();
    if (identical(oldWidget.controller, widget.controller) &&
        oldWidget.mainFleet == widget.mainFleet &&
        oldWidget.communityCode == widget.communityCode) {
      return;
    }
    if (privacyPageSaveActions[oldWidget.controller] == _saveAction) {
      privacyPageSaveActions[oldWidget.controller] = null;
    }
    _registerSave();
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.closeEditor();
      if (!widget.mainFleet) {
        widget.controller.organizationPrivacy.initialize();
      }
      widget.controller.open();
    }
  }

  @override
  void dispose() {
    _releaseEvents();
    _removeLeaveGuard?.call();
    if (privacyPageSaveActions[widget.controller] == _saveAction) {
      privacyPageSaveActions[widget.controller] = null;
    }
    widget.controller.closeEditor();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.mainFleet
      ? MainFleetRuntimeSharing(
          controller: widget.controller,
          onSave: _saveAction,
          fleet: widget.fleet,
          hangar: widget.hangar,
        )
      : ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final c = widget.controller;
            final target = c.communityTargets?.communities
                .where(
                  (t) =>
                      t.code.toLowerCase() ==
                      widget.communityCode?.toLowerCase(),
                )
                .firstOrNull;
            if (target == null || c.draft == null) {
              return c.draft == null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (c.status == LocalPrivacyStatus.loading ||
                              c.status == LocalPrivacyStatus.initial)
                            Text(
                              AppStrings.of(context)
                                  .text('privacy.scope.organizations.loading'),
                            )
                          else ...[
                            Text(
                              AppStrings.of(context).text(
                                c.errorKey ??
                                    (c.status == LocalPrivacyStatus.signedOut
                                        ? c.accountWaitShown
                                              ? 'privacy.local.accountWaiting'
                                              : 'privacy.local.accountChanged'
                                        : 'privacy.local.readFailed'),
                              ),
                            ),
                            const SizedBox(height: 16),
                            HelpSupportAction(
                              controlKey: const Key(
                                'organization-privacy-retry',
                              ),
                              kind: StarBridgeActionKind.secondary,
                              onActivate: (_) async => c.refresh(),
                              child: Text(
                                AppStrings.of(context)
                                    .text('privacy.local.retry'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : LocalPrivacyOrganizationsSection(
                      controller: c,
                      onlyCode: widget.communityCode,
                    );
            }
            return OrganizationPrivacyDetailPage(
              embedded: true,
              controller: c,
              target: target,
              hangar: widget.hangarSharing,
              events: _events,
            );
          },
        );
}

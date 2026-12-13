import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'help_support_action.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_page.dart';
import 'local_privacy_scope_sections.dart';
import 'local_privacy_scoped_save.dart';
import 'main_fleet_runtime_sharing.dart';
import 'organization_notification_leave_guard.dart';

/// One organization's complete privacy on its own settings page: the same
/// shared controller, draft and save as the privacy settings page, so the two
/// cannot disagree. [communityCode] is null for the main fleet. The page around
/// it scrolls.
class OrganizationPrivacyPane extends StatefulWidget {
  const OrganizationPrivacyPane({
    required this.controller,
    this.communityCode,
    this.mainFleet = false,
    this.hangar,
    super.key,
  });

  final LocalPrivacyController controller;
  final String? communityCode;
  final bool mainFleet;
  final Widget? hangar;

  @override
  OrganizationPrivacyPaneState createState() => OrganizationPrivacyPaneState();
}

class OrganizationPrivacyPaneState extends State<OrganizationPrivacyPane> {
  late Future<bool> Function() _saveAction;
  VoidCallback? _removeLeaveGuard;

  void _bindLeaveGuard() {
    _removeLeaveGuard?.call();
    _removeLeaveGuard = widget.mainFleet
        ? registerOrganizationNotificationLeaveGuard(confirmLeave)
        : null;
  }

  Future<bool> confirmLeave() => confirmLocalPrivacyLeave(
    context,
    widget.controller,
    officialOnly: true,
    save: _saveAction,
    discard: widget.controller.discardOfficial,
  );

  void _registerSave() {
    final controller = widget.controller;
    final code = widget.communityCode;
    _saveAction = () => controller.saveOrganization(code);
    privacyPageSaveActions[controller] = _saveAction;
  }

  @override
  void initState() {
    super.initState();
    _registerSave();
    _bindLeaveGuard();
    widget.controller.open();
  }

  @override
  void didUpdateWidget(OrganizationPrivacyPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mainFleet != widget.mainFleet) _bindLeaveGuard();
    if (identical(oldWidget.controller, widget.controller) &&
        oldWidget.communityCode == widget.communityCode) {
      return;
    }
    if (privacyPageSaveActions[oldWidget.controller] == _saveAction) {
      privacyPageSaveActions[oldWidget.controller] = null;
    }
    _registerSave();
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.closeEditor();
      widget.controller.open();
    }
  }

  @override
  void dispose() {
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
          hangar: widget.hangar,
        )
      : ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final c = widget.controller;
            final strings = AppStrings.of(context);
            String t(String key) => strings.text('privacy.local.$key');
            if (c.status == LocalPrivacyStatus.initial ||
                c.status == LocalPrivacyStatus.loading) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (c.draft == null) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t(
                        c.status == LocalPrivacyStatus.signedOut
                            ? (c.accountWaitShown
                                  ? 'accountWaiting'
                                  : 'accountChanged')
                            : 'readFailed',
                      ),
                    ),
                    const SizedBox(height: 16),
                    HelpSupportAction(
                      controlKey: const Key('organization-privacy-retry'),
                      kind: StarBridgeActionKind.secondary,
                      onActivate: (_) async => c.refresh(),
                      child: Text(t('retry')),
                    ),
                  ],
                ),
              );
            }
            final code = widget.communityCode;
            return Column(
              key: const Key('organization-privacy-pane'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                  child: code == null
                      ? LocalPrivacyMainFleetPlaceholder(controller: c)
                      : LocalPrivacyOrganizationsSection(
                          controller: c,
                          onlyCode: code,
                        ),
                ),
                if (c.errorKey != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          strings.text(c.errorKey!),
                          style: TextStyle(
                            color: context.tokens.colors.warning,
                          ),
                        ),
                        // D6: after a failed or unclear save the editor is locked
                        // until a reread; this page had no way to start one.
                        HelpSupportAction(
                          controlKey: const Key('organization-privacy-reload'),
                          onActivate: c.saving
                              ? null
                              : (_) async {
                                  if (await confirmLocalPrivacyLeave(
                                    context,
                                    c,
                                  )) {
                                    await c.refresh();
                                  }
                                },
                          child: Text(strings.text('privacy.local.reload')),
                        ),
                      ],
                    ),
                  ),
                // D599 A: an unconfirmed positive sharing choice is never
                // resent in the background; the organization page offers the
                // existing confirmation flow instead.
                if (code != null)
                  ValueListenableBuilder<bool>(
                    valueListenable: c.communitySharingUnsaved,
                    builder: (context, unsaved, _) {
                      final review = c.requestCommunityConfirmation;
                      if (!unsaved || review == null) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: HelpSupportAction(
                            controlKey: const Key(
                              'organization-privacy-unsaved-retry',
                            ),
                            onActivate: (_) async => review(),
                            child: Text(
                              strings.text('communities.sharing.unsavedRetry'),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        key: const Key('organization-privacy-status'),
                        c.saving
                            ? t('saving')
                            : c.organizationDirty(code)
                            ? t('dirty')
                            : !c.hasSaved
                            ? t('defaults')
                            // D3: the main fleet says what sharing actually does
                            // now, not only that a local copy exists.
                            : code == null && c.publicationSupported
                            ? strings.text(switch ((
                                c.savedPublicationEnabled,
                                c.publicationView.state,
                              )) {
                                (false, _) => 'privacy.official.status.paused',
                                (_, 'applied') =>
                                  'privacy.official.status.applied',
                                // A withdrawal still in flight is waiting, not done.
                                (_, 'withdrawn') =>
                                  'privacy.official.status.withdrawn',
                                _ => 'privacy.official.status.pending',
                              })
                            : t('saved'),
                      ),
                      HelpSupportAction(
                        controlKey: const Key('organization-privacy-discard'),
                        onActivate: c.organizationDirty(code) && !c.saving
                            ? (_) => c.discardOrganization(code)
                            : null,
                        child: Text(t('discard')),
                      ),
                      HelpSupportAction(
                        controlKey: const Key('organization-privacy-save'),
                        kind: StarBridgeActionKind.primary,
                        onActivate: c.canSaveOrganization(code)
                            ? (_) async => _saveAction()
                            : null,
                        child: Text(t('save')),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../communities/community_hangar_sharing_port.dart';
import 'community_sharing.dart';
import 'local_privacy_controller.dart';
import 'organization_privacy_all_page.dart';
import 'organization_privacy_detail_page.dart';
import 'organization_privacy_editor.dart';
import 'organization_privacy_widgets.dart';
import 'privacy_bridge_editors.dart';
import 'v2/settings_layout.dart';

/// Owned by the privacy section, never by the workspace Navigator.
class OrganizationPrivacyNavigationController extends ChangeNotifier {
  bool all = false;
  CommunitySharingTarget? detail;

  /// A second-level privacy page outside organizations (events, game ID,
  /// room disclosure). Opened from the main page only.
  String? section;
  bool get canBack => all || detail != null || section != null;
  void openSection(String id) {
    section = id;
    notifyListeners();
  }

  void openAll() {
    all = true;
    detail = null;
    notifyListeners();
  }

  void openDetail(CommunitySharingTarget target) {
    detail = target;
    notifyListeners();
  }

  void back() {
    if (detail != null) {
      detail = null;
    } else if (section != null) {
      section = null;
    } else {
      all = false;
    }
    notifyListeners();
  }

  void reset() {
    section = null;
    all = false;
    detail = null;
    notifyListeners();
  }
}

class OrganizationPrivacyNavigation extends StatelessWidget {
  const OrganizationPrivacyNavigation({
    required this.controller,
    required this.privacy,
    required this.editors,
    required this.main,
    this.hangar,
    this.sections = const {},
    super.key,
  });

  /// Second-level pages by id: their title and content.
  final Map<String, (String, WidgetBuilder)> sections;
  final OrganizationPrivacyNavigationController controller;
  final LocalPrivacyController privacy;
  final PrivacyBridgeEditors editors;
  final CommunityHangarSharingPort? hangar;
  final Widget main;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final editor = privacy.organizationPrivacy;
      final queue = privacyQueueFor(privacy);
      void back() {
        // Dialogs keep their own Escape/back handling.
        if (ModalRoute.of(context)?.isCurrent == false) return;
        controller.back();
      }

      return CallbackShortcuts(
        bindings: {
          if (controller.canBack)
            const SingleActivator(LogicalKeyboardKey.escape): back,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Listener(
            onPointerDown: (event) {
              if (controller.canBack && event.buttons & kBackMouseButton != 0) {
                back();
              }
            },
            child: PopScope<void>(
              canPop: !controller.canBack,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && controller.canBack) back();
              },
              child: Stack(
                children: [
                  // Offstage preserves scroll/expanded controls without a route
                  // or an opaque surface; hidden pages cannot receive focus.
                  Offstage(
                    offstage: controller.canBack,
                    child: ExcludeFocus(
                      excluding: controller.canBack,
                      child: main,
                    ),
                  ),
                  if (sections[controller.section]
                      case (final title, final content)?)
                    SettingsPageLayout(
                      key: Key('privacy-section-${controller.section}'),
                      title: title,
                      header: OrganizationPrivacyBack(
                        label: orgText(context, 'back'),
                        onBack: controller.back,
                      ),
                      children: [content(context)],
                    ),
                  if (controller.all)
                    Offstage(
                      offstage: controller.detail != null,
                      child: ExcludeFocus(
                        excluding: controller.detail != null,
                        child: OrganizationPrivacyAllPage(
                          targets: privacy.communityTargets?.communities ?? [],
                          defaults: editor.fields,
                          scopeFor: editor.choice,
                          enabled: editor.canEdit && !queue.busy,
                          onBack: controller.back,
                          onOpen: controller.openDetail,
                          onSetFields: (targets, bits) => editor.change(
                            'batch',
                            () => editor.setSelection(targets, bits),
                          ),
                        ),
                      ),
                    ),
                  if (controller.detail case final target?)
                    OrganizationPrivacyDetailPage(
                      key: ValueKey('${target.code}\n${target.joinedAt}'),
                      controller: privacy,
                      target: target,
                      hangar: hangar,
                      events: editors,
                      onBack: controller.back,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

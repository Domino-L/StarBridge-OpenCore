import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';

import 'bridge_notification_sources.dart';
import 'local_privacy_controller.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// The viewer's own settings for one organization, for pages that show them
/// beside its management (user 2026-10-31). Without a host there are none, and
/// the pages simply leave these sections out.
class OrganizationPersonalSettings extends InheritedWidget {
  const OrganizationPersonalSettings({
    required this.privacy,
    required this.notificationSources,
    required super.child,
    this.eventSession,
    this.scmOnly,
    super.key,
  });

  final LocalPrivacyController? privacy;
  final BridgeClientSession? eventSession;
  final ValueListenable<bool>? scmOnly;
  final NotificationSourcesPort Function()? notificationSources;

  static OrganizationPersonalSettings? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<OrganizationPersonalSettings>();

  @override
  bool updateShouldNotify(OrganizationPersonalSettings oldWidget) =>
      !identical(privacy, oldWidget.privacy) ||
      !identical(eventSession, oldWidget.eventSession) ||
      !identical(scmOnly, oldWidget.scmOnly) ||
      !identical(notificationSources, oldWidget.notificationSources);
}

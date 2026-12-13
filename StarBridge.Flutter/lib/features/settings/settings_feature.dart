import 'package:flutter/widgets.dart';

import '../../app/feature_registry.dart';
import '../../app/routing/notification_settings_route.dart';
import '../../app/routing/screen_reading_route.dart';
import 'settings_models.dart';
import 'settings_page.dart';
import 'settings_entry_dialog.dart';

typedef SettingsContentBuilder = Widget Function(BuildContext context);

Iterable<FeatureDescriptor> createSettingsFeatures({
  required SettingsContentBuilder accountAndIdentityBuilder,
  required SettingsContentBuilder generalDataBuilder,
  required SettingsContentBuilder syncPrivacyBuilder,
  required SettingsContentBuilder notificationsBuilder,
  SettingsContentBuilder? diagnosticsBuilder,
  SettingsContentBuilder? helpSupportBuilder,
  SettingsContentBuilder? screenReadingBuilder,
  DestinationLeaveGuard? confirmPrivacyLeave,
  DestinationLeaveGuard? confirmNotificationsLeave,
  Map<String, SettingsEntryOpener> entryOpeners = const {},
  Widget Function(Widget)? accountScope,
  VoidCallback? accountDispose,
}) sync* {
  Future<bool> confirmLeave(BuildContext context) async {
    if (confirmNotificationsLeave != null &&
        !await confirmNotificationsLeave(context)) {
      return false;
    }
    if (!context.mounted) return false;
    return await confirmPrivacyLeave?.call(context) ?? true;
  }

  yield FeatureDescriptor(
    id: 'sharing-settings',
    route: '/settings/privacy',
    labelKey: 'settings.syncPrivacy',
    descriptionKey: 'settings.syncPrivacy.description',
    icon: StarBridgeIconSemantic.privacy,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'settings',
    order: 0,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        initialSection: SettingsSection.syncPrivacy,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        screenReadingBuilder: screenReadingBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  yield FeatureDescriptor(
    id: 'settings',
    route: '/settings',
    labelKey: 'navigation.settings',
    descriptionKey: 'navigation.settings.description',
    icon: StarBridgeIconSemantic.settings,
    navigationRegion: NavigationRegion.personal,
    order: 40,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        initialSection: SettingsSection.generalData,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        screenReadingBuilder: screenReadingBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  final notificationPage = GlobalKey<State<SettingsPage>>();
  yield FeatureDescriptor(
    id: 'notification-settings',
    route: notificationSettingsRoute,
    labelKey: 'settings.notifications',
    descriptionKey: 'settings.notifications.description',
    icon: StarBridgeIconSemantic.notifications,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'settings',
    order: 15,
    confirmLeave: confirmLeave,
    prepareExplicitOpen: () =>
        (isCurrent) =>
            SettingsPage.openNotifications(notificationPage, isCurrent),
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        key: notificationPage,
        initialSection: SettingsSection.notifications,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        screenReadingBuilder: screenReadingBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  if (screenReadingBuilder != null) {
    yield FeatureDescriptor(
      id: 'screen-reading-settings',
      route: screenReadingSettingsRoute,
      labelKey: 'settings.screenReading',
      descriptionKey: 'settings.screenReading.description',
      icon: StarBridgeIconSemantic.statusGame,
      navigationRegion: NavigationRegion.shortcut,
      navigationParentId: 'settings',
      order: 10,
      confirmLeave: confirmLeave,
      buildDestination: (_) => SettingsEntryOverrides(
        openers: entryOpeners,
        child: SettingsPage(
          initialSection: SettingsSection.screenReading,
          helpSupportBuilder: helpSupportBuilder,
          accountAndIdentityBuilder: accountAndIdentityBuilder,
          generalDataBuilder: generalDataBuilder,
          syncPrivacyBuilder: syncPrivacyBuilder,
          notificationsBuilder: notificationsBuilder,
          diagnosticsBuilder: diagnosticsBuilder,
          screenReadingBuilder: screenReadingBuilder,
          confirmPrivacyLeave: confirmPrivacyLeave,
          confirmNotificationsLeave: confirmNotificationsLeave,
        ),
      ),
    );
  }
  yield FeatureDescriptor(
    id: 'account-and-identity',
    appScopeBuilder: accountScope,
    onDispose: accountDispose,
    route: '/settings/account',
    labelKey: 'settings.accountIdentity',
    descriptionKey: 'settings.accountIdentity.description',
    icon: StarBridgeIconSemantic.account,
    navigationRegion: NavigationRegion.accountMenu,
    navigationParentId: 'settings',
    order: 20,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        initialSection: SettingsSection.accountIdentity,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        screenReadingBuilder: screenReadingBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
}

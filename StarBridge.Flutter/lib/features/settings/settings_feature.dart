import 'package:flutter/widgets.dart';

import '../../app/feature_registry.dart';
import '../../app/routing/notification_settings_route.dart';
import '../../app/routing/game_telemetry_route.dart';
import '../../app/routing/screen_reading_route.dart';
import 'settings_models.dart';
import 'settings_page.dart';
import 'settings_entry_dialog.dart';
import 'v2/settings_search_index.dart';

typedef SettingsContentBuilder = Widget Function(BuildContext context);

Iterable<FeatureDescriptor> createSettingsFeatures({
  required SettingsContentBuilder accountAndIdentityBuilder,
  required SettingsContentBuilder generalDataBuilder,
  required SettingsContentBuilder syncPrivacyBuilder,
  required SettingsContentBuilder notificationsBuilder,
  SettingsContentBuilder? diagnosticsBuilder,
  SettingsContentBuilder? helpSupportBuilder,
  SettingsContentBuilder? gameTelemetryBuilder,
  VoidCallback? gameTelemetryDispose,
  SettingsContentBuilder? screenReadingBuilder,
  SettingsContentBuilder? personalizationBuilder,
  SettingsContentBuilder? dataRecordsBuilder,
  DestinationLeaveGuard? confirmPrivacyLeave,
  DestinationLeaveGuard? confirmNotificationsLeave,
  Map<String, SettingsEntryOpener> entryOpeners = const {},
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
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.syncPrivacy,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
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
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.generalData,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  yield FeatureDescriptor(
    id: 'settings-personalization',
    route: '/settings/personalization',
    labelKey: 'settings.personalization',
    descriptionKey: 'settings.personalization.description',
    icon: StarBridgeIconSemantic.scene,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'settings',
    order: 5,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.personalization,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  yield FeatureDescriptor(
    id: 'settings-data',
    route: '/settings/data',
    labelKey: 'settings.dataRecords',
    descriptionKey: 'settings.dataRecords.description',
    icon: StarBridgeIconSemantic.cache,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'settings',
    order: 6,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.dataRecords,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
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
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.notifications,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
  yield FeatureDescriptor(
    id: 'game-telemetry-settings',
    onDispose: gameTelemetryDispose,
    route: gameTelemetrySettingsRoute,
    labelKey: 'settings.gameTelemetry',
    descriptionKey: 'settings.gameTelemetry.description',
    icon: StarBridgeIconSemantic.connected,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'settings',
    order: 10,
    confirmLeave: confirmLeave,
    buildDestination: (_) => SettingsEntryOverrides(
      openers: entryOpeners,
      child: SettingsPage(
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.gameTelemetry,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        screenReadingBuilder: screenReadingBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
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
          searchResultsBuilder: buildSettingsSearchResults,
          initialSection: SettingsSection.screenReading,
          helpSupportBuilder: helpSupportBuilder,
          accountAndIdentityBuilder: accountAndIdentityBuilder,
          generalDataBuilder: generalDataBuilder,
          syncPrivacyBuilder: syncPrivacyBuilder,
          notificationsBuilder: notificationsBuilder,
          diagnosticsBuilder: diagnosticsBuilder,
          gameTelemetryBuilder: gameTelemetryBuilder,
          screenReadingBuilder: screenReadingBuilder,
          personalizationBuilder: personalizationBuilder,
          dataRecordsBuilder: dataRecordsBuilder,
          confirmPrivacyLeave: confirmPrivacyLeave,
          confirmNotificationsLeave: confirmNotificationsLeave,
        ),
      ),
    );
  }
  yield FeatureDescriptor(
    id: 'account-and-identity',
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
        searchResultsBuilder: buildSettingsSearchResults,
        initialSection: SettingsSection.accountIdentity,
        helpSupportBuilder: helpSupportBuilder,
        accountAndIdentityBuilder: accountAndIdentityBuilder,
        generalDataBuilder: generalDataBuilder,
        syncPrivacyBuilder: syncPrivacyBuilder,
        notificationsBuilder: notificationsBuilder,
        diagnosticsBuilder: diagnosticsBuilder,
        gameTelemetryBuilder: gameTelemetryBuilder,
        screenReadingBuilder: screenReadingBuilder,
        personalizationBuilder: personalizationBuilder,
        dataRecordsBuilder: dataRecordsBuilder,
        confirmPrivacyLeave: confirmPrivacyLeave,
        confirmNotificationsLeave: confirmNotificationsLeave,
      ),
    ),
  );
}

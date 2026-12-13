import 'package:flutter/material.dart';

import '../../features/account/account_models.dart';
import '../../features/account/account_module.dart';
import '../../features/local_records/bridge_local_records.dart';
import '../../features/local_records/local_records_page.dart';
import '../../features/local_records/local_records_port.dart';
import '../../features/local_records/local_records_settings.dart';
import '../../features/personal_profile/personal_profile_showcase_frame.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../feature_registry.dart';
import '../localization/app_strings.dart';
import '../routing/local_records_entry.dart';

final class LocalRecordsComposition {
  LocalRecordsComposition(BridgeClientSession session, this.account)
    : port = BridgeLocalRecords(session);

  final LocalRecordsPort port;
  final AccountModule account;

  bool _eligible(AccountProjection owner) =>
      port.supported &&
      owner.generation == port.generation &&
      (owner.isSignedIn || owner.isLegacyAccount);

  Widget setting(bool? gameplayEnabled) => ValueListenableBuilder(
    valueListenable: account.projection,
    builder: (context, owner, _) => _eligible(owner)
        ? LocalRecordsSettingsControl(
            port: port,
            gameplayEnabled: gameplayEnabled,
            key: ValueKey(owner.generation),
          )
        : const SizedBox.shrink(),
  );

  FeatureDescriptor get feature => FeatureDescriptor(
    id: 'local-records',
    route: localRecordsRoute,
    labelKey: 'localRecords.title',
    descriptionKey: 'localRecords.description',
    icon: StarBridgeIconSemantic.playtime,
    navigationRegion: NavigationRegion.shortcut,
    navigationParentId: 'personal-profile',
    order: 40,
    appScopeBuilder: (child) => ValueListenableBuilder(
      valueListenable: account.projection,
      child: child,
      builder: (context, owner, child) =>
          LocalRecordsEntryScope(available: _eligible(owner), child: child!),
    ),
    buildDestination: (_) => ValueListenableBuilder(
      valueListenable: account.projection,
      builder: (context, owner, _) => _eligible(owner)
          ? LocalRecordsPage(
              port: port,
              sectionBuilder: ProfileShowcaseBand.new,
              key: ValueKey(owner.generation),
            )
          : Center(
              child: Text(
                AppStrings.of(context).text('localRecords.unavailable'),
              ),
            ),
    ),
  );
}

LocalRecordsComposition? composeLocalRecords(
  BridgeClientSession? session,
  AccountModule account,
) =>
    session != null &&
        session.hostCapabilities.contains(BridgeLocalRecords.capability)
    ? LocalRecordsComposition(session, account)
    : null;

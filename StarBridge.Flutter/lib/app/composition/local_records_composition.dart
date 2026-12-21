import 'package:flutter/material.dart';

import '../../features/account/account_models.dart';
import '../../features/account/account_module.dart';
import '../../features/achievements/achievement_collection_session.dart';
import '../../features/achievements/achievement_presentation.dart';
import '../../features/local_records/bridge_local_records.dart';
import '../../features/local_records/journal/bridge_journal.dart';
import '../../features/local_records/journal/view/journal_copy.dart';
import '../../features/local_records/journal/view/journal_page.dart';
import '../../features/local_records/local_records_page.dart';
import '../../features/local_records/local_records_port.dart';
import '../../features/local_records/local_records_settings.dart';
import '../../features/personal_profile/personal_profile_showcase_frame.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../feature_registry.dart';
import '../localization/app_strings.dart';
import '../routing/local_records_entry.dart';

final class LocalRecordsComposition {
  LocalRecordsComposition(
    BridgeClientSession session,
    this.account,
    this._scmAchievements, {
    this.playtime,
  }) : port = BridgeLocalRecords(session),
       _journal = BridgeJournal(session);

  final LocalRecordsPort port;
  final AccountModule account;
  final BridgeJournal _journal;
  final AchievementCollectionSession _scmAchievements;
  final JournalPlaytime? playtime;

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

  Widget _destination(
    BuildContext context,
    AccountProjection owner,
    Widget? _,
  ) {
    final strings = AppStrings.of(context);
    if (!_eligible(owner)) {
      return Center(child: Text(strings.text('localRecords.unavailable')));
    }
    final key = ValueKey(owner.generation);
    final supported = _journal.supported;
    final records = LocalRecordsPage(
      key: supported ? null : key,
      embedded: supported,
      port: port,
      sectionBuilder: ProfileShowcaseBand.new,
    );
    if (!supported) return records;

    // Listening to the lazy collection can trigger refreshes. Only peek at
    // the current snapshot when a journal entry needs a display name.
    JournalAchievement? achievement(String id) {
      if (!id.startsWith('scm-') || owner.generation != port.generation) {
        return null;
      }
      final cached = _scmAchievements.collection.value;
      if (cached.generation != owner.generation || !cached.isConfirmed(id)) {
        return null;
      }
      for (final item in cached.catalog) {
        if (item.id != id) continue;
        final display = AchievementPresentation(item, cached, strings);
        return display.concealed ? null : (name: display.name, asset: null);
      }
      return null;
    }

    return JournalPage(
      key: key,
      port: _journal,
      playtime: playtime,
      achievement: achievement,
      footer: records,
    );
  }

  FeatureDescriptor get feature => FeatureDescriptor(
    id: 'local-records',
    route: localRecordsRoute,
    // With the journal this is a destination of its own, under 成就中心.
    labelKey: _journal.supported ? 'journal.title' : 'localRecords.title',
    descriptionKey: 'localRecords.description',
    icon: StarBridgeIconSemantic.playtime,
    navigationRegion: _journal.supported
        ? NavigationRegion.accountMenu
        : NavigationRegion.shortcut,
    navigationParentId: _journal.supported ? null : 'personal-profile',
    order: _journal.supported ? 16 : 40,
    appScopeBuilder: (child) => ValueListenableBuilder(
      valueListenable: account.projection,
      child: child,
      builder: (context, owner, child) =>
          LocalRecordsEntryScope(available: _eligible(owner), child: child!),
    ),
    buildDestination: (_) => ValueListenableBuilder(
      valueListenable: account.projection,
      builder: _destination,
    ),
  );
}

LocalRecordsComposition? composeLocalRecords(
  BridgeClientSession? session,
  AccountModule account,
  AchievementCollectionSession scmAchievements, {
  JournalPlaytime? playtime,
}) =>
    session != null &&
        session.hostCapabilities.contains(BridgeLocalRecords.capability)
    ? LocalRecordsComposition(
        session,
        account,
        scmAchievements,
        playtime: playtime,
      )
    : null;

import 'achievement_catalog.dart';
import 'achievement_collection_port.dart';

/// The achievements that exist for this player (D1647). Everything that lists
/// or counts achievements starts here: a telemetry achievement not yet earned
/// is left out entirely while [telemetry] cannot judge it.
List<AchievementDefinition> availableAchievements(
  List<AchievementDefinition> catalog,
  AchievementCollection collection, {
  required bool telemetry,
}) => telemetry
    ? catalog
    : [
        for (final d in catalog)
          if (!d.requiresTelemetry || collection.isEarned(d.id)) d,
      ];

/// Presentation only. Each source retains its own replacement/cache policy.
AchievementCollection combineAchievementSources(
  AchievementCollection bridge,
  AchievementCollection? scm,
  List<AchievementDefinition> bridgeCatalog,
) {
  if (scm == null || scm.generation != bridge.generation) return bridge;
  final ready = bridge.isReady || scm.isReady;
  return AchievementCollection(
    generation: bridge.generation,
    status: ready ? AchievementCollectionStatus.ready : bridge.status,
    catalog: [...bridgeCatalog, ...scm.catalog],
    earnedAt: {...bridge.earnedAt, ...scm.earnedAt},
    ownedIds: {...bridge.ownedIds, ...scm.ownedIds},
    completedContracts: bridge.completedContracts,
    unknownIds: {
      if (!bridge.isReady) ...bridgeCatalog.map((d) => d.id),
      if (!scm.isReady) ...scm.catalog.map((d) => d.id),
    },
    progress: bridge.progress == null && scm.progress == null
        ? null
        : {...?bridge.progress, ...?scm.progress},
    rarityState: bridge.rarityState,
    percentages: bridge.percentages,
    tiers: bridge.tiers,
    contractRecords: bridge.contractRecords,
    cachedAtUtc: bridge.cachedAtUtc ?? scm.cachedAtUtc,
    synchronizedAtUtc: bridge.synchronizedAtUtc ?? scm.synchronizedAtUtc,
    isRefreshing: bridge.isRefreshing || scm.isRefreshing,
    refreshFailed: bridge.refreshFailed || scm.refreshFailed,
  );
}

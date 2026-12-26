namespace StarBridge.HostRuntime;

using StarBridge.HostRuntime.Achievements;

public sealed partial class AccountBridgeRuntime
{
    private AchievementCelebrationDelivery? _achievementCelebration;
    private LeaderboardPlaceDelivery? _leaderboardPlaces;

    private void ConfigureLeaderboardPlaces(Overlay.ILeaderboardPlaceSink? sink, Notifications.GlobalQuietRuntime? quiet,
        Func<Notifications.AchievementReminderSettings>? reminders)
    {
        using var configuration = EnterAccountBusinessConfiguration();
        if (configuration is null) throw new InvalidOperationException("Account background work has retired.");
        _leaderboardPlaces?.Configure(sink, quiet, reminders);
    }

    // The client's own banner; the overlay is not asked again for a place published here.
    private void PublishLeaderboardPlace(long generation, LeaderboardPlaceNotice notice) =>
        _dispatcher.PublishDomainEvent(LeaderboardPlaceDelivery.ClientEvent, generation, LeaderboardPlaceDelivery.Payload(notice));

    private ContractRecordStore? _contractRecordStore;
    private readonly HangarAchievementClassifier _hangarAchievementClassifier = new(Hangar.HangarShipNames.Resource("StarBridge.ShipDisplayCatalog.tsv"));
    private HangarAchievementEvidence? CaptureHangarAchievementEvidence()
    {
        var owner = GameplayOwner();
        var account = _host.CurrentContext;
        if (_disposed || owner.Context is null || account is null || _localHangarStore is null) return null;
        try
        {
            var snapshot = _localHangarStore.Read(account);
            var observation = _hangarAchievementClassifier.Capture(snapshot, title => Hangar.HangarShipNames.Lookup(title).CatalogId);
            return observation is not null && GameplayOwner() == owner && _host.CurrentContext == account ? new(owner.Context, owner.Generation, observation) : null;
        }
        catch (Hangar.LocalHangarStoreException) { return null; }
    }
    private void ObserveCrash(CrashEvidence evidence)
    {
        _achievements?.ObserveCrash(evidence);
        _achievements?.Wake();
    }
    private void ObserveCollection(CollectionEvidence evidence)
    {
        if (_achievements?.ObserveCollection(evidence) == true) _achievements.Wake();
    }
    private void ObserveCollectionItem(CollectionItemEvidence evidence)
    {
        if (_achievements?.ObserveCollectionItem(evidence) == true) _achievements.Wake();
    }
    private void ObserveEscape(EscapeEvidence evidence)
    {
        _achievements?.ObserveEscape(evidence);
        _achievements?.Wake();
    }
    private void ObserveFirstDeath(FirstDeathEvidence evidence)
    {
        _achievements?.ObserveFirstDeath(evidence);
        _achievements?.Wake();
    }
    internal LastDrinkDetector LastDrinkDetector { get; } = new();
    // Set by the native composition once the saved settings are read; until then the switch counts as off.
    internal Func<bool>? TelemetryAchievementsEnabled { get; set; }
    internal void TelemetryAchievementsSwitched() => _achievements?.LastDrinkSwitched();
    internal void NoteLastDrinkQualified() => _gameLog?.NoteLastDrinkQualified();
    private void ObserveLastDrink(LastDrinkEvidence evidence)
    {
        _achievements?.ObserveLastDrink(evidence);
        _achievements?.Wake();
    }
    private void ObserveCityArrival(CityArrivalEvidence evidence)
    {
        _achievements?.ObserveCity(evidence);
        _achievements?.Wake();
    }
    private void WakeContractAchievements() => _achievements?.ContractQueued();
    private (ContractRecordLines? Record, (string? Tier, int? BasisPoints) Rarity)
        ReadOwnCelebrationDetails(long generation, string id, int rank, DateTimeOffset at)
    {
        ContractRecordLines? record = null;
        var owner = GameplayOwner();
        if (owner.Context is not null && owner.Generation == generation && _contractRecordStore is not null &&
            Core.Achievements.ContractAchievementPolicy.IsAward(id))
        {
            try { record = _contractRecordStore.ReadLines(owner.Context, new(1, new() { [id] = at })).GetValueOrDefault(id); }
            catch (Exception error) when (ContractRecordStore.IsStorageError(error)) { }
        }
        return (record, owner.Generation == generation ? _achievements?.ReadRarity(owner)?.ForCelebration(id, rank) ?? default : default);
    }

    private void PublishSeriesEarned(long generation, string id, int rank, DateTimeOffset at) =>
        PublishOwnSeriesEarned(generation, id, rank, at, []);

    private void PublishOwnSeriesEarned(long generation, string id, int rank, DateTimeOffset at, IReadOnlyList<string> lowerTiers)
    {
        var owner = GameplayOwner();
        var (record, rarity) = ReadOwnCelebrationDetails(generation, id, rank, at);
        if (GameplayOwner() != owner) return;
        _achievementCelebration?.SeriesEarned(generation, id, rank, at, record, rarity, lowerTiers);
        _dispatcher.PublishDomainEvent("achievements.earned", generation,
            new { schemaVersion = 1, achievementId = id, rank, earnedAt = at });
    }

    // Native composition only; never advertised on the Flutter request bridge.
    public void ConfigureAchievementCelebration(IAchievementCelebrationSink sink) =>
        ConfigureAchievementCelebration(sink, null);

    private void ConfigureAchievementCelebration(IAchievementCelebrationSink sink,
        Func<Notifications.AchievementReminderSettings>? reminders)
    {
        using var configuration = EnterAccountBusinessConfiguration();
        if (configuration is null) throw new InvalidOperationException("Account background work has retired.");
        _achievementCelebration?.Configure(sink, reminders);
        _scmAchievementCelebrationReady = true;
        _scmAchievementUnlocks?.Wake();
    }

    // A client left open across days has no other moment to notice the new SCM
    // date. Waking is bounded by the runtime's one claim per date and account.
    private volatile bool _scmAchievementCelebrationReady;
    private void ObserveConfirmedAchievements(StarBridge.NativeBridge.BridgeAccountContext owner, AchievementSnapshot snapshot, Func<bool> current) =>
        _achievementCelebration?.ObserveConfirmed(owner, snapshot, current);

    private void ObservePublishedAchievements(StarBridge.NativeBridge.BridgeAccountContext owner, AchievementSnapshot snapshot, Func<bool> current)
    {
        RecordOwnAchievements(owner, snapshot, current);
        ObserveOfflineAchievements(owner, snapshot, current);
        if (_scmAchievementCelebrationReady && current()) _scmAchievementUnlocks?.Wake();
    }

    private void PublishFirstEntryEarned(long generation, DateTimeOffset at)
    {
        var owner = GameplayOwner();
        var rarity = owner.Generation == generation
            ? _achievements?.ReadRarity(owner)?.ForCelebration(Core.Achievements.FirstEntryAchievementPolicy.Id, 0)
            : null;
        _achievementCelebration?.FirstEntryEarned(generation, at, rarity ?? default);
        _dispatcher.PublishDomainEvent("achievements.earned", generation,
            new { schemaVersion = 1, achievementId = Core.Achievements.FirstEntryAchievementPolicy.Id, earnedAt = at });
    }
}

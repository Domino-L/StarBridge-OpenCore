using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Records;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private LocalRecordsRuntime? _localRecords;
    internal bool LocalRecordsModuleAbsent => _localRecords is null;

    internal static bool HandlesLocalRecords(string name) => name is "localRecords.settings" or "localRecords.setEnabled" or
        "localRecords.noticeShown" or "localRecords.summary" or "localRecords.import" or
        "localRecords.journal.month" or "localRecords.journal.history" or
        "localRecords.ship.read" or "localRecords.ship.assign" or "localRecords.ship.unassign";

    private void ConfigureLocalRecords(string root, TimeProvider time)
    {
        // Reuse first-use classification, including the persisted returning/started markers.
        var startup = new Onboarding.FirstUseStartupReader(root, () => null, record: false).Read();
        var source = _host as ScmAccountBridgeHost;
        _localRecords = new(root, time, startup.Eligibility == "returning" && startup.Reason != "completedSetup" ||
            startup.Reason == "completedSetup" && !File.Exists(Path.Combine(root,
                Onboarding.FirstUseStartupReader.MarkerDirectory, Onboarding.FirstUseStartupReader.StartedMarker)),
            active: !_firstUseCandidate, commitGate: source?.LocalRecordsCommitGate,
            isCurrentOwner: account => !LocalRecordsUnavailable && GameplayOwner().Context == account,
            overlayOwner: () => LocalRecordsUnavailable ? (null, Generation) : GameplayOwner(),
            withInventory: _localHangarStore is { } inventoryStore ? inventoryStore.WithRecordsInventory : null);
        if (_gameplayTime is not null)
            _gameplayTime.LocalRecordsSample = (account, generation, start, end, seconds, ended) =>
                _localRecords.Sample(account, start, end, seconds, ended, () => OwnsRecords(account, generation));
        if (_localHangarStore is not null)
            _localHangarStore.CaptureRecordsSaved = account =>
            {
                var captured = GameplayOwner();
                return captured.Context != account || LocalRecordsUnavailable ? null : (before, after) =>
                    _localRecords.HangarSaved(account, before, after, () => OwnsRecords(account, captured.Generation));
            };
        _gameLog?.ConfigureDetailedRecords(_localRecords);
        if (source is not null) source.LocalRecords = _localRecords;
        else _host.AccountChanged += LocalRecordsOwnerChanged;
    }

    private bool LocalRecordsUnavailable => _disposed || _localBusinessRetired ||
        (_firstUseCandidate ? _firstUseInstallation?.IsActive != true : _requestRetirement.IsClosed) ||
        _host is EnvironmentLockedAccountBridgeHost;

    private bool OwnsRecords(BridgeAccountContext owner, long generation) =>
        !LocalRecordsUnavailable && GameplayOwner() == (owner, generation);

    private void LocalRecordsOwnerChanged(long generation) => _localRecords?.OwnerChanged(null, generation);

    internal void ActivateInstalledLocalRecords() => _localRecords?.Activate();

    internal Action<bool>? StageFirstUseLocalRecordsChoice(bool enabled, string operationId, bool installed)
    {
        var owner = _host.CurrentContext;
        var generation = Generation;
        return owner is null ? null : _localRecords?.StageSetupChoice(owner,
            () => !_disposed && !_localBusinessRetired && Generation == generation && _host.CurrentContext == owner,
            enabled, installed, operationId);
    }

    public void SampleLocalOverlayUsage(bool open) => _localRecords?.SampleOverlay(open);

    private BridgeDispatchBatch DispatchLocalRecords(BridgeEnvelope request, CancellationToken token)
    {
        BridgeDispatchBatch Reply(object payload) => new(BridgeEnvelope.Response(request,
            JsonSerializer.SerializeToElement(payload, LocalRecordsBridgeJson)), []);
        var owner = GameplayOwner();
        bool Current() => !LocalRecordsUnavailable && GameplayOwner() == owner;
        bool RequestCurrent() => Current() && !token.IsCancellationRequested;
        var records = _localRecords;
        if (records is null || owner.Context is not { } account || !Current() ||
            request.SessionGeneration != owner.Generation || request.AccountContext != account)
            return Reply(new { state = "unavailable" });
        try
        {
            token.ThrowIfCancellationRequested();
            BridgeEnvelopeValidator.ValidateWireShape(request);
            BridgeEnvelopeValidator.RequireCurrentVersion(request);
            if (request.MessageType != BridgeMessageTypes.Request || request.Payload.ValueKind != JsonValueKind.Object ||
                request.Payload.GetRawText().Length > 256) return Reply(new { state = "unavailable" });
            Profiles.LocalPersonalProfileStore.RejectDuplicates(request.Payload);
            bool Consent() => Current() && _gameplayTime?.MissionImportConsentAllowed == true;
            var body = request.Payload;
            bool HasOnly(params string[] names) => body.EnumerateObject().All(field => names.Contains(field.Name));
            object reply;
            switch (request.Name)
            {
                case "localRecords.settings" when HasOnly():
                    reply = records.Settings(account, Consent(), current: RequestCurrent);
                    break;
                case "localRecords.setEnabled" when HasOnly("enabled"):
                    reply = records.Settings(account, Consent(), body.GetProperty("enabled").GetBoolean(),
                        current: RequestCurrent);
                    break;
                case "localRecords.noticeShown" when HasOnly():
                    reply = records.Settings(account, Consent(), shown: true,
                        current: RequestCurrent);
                    break;
                case "localRecords.journal.month" when HasOnly("month"):
                case "localRecords.journal.history" when HasOnly():
                    reply = records.Journal(account, request.Name == "localRecords.journal.history",
                        body.TryGetProperty("month", out var month) ? month.GetString() ?? throw new FormatException() : null,
                        () => _localMissionRecords is { } local ? LocalMissionRecordsStoreRead(local, account) : null,
                        RequestCurrent);
                    break;
                case "localRecords.summary" when HasOnly("from", "to"):
                    DateOnly? Day(string name) => !body.TryGetProperty(name, out var value) ? null :
                        DateOnly.TryParseExact(value.GetString(), "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture,
                            System.Globalization.DateTimeStyles.None, out var date) ? date : throw new FormatException();
                    var from = Day("from");
                    var to = Day("to");
                    if (from > to) return Reply(new { state = "unavailable" });

                    int? missions = null;
                    if (_localMissionRecords is { } missionRecords &&
                        LocalMissionRecordsStoreRead(missionRecords, account) is { } snapshot)
                    {
                        var zone = TimeZoneInfo.Local;
                        var today = LocalRecordsRuntime.Date(DateTimeOffset.UtcNow, zone);
                        var count = snapshot.Records.Count(row =>
                        {
                            var date = LocalRecordsRuntime.Date(row.CompletedAt, zone);
                            return date.Year == today.Year && date.Month == today.Month && date <= today;
                        });
                        if (count > 0) missions = count;
                    }
                    Hangar.LocalHangarSnapshot? inventory = null;
                    if (RequestCurrent() && _localHangarStore is { } hangar)
                        LocalRecordsRuntime.Ignore(() => inventory = hangar.Read(account));
                    if (inventory is not null) records.HangarRead(account, inventory, RequestCurrent);
                    reply = records.Summary(account, Consent(), missions, from, to, inventory, RequestCurrent);
                    break;
                case "localRecords.ship.read" when HasOnly("shipId"):
                case "localRecords.ship.assign" or "localRecords.ship.unassign" when HasOnly("shipId", "ref"):
                    if (body.GetProperty("shipId").GetString() is not { Length: > 0 and <= 128 } shipId)
                        return Reply(new { state = "unavailable" });
                    var reference = request.Name == "localRecords.ship.read" ? null : body.GetProperty("ref").GetString();
                    reply = records.Ship(account, request.Name, shipId, reference,
                        () => _localHangarStore?.Read(account), RequestCurrent);
                    break;
                case "localRecords.import" when HasOnly("action") &&
                    body.GetProperty("action").GetString() is "start" or "cancel" or "status":
                    reply = records.Import(account, body.GetProperty("action").GetString()!, Consent, Current,
                        _gameLog?.BoundLivePathForHistory, GameRecordingIdentityReady ? GameplayHandle() : null,
                        commit => _gameplayTime?.WithLocalRecordsConsent(commit) == true, token);
                    break;
                default:
                    reply = new { state = "unavailable" };
                    break;
            }
            token.ThrowIfCancellationRequested();
            return Current() ? Reply(reply) : Reply(new { state = "unavailable" });
        }
        catch (OperationCanceledException) { return new(BridgeEnvelope.CancelledResponse(request), []); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException or
            JsonException or ArgumentException or FormatException or InvalidOperationException or KeyNotFoundException or BridgeProtocolException)
        { return Reply(new { state = "unavailable" }); }
    }

    private static Support.MissionRecordsSnapshot? LocalMissionRecordsStoreRead(Support.LocalMissionRecords records,
        BridgeAccountContext account) => Support.LocalMissionRecordsStore.ReadExisting(records.DirectoryFor(account)!);

    private static readonly JsonSerializerOptions LocalRecordsBridgeJson = new(JsonSerializerDefaults.Web);

    private void RecordOwnAchievements(BridgeAccountContext owner, Achievements.AchievementSnapshot snapshot, Func<bool> current)
    {
        var generation = Generation;
        var completed = new Dictionary<string, DateTimeOffset>();
        try { if (_contractRecordStore is not null) completed = _contractRecordStore.ReadCompletions(owner, snapshot); }
        catch (Exception error) when (Achievements.ContractRecordStore.IsStorageError(error)) { }
        _localRecords?.Achievements(owner, snapshot.EarnedAt.Select(pair => new EarnedRecord(
            LocalRecordsRuntime.Date(completed.TryGetValue(pair.Key, out var done) && done < pair.Value ? done : pair.Value, TimeZoneInfo.Local),
            pair.Key, "starbridge")),
            () => current() && OwnsRecords(owner, generation));
    }

    private void RecordScmAchievements(BridgeAccountContext owner, Achievements.ScmAchievementCatalog catalog, Func<bool> current)
    {
        var generation = Generation;
        _localRecords?.Achievements(owner, ScmEarnedRecords(catalog), () => current() && OwnsRecords(owner, generation));
    }

    internal static IEnumerable<EarnedRecord> ScmEarnedRecords(Achievements.ScmAchievementCatalog catalog) =>
        catalog.Items.Where(item => item.Unlocked).Select(item => new EarnedRecord(
            item.UnlockedAtUtc is { } earned ? LocalRecordsRuntime.Date(earned, TimeZoneInfo.Local) : null,
            item.Id, "scm"));

    private async Task<Achievements.ScmAchievementCatalog> ReadScmAchievementSnapshotForRecordsAsync(
        BridgeAccountContext owner, CancellationToken token)
    {
        var expected = GameplayOwner();
        var catalog = await _host.ReadScmAchievementsAsync(owner, token).ConfigureAwait(false);
        LocalRecordsRuntime.Ignore(() =>
        {
            catalog.Validate();
            RecordScmAchievements(owner, catalog, () => !token.IsCancellationRequested && GameplayOwner() == expected);
        });
        return catalog;
    }

    private readonly object _localRecordsOrganizationsGate = new();
    private (BridgeAccountContext Owner, long Generation, string? Next, List<string> Codes)? _localRecordsOrganizations;

    private void RecordOrganizations(BridgeAccountContext owner, long generation, string? after, string? next,
        IReadOnlyList<OfflineOrganizationObservation> rows, Func<bool> current)
    {
        LocalRecordsRuntime.Ignore(() =>
        {
            lock (_localRecordsOrganizationsGate)
            {
                if (_localRecords is not { } records || !current() || !records.Enabled(owner))
                {
                    _localRecordsOrganizations = null;
                    return;
                }
                if (after is null) _localRecordsOrganizations = (owner, generation, null, []);
                if (_localRecordsOrganizations is not { } scan || scan.Owner != owner ||
                    scan.Generation != generation || scan.Next != after) return;
                scan.Codes.AddRange(rows.Select(row => row.Code));
                if (next is null)
                {
                    _localRecordsOrganizations = null;
                    records.Organizations(owner, scan.Codes, () => current() && OwnsRecords(owner, generation));
                }
                else _localRecordsOrganizations = (owner, generation, next, scan.Codes);
            }
        });
    }
}

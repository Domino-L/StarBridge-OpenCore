using StarBridge.NativeBridge;
using StarBridge.HostRuntime.Support;
using System.Text.Json;

namespace StarBridge.HostRuntime.Achievements;

internal sealed partial class AchievementRuntime : IDisposable
{
    private readonly AchievementOutbox _store;
    private readonly IAchievementRemote _remote;
    private readonly Func<(BridgeAccountContext? Context, long Generation)> _current;
    private readonly Func<FirstEntryEvidence?> _evidence;
    private readonly Action<long> _changed;
    private readonly Action<long, DateTimeOffset>? _earned;
    private readonly Action<BridgeAccountContext, AchievementSnapshot, Func<bool>>? _confirmed;
    private readonly Func<BridgeAccountContext, Func<bool>, Account.OfflineAchievementDisplay?>? _cached;
    private readonly Func<HangarAchievementEvidence?>? _hangarEvidence;
    private readonly HangarAchievementOutbox? _hangarStore;
    private HangarAchievementOutbox.Lease? _hangarLease;
    private readonly Action<long, string, int, DateTimeOffset>? _seriesEarned;
    private readonly Action<long, string, DateTimeOffset, AchievementProgress>? _progressObserved;
    private readonly Action<long, string, int, DateTimeOffset, IReadOnlyList<string>>? _hangarEarned;
    private readonly Action<long>? _drainCelebrations;
    private readonly Action<BridgeAccountContext, AchievementSnapshot, Func<bool>>? _reconcileCelebrations;
    private readonly SemaphoreSlim _gate = new(1);
    private readonly Lifecycle.AsyncWorkRetirement _retirement = new();
    private readonly Lifecycle.DeferredWorkTimer _timer;
    private readonly TimeProvider _time;
    private AchievementOutbox.Lease? _lease;
    private (BridgeAccountContext? Context, long Generation) _owner;
    private sealed record Published(BridgeAccountContext Owner, long Generation, AchievementSnapshot Snapshot,
        DateTimeOffset ConfirmedAt, bool RefreshFailed = false, bool FromCache = false)
    {
        internal long Revision { get; init; } = Interlocked.Increment(ref _revision);
    }
    private static long _revision;
    private Published? _published;
    private FirstEntryEvidence? _observedEvidence;
    private CancellationTokenSource? _active;
    private long _nextAttempt;
    private int _failures;
    private readonly object _recoveryGate = new();
    private (BridgeAccountContext Context, long Generation)? _pendingRecovery;
    private bool _recovering;
    private readonly Dictionary<string, object> _networkBackoffs = [];

    internal void Recovered(BridgeAccountContext context, long generation)
    {
        lock (_recoveryGate)
        {
            if (_disposed || _current() != (context, generation)) return;
            if (_pendingRecovery == (context, generation)) return;
            _pendingRecovery = (context, generation);
            Interlocked.Exchange(ref _nextAttempt, 0);
        }
        Wake();
    }
    private volatile bool _disposed;

    internal AchievementRuntime(AchievementOutbox store, IAchievementRemote remote,
        Func<(BridgeAccountContext? Context, long Generation)> current, Func<FirstEntryEvidence?> evidence,
        Action<long> changed, TimeProvider? time = null, bool startTimer = true,
        Action<long, DateTimeOffset>? earned = null, HangarAchievementOutbox? hangarStore = null,
        Func<HangarAchievementEvidence?>? hangarEvidence = null,
        Action<long, string, int, DateTimeOffset>? seriesEarned = null,
        Action<BridgeAccountContext, AchievementSnapshot, Func<bool>>? confirmed = null,
        Func<BridgeAccountContext, Func<bool>, Account.OfflineAchievementDisplay?>? cached = null, CityAchievementOutbox? cityStore = null,
        ContractAchievementStore? contractStore = null, ContractRecordStore? contractRecords = null,
        Action<long, string, int, DateTimeOffset, IReadOnlyList<string>>? hangarEarned = null,
        Action<long>? drainCelebrations = null,
        Action<BridgeAccountContext, AchievementSnapshot, Func<bool>>? reconcileCelebrations = null,
        Action<long, string, DateTimeOffset, AchievementProgress>? progressObserved = null,
        CrashAchievementOutbox? crashStore = null,
        EscapeAchievementOutbox? escapeStore = null,
        CollectionAchievementOutbox? collectionStore = null,
        FirstDeathAchievementOutbox? firstDeathStore = null,
        LastDrinkAchievementOutbox? lastDrinkStore = null,
        string? leaderboardRoot = null, Action<long, LeaderboardPlaceNotice>? leaderboardPlace = null,
        Func<bool>? lastDrinkAllowed = null, CollectionItemsOutbox? itemsStore = null)
    {
        _collectionStore = collectionStore;
        _lastDrinkStore = lastDrinkStore;
        _lastDrinkAllowed = lastDrinkAllowed;
        _itemsStore = itemsStore;
        _store = store; _remote = remote; _current = current; _evidence = evidence; _changed = changed;
        _earned = earned;
        _confirmed = confirmed;
        _cached = cached; _cityStore = cityStore; _crashStore = crashStore; _escapeStore = escapeStore; _firstDeathStore = firstDeathStore; _contractStore = contractStore;
        _contractRecords = contractRecords;
        _hangarStore = hangarStore; _hangarEvidence = hangarEvidence; _seriesEarned = seriesEarned;
        _hangarEarned = hangarEarned; _drainCelebrations = drainCelebrations; _reconcileCelebrations = reconcileCelebrations;
        _progressObserved = progressObserved;
        _time = time ?? TimeProvider.System;
        if (leaderboardRoot is not null && leaderboardPlace is not null)
            _places = new(leaderboardRoot, (owner, generation) =>
                !_disposed && !_retirement.IsClosed && _current() == (owner, generation),
                (owner, generation, track, token) => remote.ReadLeaderboardAsync(owner, generation, token, track),
                leaderboardPlace, time: _time, retirement: _retirement);
        _timer = new(_time, () => TickAsync(), TimeSpan.Zero, TimeSpan.FromSeconds(2));
        if (startTimer) _timer.Start();
    }
    internal bool StartDeferredWork() => !_disposed && !_retirement.IsClosed && _timer.Start();
    internal void Invalidate(long _)
    {
        lock (_recoveryGate) _pendingRecovery = null;
        Volatile.Write(ref _rarity, null);
        Volatile.Write(ref _published, null); Volatile.Write(ref _observedEvidence, null); Interlocked.Exchange(ref _nextAttempt, 0);
        try { Volatile.Read(ref _active)?.Cancel(); } catch (ObjectDisposedException) { }
    }
    internal void Wake() { _ = TickAsync(); }
    private Published? ReadPublished((BridgeAccountContext? Context, long Generation) owner)
    {
        if (_disposed || owner.Context is null || _current() != owner) return null;
        var value = Volatile.Read(ref _published);
        if (value is not null && value.Owner == owner.Context && value.Generation == owner.Generation) return value;
        try
        {
            bool Current() => !_disposed && !_retirement.IsClosed && _current() == owner;
            var cached = _cached?.Invoke(owner.Context, Current);
            if (cached is null || !Current()) return null;
            cached.Collection.Validate();
            value = new(owner.Context, owner.Generation, cached.Collection, cached.CachedAtUtc, FromCache: true);
            // A cloud completion may have installed a newer snapshot while the
            // encrypted display file was being read. Never replace it with disk.
            var existing = Interlocked.CompareExchange(ref _published, value, null);
            return Current() && (existing is null || existing.Owner == owner.Context && existing.Generation == owner.Generation)
                ? existing ?? value : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or
            System.Security.Cryptography.CryptographicException or JsonException or InvalidOperationException or ArgumentException)
        { return null; }
    }
    internal void Observe(FirstEntryEvidence? evidence)
    {
        if (evidence is not null && !_disposed && _current() == (evidence.Owner, evidence.Generation))
            Volatile.Write(ref _observedEvidence, evidence);
    }

    internal async Task TickAsync(bool force = false, CancellationToken token = default)
    {
        var caller = token;
        using var work = _retirement.Enter(caller);
        if (work is null || _disposed || !await _gate.WaitAsync(0, token).ConfigureAwait(false)) return;
        token = work.Token;
        (BridgeAccountContext? Context, long Generation) owner = default;
        try
        {
            lock (_recoveryGate)
            {
                owner = _current();
                _recovering = _pendingRecovery is { } pendingOwner && pendingOwner == owner;
                if (_recovering) Interlocked.Exchange(ref _nextAttempt, 0);
                _pendingRecovery = null;
            }
            bool Current() => !_disposed && !token.IsCancellationRequested && _current() == owner;
            if (_owner != owner) { _lease?.Dispose(); _lease = null; _hangarLease?.Dispose(); _hangarLease = null; _owner = owner; _failures = 0;
                _firstRetry = _hangarRetry = null;
                _startFamily = 0;
                _cityRetries.Clear();
                _networkBackoffs.Clear();
                _crashRetry = null;
                _escapeRetry = null;
                _collectionRetries.Clear();
                _itemsRetry = null;
                _firstDeathRetry = null;
                _lastDrinkRetry = null;
                _contractRetries.Clear();
                _contractStoreRetryAt = 0;
                var retained = Volatile.Read(ref _published);
                if (retained is null || retained.Owner != owner.Context || retained.Generation != owner.Generation) Volatile.Write(ref _published, null);
                Interlocked.Exchange(ref _nextAttempt, 0);
                if (owner.Context is not null && Current()) _drainCelebrations?.Invoke(owner.Generation);
            }
            if (owner.Context is null || !Current()) return;
            _lease ??= _store.Open(owner.Context);
            // Stores reuse validated content only while NTFS identity/change metadata is unchanged.
            // Keep the 2-second capture, evidence wakes, retry deadlines and 5-minute refresh intact.
            var pending = _lease.Read();
            var published = ReadPublished(owner);
            var alreadyEarned = published is not null && published.Owner == owner.Context && published.Generation == owner.Generation &&
                published.Snapshot.EarnedAt.ContainsKey(Core.Achievements.FirstEntryAchievementPolicy.Id);
            var latched = Volatile.Read(ref _observedEvidence);
            var evidence = latched is not null && latched.Owner == owner.Context && latched.Generation == owner.Generation ? latched : _evidence();
            if (!alreadyEarned && evidence is not null && evidence.Owner == owner.Context && evidence.Generation == owner.Generation &&
                evidence.Observation.IsValid && pending is null)
            { _lease.Save(evidence.Observation, Current); pending = evidence.Observation; Interlocked.Exchange(ref _nextAttempt, 0); }
            CaptureCrashPending(owner.Context, owner.Generation, Current);
            CaptureEscapePending(owner.Context, owner.Generation, Current);
            CaptureCollectionPending(owner.Context, owner.Generation, Current);
            CaptureItemsPending(owner.Context, owner.Generation, Current);
            CaptureFirstDeathPending(owner.Context, owner.Generation, Current);
            CaptureLastDrinkPending(owner.Context, owner.Generation, Current);
            ResumeLastDrink(owner.Context);
            // An unreadable city outbox stops city uploads only; first entry, contracts and hangar continue.
            try { CaptureCityPending(owner.Context, owner.Generation, Current); }
            catch (Exception error) when (CityStorageError(error)) { }
            CaptureHangarPending(owner.Context, owner.Generation, Current);
            if (!force && _time.GetUtcNow().UtcTicks < Interlocked.Read(ref _nextAttempt)) return;
            await SyncAsync(owner.Context, owner.Generation, pending, published, Current, token).ConfigureAwait(false);
        }
        // The lease is cancelled by its caller or by retirement. Retirement has already waited for the
        // physical request here, so its own cancellation is an ordinary exit, not a failed timer.
        catch (OperationCanceledException) when (token.IsCancellationRequested && !caller.IsCancellationRequested) { }
        catch (Exception error) when (!token.IsCancellationRequested)
        {
            try
            {
                if (owner.Context is not null && _contractStore is not null)
                {
                    using var lease = _contractStore.Open(owner.Context);
                    if (lease.Read().Runs.Any(run => run.Pending is not null))
                        IdentityGateJournal.Changed("contract-upload", $"code=blocked reason={IdentityGateJournal.Type(error)}");
                }
            }
            catch { /* Diagnostics must leave retry and publication unchanged. */ }
            var previous = Volatile.Read(ref _published);
            var delay = Math.Min(30, 1 << Math.Min(++_failures, 5));
            Interlocked.Exchange(ref _nextAttempt, _time.GetUtcNow().AddSeconds(delay).UtcTicks);
            if (previous is not null && _current() == (previous.Owner, previous.Generation) && !_disposed)
            {
                Interlocked.CompareExchange(ref _published, previous with { RefreshFailed = true, Revision = Interlocked.Increment(ref _revision) }, previous);
                if (!previous.RefreshFailed) _changed(previous.Generation);
            }
        }
        finally
        {
            if (_disposed) { _lease?.Dispose(); _lease = null; _hangarLease?.Dispose(); _hangarLease = null; }
            _recovering = false;
            _gate.Release();
            // A mid-round edge must survive SyncAsync's final deadline write.
            bool again;
            lock (_recoveryGate) again = _pendingRecovery is not null;
            if (again && !_disposed) Wake();
        }
    }

    internal async Task<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token)
    {
        try
        {
            BridgeEnvelopeValidator.ValidateWireShape(request); BridgeEnvelopeValidator.RequireCurrentVersion(request);
            var owner = _current();
            if (_disposed || owner.Context is null || request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
                return Error(request, "achievements.account_changed");
            Profiles.LocalPersonalProfileStore.RejectDuplicates(request.Payload);
            if (request.Name.StartsWith("achievements.leaderboard.", StringComparison.Ordinal))
                return await DispatchLeaderboardAsync(request, owner, token).ConfigureAwait(false);
            // Optional local-only conditional read. Never wake cloud sync or rarity for a probe.
            var local = request.Payload.TryGetProperty("localRevision", out var revision);
            if (request.MessageType != BridgeMessageTypes.Request || request.Name != "achievements.read" ||
                local && (!revision.TryGetInt64(out var known) || known < 0) ||
                request.Payload.GetRawText().Length > 128 || request.Payload.EnumerateObject().Count() != (local ? 2 : 1) ||
                request.Payload.GetProperty("schemaVersion").GetInt32() != 1) return Error(request, "achievements.invalid_request");
            var value = ReadPublished(owner);
            if (!local)
            {
                if (value is null) await TickAsync(force: true, token).ConfigureAwait(false);
                else _ = TickAsync(force: true);
            }
            token.ThrowIfCancellationRequested();
            value = ReadPublished(owner);
            if (_current() != owner) return Error(request, "achievements.account_changed");
            if (local && value is not null && value.Revision == revision.GetInt64())
                return new(BridgeEnvelope.Response(request, new { schemaVersion = 1, unchanged = true, revision = value.Revision }), []);
            var records = ReadContractRecords(owner.Context, value?.Snapshot);
            if (!local) _ = RefreshRarityAsync(owner);
            if (_current() != owner) return Error(request, "achievements.account_changed");
            var rarity = ReadRarityPublication(owner);
            return value is not null && value.Owner == owner.Context && value.Generation == owner.Generation
                ? new(BridgeEnvelope.Response(request, new { schemaVersion = value.Snapshot.SchemaVersion,
                    revision = value.Revision, earnedAt = value.Snapshot.EarnedAt, progress = value.Snapshot.Progress,
                    completedContracts = value.Snapshot.CompletedContracts,
                    rarity = rarity?.Value, rarityState = RarityState(rarity), contractRecords = records,
                    synchronizedAtUtc = value.ConfirmedAt, refreshFailed = value.RefreshFailed }), []) : Error(request, "achievements.unavailable");
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or BridgeProtocolException or FormatException or OverflowException)
        { return Error(request, "achievements.invalid_request"); }
    }
    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) => new(
        BridgeEnvelope.ErrorResponse(request, new(code, "Achievement collection operation failed.", true)), []);
    internal Task RetireAsync()
    {
        Dispose();
        return Task.WhenAll(_retirement.Close(), _timer.RetireAsync());
    }
    public void Dispose()
    {
        _disposed = true; _timer?.Dispose(); Invalidate(0);
        _ = _retirement.Close();
        // A task already in flight owns the lease until its ownership recheck completes.
        if (_gate.Wait(0)) { try { _lease?.Dispose(); _lease = null; _hangarLease?.Dispose(); _hangarLease = null; } finally { _gate.Release(); } }
    }

    private static bool SameProgress(Dictionary<string, int>? a, Dictionary<string, int>? b) =>
        a is null ? b is null : b is not null && a.Count == b.Count && a.All(p => b.GetValueOrDefault(p.Key, -1) == p.Value);
    private void CaptureHangarPending(BridgeAccountContext owner, long generation, Func<bool> current)
    {
        if (_hangarStore is null) return;
        try
        {
            _hangarLease ??= _hangarStore.Open(owner); var pending = _hangarLease.Read();
            if (_hangarEvidence?.Invoke() is not { } evidence || evidence.Owner != owner || evidence.Generation != generation || !evidence.Observation.IsValid) return;
            var progress = Volatile.Read(ref _published)?.Snapshot.Progress;
            if (pending is null && progress is not null && Core.Achievements.HangarAchievementPolicy.Ids.All(id =>
                progress.TryGetValue(id, out var value) && value >= Core.Achievements.HangarAchievementPolicy.Progress(id, evidence.Observation.Counts))) return;
            var next = pending?.Max(evidence.Observation) ?? evidence.Observation;
            if (pending != next) { _hangarLease.Save(next, current); Interlocked.Exchange(ref _nextAttempt, 0); }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException) { }
    }
    private async Task<AchievementSnapshot> UpdateHangarAsync(BridgeAccountContext owner, long generation,
        AchievementSnapshot snapshot, Func<bool> current, CancellationToken token, Action<AchievementSnapshot> publish)
    {
        if (_hangarStore is null) return snapshot;
        try
        {
            _hangarLease ??= _hangarStore.Open(owner);
            var pending = _hangarLease.Read();
            if (pending is null) { _hangarRetry = null; return snapshot; }
            var ids = Core.Achievements.HangarAchievementPolicy.Ids;
            if (snapshot.Progress is { } progress && ids.All(id => progress.TryGetValue(id, out var value) && value >= Core.Achievements.HangarAchievementPolicy.Progress(id, pending.Counts)))
            {
                _hangarLease.Save(null, current);
                _hangarStore.Upload.Clear(owner, current);
                _hangarRetry = null;
                return snapshot;
            }
            if (_hangarRetry?.NextAttempt > _time.GetUtcNow().UtcTicks && !(_recovering && _hangarRetry.Network)) return snapshot;
            var latest = pending;
            pending = _hangarStore.Upload.Pin(owner, latest, old => old.Max(latest) == latest, current);
            var receipt = await AwaitTransportAsync(
                _remote.ObserveHangarAsync(owner, generation, pending, token), token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested(); if (!current()) return snapshot; receipt.Validate();
            if (!ids.All(id => receipt.Progress.TryGetValue(id, out var value) && value >= Core.Achievements.HangarAchievementPolicy.Progress(id, pending.Counts))) throw new InvalidDataException();
            foreach (var id in ids)
            {
                var ranks = Enumerable.Range(1, 5).Where(level => receipt.NewlyEarned.Contains($"{id}-{level}")).ToArray();
                if (ranks.Length == 0 || !current()) continue;
                var rank = ranks[^1];
                var at = receipt.EarnedAt[$"{id}-{rank}"];
                if (_hangarEarned is null) _seriesEarned?.Invoke(generation, id, rank, at);
                else _hangarEarned(generation, id, rank, at, ranks[..^1].Select(level => $"{id}-{level}").ToArray());
            }
            snapshot = snapshot.MergeConfirmed(receipt.Snapshot); // Preserve independently acknowledged city/entry receipts.
            publish(snapshot);
            if (latest == pending) _hangarLease.Save(null, current);
            _hangarStore.Upload.Clear(owner, current);
            _hangarRetry = latest == pending ? null : new(0, 0);
        }
        catch (Exception error) when (current())
        {
            _hangarRetry = RetryUpload(_hangarRetry, error);
        }
        return snapshot;
    }
}

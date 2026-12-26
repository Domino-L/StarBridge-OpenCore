namespace StarBridge.HostRuntime.Achievements;

using StarBridge.Core.Achievements;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

// Presentation only. Neither this contract nor its Windows sink can grant or reset an award.
// D503: one more sub-goal of an unfinished counted achievement. Place is a journey token, or null for a run count.
public sealed record AchievementProgress(int Done, int Total, string? Place = null);

public sealed record AchievementCelebration(string AchievementId, DateTimeOffset EarnedAt,
    long Generation, Func<bool> IsCurrent, int Rank = 0, string? DisplayName = null, string? LocalImagePath = null, string? Receipt = null)
{
    public AchievementProgress? Progress { get; init; }
    public ContractRecordLines? ContractRecord { get; init; }
    // SCM summary card: how many further unlocks it stands for (build 105).
    public int SummaryCount { get; init; }
    public string? RarityTier { get; init; }
    public int? RarityBasisPoints { get; init; }
    public bool Backlog { get; init; }
    // The existing SCM backlog item already carries its type. The delivery
    // object is in-process; never include this value in a serialized notice.
    [System.Text.Json.Serialization.JsonIgnore]
    public string? ScmType { get; init; }
    internal CelebrationReceiptAcceptance? Acceptance { get; init; }
    internal Action? Presented { get; init; }
    internal Func<AchievementReminderSettings>? ReadReminders { get; init; }
    internal AchievementReminderSettings Reminders => ReadReminders?.Invoke() ?? AchievementReminderSettings.Default;
    // Native sinks call this synchronously before queue admission. It writes
    // nothing: a receipt already shown, or no longer pending, returns false.
    public bool TryAcceptReceipt() => Acceptance?.TryAccept() ?? true;
    public bool TryAdmitPlayback(GlobalQuietRuntime? quiet = null)
    {
        if (!CanPresent || !IsCurrent() || !TryAcceptReceipt()) return false;
        if (Reminders.Card && (quiet is null ||
            quiet.Admit(QuietKind.Achievement, Math.Max(1, SummaryCount)) == QuietAdmission.Allow)) return true;
        MarkSuppressed();
        return false;
    }

    // Both completed and intentionally suppressed celebrations retire the delivery receipt.
    // The recorded award remains independent from its presentation.
    public void MarkPresented() => CompleteReceipt();
    public void MarkSuppressed() => CompleteReceipt();
    private void CompleteReceipt() { try { Presented?.Invoke(); } catch { /* The receipt stays pending on storage failure. */ } }
    public bool CanPresent => HangarAchievementPolicy.Known(AchievementId) || JourneyAchievementPolicy.IsAward(AchievementId) || CollectionAchievementPolicy.IsAward(AchievementId) || ContractAchievementPolicy.IsAward(AchievementId) ||
        AchievementId == ScmAchievementPresentation.SummaryId && SummaryCount is >= 1 and <= 4096 ||
        ScmAchievementPresentation.ValidId(AchievementId) && DisplayName is { Length: > 0 and <= 160 } &&
        !string.IsNullOrWhiteSpace(DisplayName) && !DisplayName.Any(c => char.IsControl(c) && c is not ('\n' or '\t'));
}

internal sealed class CelebrationReceiptAcceptance(Func<bool> accept)
{
    internal bool TryAccept() => accept();
}

internal interface IAchievementCelebrationReceiptStore
{
    bool CanAdmit(BridgeAccountContext owner, IReadOnlyCollection<string> receipts, Func<bool> current);
    void MarkPresented(BridgeAccountContext owner, IReadOnlyCollection<string> receipts, Func<bool> current);
}

public interface IAchievementCelebrationSink
{
    // Call notice.TryAcceptReceipt synchronously before admission. A false
    // result is an already accepted receipt, acknowledged without re-enqueueing.
    void Submit(AchievementCelebration notice);
    void Clear();
}

internal sealed class AchievementCelebrationDelivery(
    Func<(BridgeAccountContext? Context, long Generation)> owner,
    IAchievementCelebrationReceiptStore? scmStore = null, OwnAchievementCelebrationStore? ownStore = null,
    Func<long, string, int, DateTimeOffset, (ContractRecordLines? Record, (string? Tier, int? BasisPoints) Rarity)>? ownDetails = null,
    Func<TimeSpan, Action, IDisposable>? schedule = null) : IDisposable
{
    private static readonly TimeSpan ShutdownAcknowledgementBudget = TimeSpan.FromSeconds(2);
    private readonly object _gate = new();
    // Own cards whose completed dwell could not be written yet (R1 P1-1). The host,
    // not the receiver, keeps retrying them, and a backlog never re-queues them.
    private readonly object _ackGate = new();
    private readonly List<(BridgeAccountContext Account, IReadOnlyList<string> Receipts)> _ownAcks = [];
    private IDisposable? _ackTimer, _drainTimer;
    private int _ackAttempt, _drainAttempt;
    private long _drainGeneration = -1;
    private readonly HashSet<(long Generation, string Id, int Rank, DateTimeOffset At)> _receipts = [];
    // Includes each SCM summary member and each own award key.
    private readonly HashSet<(long Generation, string Receipt)> _queued = [];
    private IAchievementCelebrationSink? _sink;
    private volatile Func<AchievementReminderSettings>? _reminders;
    internal bool CardsEnabled => _reminders?.Invoke().Card ?? true;
    private volatile bool _disposed;

    internal void Configure(IAchievementCelebrationSink sink, Func<AchievementReminderSettings>? reminders = null)
    {
        ArgumentNullException.ThrowIfNull(sink);
        lock (_gate)
        {
            if (_disposed) return;
            _sink = sink;
            _reminders = reminders;
            DrainOwn(owner().Generation);
        }
    }
    internal void FirstEntryEarned(long generation, DateTimeOffset at, (string? Tier, int? BasisPoints) rarity = default) =>
        SeriesEarned(generation, FirstEntryAchievementPolicy.Id, 0, at, rarity: rarity);
    internal void ProgressObserved(long generation, string id, DateTimeOffset at, AchievementProgress progress)
    {
        lock (_gate)
        {
            var captured = owner();
            if (_disposed || _sink is not { } sink || captured.Context is not { IsComplete: true } ||
                captured.Generation != generation) return;
            bool Current() => !_disposed && owner() == captured;
            var notice = new AchievementCelebration(id, at, generation, Current) { Progress = progress, ReadReminders = _reminders };
            if (!notice.Reminders.Card) return;
            try { sink.Submit(notice); }
            catch (InvalidOperationException) { }
        }
    }
    internal void ScmEarned(long generation, string id, DateTimeOffset at, string name, string? image, string? receipt = null, string? rarity = null, string? scmType = null) =>
        Deliver(generation, id, 0, at, name, image, receipt, rarity: (rarity, null), scmType: scmType);
    // One card standing for several SCM unlocks; showing it acknowledges all of them.
    internal void ScmSummary(long generation, IReadOnlyList<string> receipts, DateTimeOffset at)
    {
        // Members already queued (as single cards or an earlier summary) are not
        // repeated; the summary stands only for the rest.
        string[] members;
        lock (_gate) members = receipts.Distinct(StringComparer.Ordinal).Where(r => !_queued.Contains((generation, r))).ToArray();
        if (members.Length > 0)
            Deliver(generation, ScmAchievementPresentation.SummaryId, 0, at, receipt: string.Join('|', members), summary: members);
    }
    internal void SeriesEarned(long generation, string id, int rank, DateTimeOffset at, ContractRecordLines? record = null,
        (string? Tier, int? BasisPoints) rarity = default, IReadOnlyList<string>? lowerTiers = null)
    {
        var key = OwnAchievementCelebrationStore.Key(id, rank);
        if (OwnAchievementCelebrationStore.Card(key) != (id, rank)) return;
        lock (_gate)
        {
            var captured = owner();
            bool Current() => !_disposed && owner() == captured;
            if (_disposed || ownStore is null || captured.Context is not { IsComplete: true } account || captured.Generation != generation) return;
            at = at.ToUniversalTime();
            var award = new OwnAchievementCelebrationStore.PendingAward(key, at);
            var bestEffort = false;
            try
            {
                if (!ownStore.RecordEarned(account, award, lowerTiers ?? [], Current)) return;
            }
            catch (OperationCanceledException) { return; }
            catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { bestEffort = true; }
            Deliver(generation, id, rank, at, receipt: OwnAchievementCelebrationStore.Receipt(key), record: record,
                rarity: rarity, isOwn: true, bestEffort: bestEffort);
        }
    }

    internal void DrainOwn(long generation)
    {
        lock (_gate)
        {
            var captured = owner();
            if (_disposed || _sink is null || ownStore is null || captured.Generation != generation ||
                captured.Context is not { IsComplete: true } account) return;
            try
            {
                DeliverOwnBacklog(generation, ownStore.Read(account).Pending);
                _drainTimer?.Dispose(); _drainTimer = null; _drainAttempt = 0;
            }
            // A held or unreadable file must not wait for the next online read (R1 P1-2):
            // re-read locally with backoff until it succeeds or the account moves on.
            catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { ArmDrainRetry(generation); }
        }
    }

    private void ArmDrainRetry(long generation)
    {
        if (_disposed) return;
        if (_drainGeneration != generation) { _drainTimer?.Dispose(); _drainTimer = null; _drainAttempt = 0; _drainGeneration = generation; }
        if (_drainTimer is not null) return;
        var delay = TimeSpan.FromSeconds(Math.Min(300, 5 * Math.Pow(2, Math.Min(_drainAttempt, 6))));
        _drainAttempt++;
        _drainTimer = Schedule(delay, () =>
        {
            lock (_gate) { _drainTimer?.Dispose(); _drainTimer = null; }
            DrainOwn(generation);
        });
    }

    private IDisposable Schedule(TimeSpan delay, Action action) =>
        schedule?.Invoke(delay, action) ?? new Timer(_ => action(), null, delay, Timeout.InfiniteTimeSpan);

    internal void ObserveConfirmed(BridgeAccountContext account, AchievementSnapshot snapshot, Func<bool> current)
    {
        lock (_gate)
        {
            var captured = owner();
            bool Current() => !_disposed && current() && owner() == captured;
            if (ownStore is null || account != captured.Context || !Current()) return;
            try { DeliverOwnBacklog(captured.Generation, ownStore.ObserveConfirmed(account, snapshot, Current)); }
            catch (OperationCanceledException) { }
            catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { }
        }
    }

    private void DeliverOwnBacklog(long generation, IEnumerable<OwnAchievementCelebrationStore.PendingAward> pending)
    {
        if (_sink is null) return;
        foreach (var award in pending.OrderBy(p => p.EarnedAt).ThenBy(p => p.Key, StringComparer.Ordinal))
        {
            var receipt = OwnAchievementCelebrationStore.Receipt(award.Key);
            if (_queued.Contains((generation, receipt)) || AcknowledgementPending(receipt) ||
                OwnAchievementCelebrationStore.Card(award.Key) is not { } card) continue;
            var (record, rarity) = ownDetails?.Invoke(generation, card.Id, card.Rank, award.EarnedAt) ?? default;
            Deliver(generation, card.Id, card.Rank, award.EarnedAt, receipt: receipt, record: record,
                rarity: rarity, isOwn: true, backlog: true);
        }
    }

    private void Deliver(long generation, string id, int rank, DateTimeOffset at, string? name = null, string? image = null, string? receipt = null,
        ContractRecordLines? record = null, IReadOnlyList<string>? summary = null, (string? Tier, int? BasisPoints) rarity = default,
        bool isOwn = false, bool backlog = false, bool bestEffort = false, string? scmType = null)
    {
        lock (_gate)
        {
            var captured = owner();
            if (_disposed || captured.Context is not { IsComplete: true } || captured.Generation != generation ||
                at.Offset != TimeSpan.Zero || !new AchievementCelebration(id, at, generation, () => true, rank, name, image) { SummaryCount = summary?.Count ?? 0 }.CanPresent ||
                (ScmAchievementPresentation.ValidId(id) || id == ScmAchievementPresentation.SummaryId || id == FirstEntryAchievementPolicy.Id || JourneyAchievementPolicy.IsAward(id) || CollectionAchievementPolicy.IsAward(id) || ContractAchievementPolicy.IsAward(id) ? rank != 0 : rank is < 1 or > 5) ||
                _receipts.Contains((generation, id, rank, at)) ||
                (summary ?? (receipt is null ? [] : [receipt])).Any(r => _queued.Contains((generation, r)))) return;
            bool Current() => !_disposed && owner() == captured;
            var notice = new AchievementCelebration(id, at, generation, Current, rank, name, image, receipt)
            {
                ContractRecord = record, SummaryCount = summary?.Count ?? 0, ReadReminders = _reminders,
                RarityTier = rarity.Tier, RarityBasisPoints = rarity.BasisPoints, Backlog = backlog, ScmType = scmType
            };
            IAchievementCelebrationReceiptStore? store = isOwn ? ownStore : scmStore;
            if (receipt is not null && store is not null)
            {
                IReadOnlyList<string> receipts = summary ?? [receipt];
                var account = captured.Context;
                notice = notice with {
                    Acceptance = new(() => isOwn
                        ? OwnAdmissible(store, account, receipts, Current, bestEffort)
                        : Admissible(store, account, receipts, Current)),
                    Presented = isOwn
                        ? () => MarkOwnPresented(store, account, receipts)
                        : () => _ = Task.Run(() => Acknowledge(store, account, receipts)) };
            }
            if (_sink is not { } sink)
            {
                // An SCM card stays in the durable Pending store and is drained again
                // once the sink exists; caching it here would bypass member reservation.
                if (!isOwn && receipt is not null) throw new InvalidOperationException("Celebration sink is not configured.");
                return;
            }
            // Consume disabled deliveries before the sink can count them toward global quiet.
            // Keep the same receipt reservation and acknowledgement paths as a completed card.
            try
            {
                if (notice.Reminders.Card) sink.Submit(notice);
                else if (Current() && notice.TryAcceptReceipt()) notice.MarkSuppressed();
            }
            catch (InvalidOperationException) when (isOwn) { return; }
            if (summary is null) _receipts.Add((generation, id, rank, at));
            foreach (var queued in summary ?? (receipt is null ? [] : [receipt])) _queued.Add((generation, queued));
        }
    }
    // Runs inside this class's lock (the receiver admits synchronously), so it
    // waits only briefly (R1 P2). If an acknowledgement still holds the account
    // file, admit: showing a card twice is better than losing it.
    private static bool OwnAdmissible(IAchievementCelebrationReceiptStore store, BridgeAccountContext account,
        IReadOnlyList<string> receipts, Func<bool> current, bool bestEffort)
    {
        if (!current()) return false;
        if (bestEffort) return true;
        try { return store.CanAdmit(account, receipts, current); }
        catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { return current(); }
    }
    private void MarkOwnPresented(IAchievementCelebrationReceiptStore store, BridgeAccountContext account, IReadOnlyList<string> receipts)
    {
        // Commit completed dwell before the receiver can exit or switch accounts.
        try { store.MarkPresented(account, receipts, () => true); return; }
        catch (IOException) { }
        catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { return; }
        lock (_ackGate) { _ownAcks.Add((account, receipts)); ArmAcknowledgementRetry(); }
    }

    private bool AcknowledgementPending(string receipt)
    {
        var account = owner().Context;
        lock (_ackGate) return _ownAcks.Any(a => a.Account == account && a.Receipts.Contains(receipt, StringComparer.Ordinal));
    }

    // Caller holds _ackGate.
    private void ArmAcknowledgementRetry()
    {
        if (_disposed || _ackTimer is not null || _ownAcks.Count == 0) return;
        var delay = TimeSpan.FromMilliseconds(Math.Min(30000, 500 * Math.Pow(2, Math.Min(_ackAttempt, 6))));
        _ackAttempt++;
        _ackTimer = Schedule(delay, RetryAcknowledgements);
    }

    private void RetryAcknowledgements()
    {
        lock (_ackGate)
        {
            _ackTimer?.Dispose(); _ackTimer = null;
            if (TryWriteAcknowledgements()) _ackAttempt = 0;
            else ArmAcknowledgementRetry();
        }
    }

    // Caller holds _ackGate. True when nothing is left to write.
    private bool TryWriteAcknowledgements()
    {
        if (ownStore is null) { _ownAcks.Clear(); return true; }
        for (var i = _ownAcks.Count - 1; i >= 0; i--)
        {
            var (account, receipts) = _ownAcks[i];
            try { ((IAchievementCelebrationReceiptStore)ownStore).MarkPresented(account, receipts, () => true); _ownAcks.RemoveAt(i); }
            catch (IOException) { }
            // Unreadable or denied: the card may be shown again, which beats losing it.
            catch (Exception error) when (OwnAchievementCelebrationStore.IsStorageError(error)) { _ownAcks.RemoveAt(i); }
        }
        return _ownAcks.Count == 0;
    }

    // Normal shutdown waits briefly for completed dwells that are still unwritten.
    private void FlushAcknowledgements(TimeSpan budget)
    {
        var deadline = DateTime.UtcNow + budget;
        lock (_ackGate)
        {
            _ackTimer?.Dispose(); _ackTimer = null;
            while (!TryWriteAcknowledgements() && DateTime.UtcNow < deadline) Thread.Sleep(50);
        }
    }
    private static bool Admissible(IAchievementCelebrationReceiptStore store, BridgeAccountContext account, IReadOnlyList<string> receipts, Func<bool> current)
    {
        try { return store.CanAdmit(account, receipts, current); }
        catch (IOException error) when (ScmAchievementUnlockStore.IsSharingViolation(error)) { return true; }
    }
    private static void Acknowledge(IAchievementCelebrationReceiptStore store, BridgeAccountContext account, IReadOnlyList<string> receipts)
    {
        for (var attempt = 0; attempt < 40; attempt++)
        {
            try { store.MarkPresented(account, receipts, () => true); return; }
            catch (IOException) { Thread.Sleep(50); }
            catch (Exception error) when (error is UnauthorizedAccessException or InvalidDataException or System.Text.Json.JsonException) { return; }
        }
    }
    internal void Invalidate(long generation)
    {
        lock (_gate)
        {
            _receipts.Clear(); _queued.Clear(); _sink?.Clear();
            DrainOwn(generation);
        }
    }
    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true; _receipts.Clear(); _queued.Clear(); _sink?.Clear(); _sink = null;
            _drainTimer?.Dispose(); _drainTimer = null;
        }
        FlushAcknowledgements(ShutdownAcknowledgementBudget);
    }
}

namespace StarBridge.HostRuntime.Achievements;

using StarBridge.HostRuntime.Notifications;
using StarBridge.HostRuntime.Overlay;
using StarBridge.NativeBridge;

/// <summary>
/// Hands each new top-100 place to exactly one surface: the overlay while the game runs, the client's own
/// banner otherwise. A place that arrives while the game is in the background, or the menu overlay is open,
/// waits here (memory only). Nothing runs while nothing waits.
/// </summary>
internal sealed class LeaderboardPlaceDelivery(
    Func<(BridgeAccountContext? Context, long Generation)> owner, Func<bool> gameRunning,
    Action<long, LeaderboardPlaceNotice> publishToClient, TimeProvider? time = null,
    Func<TimeSpan, CancellationToken, Task>? delay = null) : IDisposable
{
    internal const string ClientEvent = "achievements.leaderboardPlace";
    internal const int MaximumWaiting = 5;
    internal static readonly TimeSpan MaximumWait = TimeSpan.FromMinutes(10), RetryInterval = TimeSpan.FromSeconds(1);

    private sealed record Item(Guid Id, long Generation, LeaderboardPlaceNotice Notice, DateTimeOffset SubmittedAt);

    // One account's waiting places. An account change retires the whole session.
    private sealed class Session
    {
        internal readonly CancellationTokenSource Lifetime = new();
        internal readonly List<Item> Waiting = [];
        internal bool Pumping;
    }

    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly object _gate = new();
    private Session _session = new();
    private ILeaderboardPlaceSink? _sink;
    private GlobalQuietRuntime? _quiet;
    private Func<AchievementReminderSettings>? _reminders;
    private bool _disposed;

    internal static object Payload(LeaderboardPlaceNotice notice) => new
    {
        schemaVersion = 1, boardId = notice.BoardId, place = notice.Place,
        bestMs = notice.BestMs, achievedOn = notice.AchievedOn
    };

    internal void Configure(ILeaderboardPlaceSink? sink, GlobalQuietRuntime? quiet, Func<AchievementReminderSettings>? reminders)
    {
        lock (_gate) { _sink = sink; _quiet = quiet; _reminders = reminders; }
    }

    internal void Submit(long generation, LeaderboardPlaceNotice notice)
    {
        // Never asked for under the gate: an account change may arrive here holding the account's own lock. A place
        // that slips past it is dropped by the pump's own check.
        if (!IsOwner(generation)) return;
        var quiet = Volatile.Read(ref _quiet);
        // The achievement card's rule: held back by its switch or by do not disturb, it is not shown later either.
        if (!CardsEnabled || quiet is not null && quiet.Admit(QuietKind.Achievement) != QuietAdmission.Allow) return;
        lock (_gate)
        {
            if (_disposed) return;
            var session = _session;
            // The first one may be on its way to the overlay already; the oldest behind it makes room.
            if (session.Waiting.Count >= MaximumWaiting) session.Waiting.RemoveAt(1);
            session.Waiting.Add(new(Guid.NewGuid(), generation, notice, _time.GetUtcNow()));
            if (session.Pumping) return;
            session.Pumping = true;
            _ = Task.Run(() => PumpAsync(session));
        }
    }

    /// <summary>Account switch or sign-out: everything waiting or shown goes at once.</summary>
    internal void Invalidate(long _) => Retire(dispose: false);

    public void Dispose() => Retire(dispose: true);

    private void Retire(bool dispose)
    {
        Session retired;
        ILeaderboardPlaceSink? sink;
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = dispose;
            retired = _session;
            _session = new();
            retired.Waiting.Clear();
            sink = _sink;
        }
        retired.Lifetime.Cancel();
        try { sink?.Clear(); } catch { /* A closing overlay has nothing left to clear. */ }
    }

    private bool CardsEnabled => Volatile.Read(ref _reminders)?.Invoke().Card ?? true;
    private bool IsOwner(long generation) => owner() is { Context.IsComplete: true } active && active.Generation == generation;

    private async Task PumpAsync(Session session)
    {
        var token = session.Lifetime.Token;
        while (true)
        {
            Item item;
            lock (_gate)
            {
                if (token.IsCancellationRequested || session.Waiting.Count == 0) { session.Pumping = false; return; }
                item = session.Waiting[0];
            }
            bool finished;
            try { finished = await TryDeliverAsync(item, token).ConfigureAwait(false); }
            catch { finished = false; } // The next try decides; the wait limit still ends it.
            if (finished)
            {
                lock (_gate) session.Waiting.Remove(item);
                continue;
            }
            try { await (delay?.Invoke(RetryInterval, token) ?? Task.Delay(RetryInterval, _time, token)).ConfigureAwait(false); }
            catch (OperationCanceledException) { }
        }
    }

    // True when the place has been handed over or dropped for good.
    private async ValueTask<bool> TryDeliverAsync(Item item, CancellationToken token)
    {
        bool Current() => !token.IsCancellationRequested && IsOwner(item.Generation);
        ILeaderboardPlaceSink? sink;
        GlobalQuietRuntime? quiet;
        lock (_gate) { sink = _sink; quiet = _quiet; }
        if (!Current() || _time.GetUtcNow() - item.SubmittedAt > MaximumWait || !CardsEnabled ||
            quiet is not null && quiet.Peek(QuietKind.Achievement) != QuietAdmission.Allow) return true;
        if (!gameRunning())
        {
            // Handed over once: a failed client delivery is never tried again.
            if (Current()) try { publishToClient(item.Generation, item.Notice); } catch { }
            return true;
        }
        return sink is not null && await sink.TryPresentAsync(
            new(item.Id, item.Notice.Track, item.Notice.Place, item.Notice.BestMs, Current), token).ConfigureAwait(false);
    }
}

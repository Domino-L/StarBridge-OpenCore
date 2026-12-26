using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

// Reports this client's own main fleet status to HK (r54). Evaluation is
// serialized: PUT when sharing starts or the visible report changes, then on
// the server's cadence. Withdrawal never waits for evaluation: it closes PUT
// admission at once and sends DELETE at once.
//
// Ordering is the server's (contract rev3): every PUT and DELETE carries a
// per-account seq and HK ignores anything older than its tombstone or entry.
// Each PUT takes its seq inside the admission lock right before it is sent;
// a withdrawal bumps the admission epoch and takes the DELETE seq in that same
// lock, so the DELETE seq is larger than the seq of every PUT already sent and
// smaller than any PUT admitted afterwards. A PUT that HK commits late is
// therefore refused (409) whatever the network does. A PUT that was still on
// the wire gets one follow-up DELETE with the same seq once it ends (claimed
// once per attempt; idempotent on HK).
internal sealed class OfficialFleetConnectedReporter : IDisposable
{
    internal static readonly TimeSpan LocalRecheck = TimeSpan.FromSeconds(5);
    // HK answers 429 above 6 PUT per 60 s. Visible changes are coalesced to at
    // most one PUT per 10 s; a withdrawal is never delayed.
    internal static readonly TimeSpan MinimumReportSpacing = TimeSpan.FromSeconds(10);
    internal static readonly TimeSpan WithdrawBudget = TimeSpan.FromSeconds(3);

    private sealed class PutAttempt(BridgeAccountContext owner, CancellationTokenSource cancel)
    {
        internal readonly BridgeAccountContext Owner = owner;
        internal readonly CancellationTokenSource Cancel = cancel;
        internal readonly TaskCompletionSource Done = new(TaskCreationOptions.RunContinuationsAsynchronously);
        // Guarded by _sync.
        internal bool Sent;
        internal long Seq;
        internal bool FollowUpClaimed;
    }

    // Per account (R2): one account's withdrawal never targets another's entry.
    private sealed class Entry
    {
        internal bool MayHaveEntry;
        internal string? Source;
    }

    private readonly record struct Withdrawal(BridgeAccountContext Owner, long Seq);

    private readonly Func<bool> _enabled;
    private readonly Func<OfficialFleetConnectedIntent?> _desired;
    private readonly Func<OfficialFleetConnectedTarget?>? _currentScope;
    private readonly Func<BridgeAccountContext, long> _nextSeq;
    private readonly IOfficialFleetConnectedTransport _transport;
    private readonly TimeProvider _clock;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly object _sync = new();
    private readonly CancellationTokenSource _lifetime = new();
    private readonly Task? _loop;
    private TaskCompletionSource _wake = new(TaskCreationOptions.RunContinuationsAsynchronously);
    // Guarded by _sync.
    private long _epoch;
    private readonly Dictionary<BridgeAccountContext, Entry> _entries = new();
    private PutAttempt? _put;
    private OfficialFleetConnectedTarget? _held;
    // Evaluation state (under _gate).
    private OfficialFleetConnectedTarget? _session;
    private OfficialFleetConnectedReport? _sentReport;
    private string? _refusedKey;
    // 403 (not a member / OFFICIAL_FLEET_CHOICE_STALE), per account: stopped
    // until that account saves another choice; switching accounts keeps it.
    private readonly Dictionary<BridgeAccountContext, string?> _staleChoices = new();
    // 404 (HK has no r54 yet): quiet. No periodic retry; one more try only when
    // the account/session, the saved choice or the open/closed state changes.
    private bool _unsupported;
    private string? _unsupportedChoice;
    private bool _unsupportedSawClose;
    private bool _unsupportedRecorded;
    private int _failures;
    private DateTimeOffset _nextReport, _retryAt, _lastAccepted;
    private int _suspensions;
    private volatile bool _urgent;       // A field/audience change: PUT now, past the spacing.
    private volatile bool _disposed;

    internal OfficialFleetConnectedReporter(Func<bool> enabled, Func<OfficialFleetConnectedIntent?> desired,
        IOfficialFleetConnectedTransport transport, TimeProvider? clock = null, bool start = true,
        Func<OfficialFleetConnectedTarget?>? currentScope = null, Func<BridgeAccountContext, long>? nextSeq = null)
    {
        _enabled = enabled; _desired = desired; _transport = transport; _clock = clock ?? TimeProvider.System;
        _currentScope = currentScope;
        _nextSeq = nextSeq ?? new OfficialFleetConnectedSeq(null, _clock).Next;
        if (start) _loop = Task.Run(RunAsync);
    }

    // Fixed text only: stage codes and HTTP status, never an id, name or fleet.
    internal Action<string>? Diagnostic { get; init; }
    internal bool Unsupported => _unsupported;
    internal bool Reporting { get { lock (_sync) return _entries.Values.Any(e => e.MayHaveEntry); } }

    internal void Wake() => _wake.TrySetResult();

    // A privacy-reducing operation is in progress (sharing stop, settings save,
    // switch to invisible/offline): no PUT is admitted until it ends, and any
    // entry is withdrawn now. Ending it re-samples the conditions at once.
    internal IDisposable Suspend()
    {
        Interlocked.Increment(ref _suspensions);
        _ = WithdrawNowAsync();
        return new Suspension(this);
    }

    private sealed class Suspension(OfficialFleetConnectedReporter owner) : IDisposable
    {
        private int _ended;
        public void Dispose()
        {
            if (Interlocked.Exchange(ref _ended, 1) != 0) return;
            Interlocked.Decrement(ref owner._suspensions);
            _ = owner.RevalidateAsync();
        }
    }

    // A privacy input changed: sample now. Closed conditions withdraw at once;
    // another fleet or session is withdrawn before it is reported. A changed
    // field set or audience under still-open conditions is not withdrawn: the
    // PUT replaces the whole entry, so it is sent at once, past the 10 s spacing.
    internal Task RevalidateAsync() => Task.Run(async () =>
    {
        var want = Desired();
        if (want is null) { await WithdrawNowAsync().ConfigureAwait(false); return; }
        var sent = Volatile.Read(ref _sentReport);
        if (sent is not null && (Target(want) != _session || want.Report.SourceRef != sent.SourceRef))
            await WithdrawNowAsync().ConfigureAwait(false);
        else if (sent is not null && (!want.Report.Fields.SequenceEqual(sent.Fields) || want.Report.MaximumRankValue != sent.MaximumRankValue))
            _urgent = true;
        Wake();
    });

    // Sign-out, account switch, generation change, observed invisible/offline,
    // sharing off and shutdown. The admission close, the DELETE seqs and the
    // start of every DELETE happen before this returns its task. hold: an exit
    // path keeps this account session withdrawn until its owner or generation changes.
    // observed: a look at his visibility ended up here. This reporter looks itself, so with nothing to
    // withdraw it is not woken by that, or it would go round without an end while he is hidden.
    internal Task WithdrawNowAsync(bool hold = false, bool observed = false)
    {
        var heldTarget = hold ? SafeScope() ?? Target(RawDesired()) ?? _session : null;
        List<Withdrawal> withdrawals; PutAttempt? put; PutAttempt? followUp = null;
        lock (_sync)
        {
            _epoch++;
            if (heldTarget is not null) _held = heldTarget;
            put = _put;
            withdrawals = ClaimLocked(_ => true);
            // One follow-up per attempt, whoever claims it first.
            if (put is { Sent: true, FollowUpClaimed: false } && !put.Done.Task.IsCompleted &&
                withdrawals.Any(w => w.Owner == put.Owner))
            { put.FollowUpClaimed = true; followUp = put; }
        }
        try { put?.Cancel.Cancel(); } catch (ObjectDisposedException) { }
        // Nothing counts as reported any more: the next positive state PUTs at once.
        Volatile.Write(ref _sentReport, null);
        if (withdrawals.Count == 0) { if (!observed) Wake(); return Task.CompletedTask; }
        return SendWithdrawalsAsync(withdrawals, followUp);
    }

    // Under _sync: every selected account that may have an entry (a sent PUT
    // marks it before leaving) is claimed once and gets its DELETE seq now,
    // after every seq its sent PUTs took. A claimed account is not claimed again.
    private List<Withdrawal> ClaimLocked(Func<BridgeAccountContext, bool> select)
    {
        var owners = _entries.Where(e => e.Value.MayHaveEntry && select(e.Key)).Select(e => e.Key).ToList();
        var claimed = new List<Withdrawal>();
        foreach (var owner in owners)
        {
            if (_entries.TryGetValue(owner, out var entry)) { entry.MayHaveEntry = false; entry.Source = null; }
            claimed.Add(new(owner, _nextSeq(owner)));
        }
        return claimed;
    }

    private async Task SendWithdrawalsAsync(List<Withdrawal> withdrawals, PutAttempt? followUp)
    {
        try
        {
            foreach (var withdrawal in withdrawals) await SendWithdrawAsync(withdrawal).ConfigureAwait(false);
            if (followUp is null) return;
            try { await followUp.Done.Task.WaitAsync(WithdrawBudget).ConfigureAwait(false); } catch (TimeoutException) { }
            // Same seq: HK already refuses that PUT by seq; this only repeats an idempotent DELETE.
            await SendWithdrawAsync(withdrawals.First(w => w.Owner == followUp.Owner)).ConfigureAwait(false);
        }
        finally { Wake(); }
    }

    private async Task SendWithdrawAsync(Withdrawal withdrawal)
    {
        // Not tied to the lifetime token: shutdown still withdraws, within a bound.
        using var budget = new CancellationTokenSource(WithdrawBudget);
        try { await _transport.WithdrawAsync(withdrawal.Owner, withdrawal.Seq, budget.Token).ConfigureAwait(false); }
        catch (Exception error) { Record("code=withdraw-failed type=" + error.GetType().Name); }
    }

    // Evaluation-owned withdrawal of selected accounts (no PUT of ours is in flight here).
    private async Task WithdrawEntriesAsync(Func<BridgeAccountContext, bool> select)
    {
        Volatile.Write(ref _sentReport, null); _nextReport = default;
        List<Withdrawal> withdrawals;
        lock (_sync) withdrawals = ClaimLocked(select);
        foreach (var withdrawal in withdrawals) await SendWithdrawAsync(withdrawal).ConfigureAwait(false);
    }

    private OfficialFleetConnectedTarget? SafeScope()
    {
        try { return _currentScope?.Invoke(); } catch { return null; }
    }

    private OfficialFleetConnectedIntent? RawDesired()
    {
        try { return _enabled() ? _desired() : null; } catch { return null; }
    }

    private static OfficialFleetConnectedTarget? Target(OfficialFleetConnectedIntent? intent) =>
        intent is null ? null : new(intent.Owner, intent.Generation);

    private OfficialFleetConnectedIntent? Desired()
    {
        if (_disposed || Volatile.Read(ref _suspensions) > 0) return null;
        // An unreadable condition never authorizes a report.
        var want = RawDesired();
        if (want is null) return null;
        lock (_sync) if (_held is { } held && held == Target(want)) return null;
        return want;
    }

    internal async Task<TimeSpan> EvaluateAsync(CancellationToken token = default)
    {
        await _gate.WaitAsync(token).ConfigureAwait(false);
        try { return await EvaluateLockedAsync(token).ConfigureAwait(false); }
        finally { _gate.Release(); }
    }

    private async Task<TimeSpan> EvaluateLockedAsync(CancellationToken token)
    {
        var want = Desired();
        if (want is null)
        {
            await WithdrawEntriesAsync(_ => true).ConfigureAwait(false);
            _refusedKey = null; // The next positive state is a change of conditions.
            if (_unsupported) _unsupportedSawClose = true;
            return LocalRecheck;
        }
        var target = new OfficialFleetConnectedTarget(want.Owner, want.Generation);
        if (_session != target)
        {
            // A new account or session generation starts over; old entries go first,
            // each with its own account's seq and credentials.
            await WithdrawEntriesAsync(_ => true).ConfigureAwait(false);
            _session = target; _unsupported = false; _refusedKey = null; _failures = 0;
            _retryAt = default; _nextReport = default; _lastAccepted = default;
        }
        if (_unsupported)
        {
            if (!_unsupportedSawClose && want.ChoiceRef == _unsupportedChoice) return LocalRecheck;
            _unsupported = false; _unsupportedSawClose = false; // Conditions changed: try once more.
        }
        if (_staleChoices.TryGetValue(want.Owner, out var stale))
        {
            if (stale == want.ChoiceRef) return LocalRecheck;
            _staleChoices.Remove(want.Owner); // A newly saved choice.
        }
        var key = want.Report.Key;
        if (_refusedKey == key) return LocalRecheck;
        _refusedKey = null;
        var now = _clock.GetUtcNow();
        if (now < _retryAt) return Shorter(_retryAt - now);
        if (Volatile.Read(ref _sentReport)?.Key == key && now < _nextReport) return Shorter(_nextReport - now);
        bool reporting, fleetMoved;
        lock (_sync)
        {
            var entry = _entries.GetValueOrDefault(want.Owner);
            reporting = entry?.MayHaveEntry == true;
            fleetMoved = reporting && entry!.Source is not null && entry.Source != want.Report.SourceRef;
        }
        if (fleetMoved)
        {
            // Another main fleet: the old entry goes first.
            await WithdrawEntriesAsync(owner => owner == want.Owner).ConfigureAwait(false);
            reporting = false;
        }
        // Spacing counts from the last accepted PUT; a refusal or Retry-After has its own wait.
        if (!_urgent && reporting && _lastAccepted != default && now < _lastAccepted + MinimumReportSpacing)
            return Shorter(_lastAccepted + MinimumReportSpacing - now);
        _urgent = false;
        var attempt = new PutAttempt(want.Owner, CancellationTokenSource.CreateLinkedTokenSource(token, _lifetime.Token));
        long epoch;
        lock (_sync) { epoch = _epoch; _put = attempt; }
        // Called by the transport right before each actual send, including the
        // one after an OAuth refresh or 401 retry: conditions, account and
        // generation are sampled again, a withdrawal since sampling wins, and
        // each send gets a fresh seq (never replayed, not after a timeout either).
        long? Admit()
        {
            if (_disposed) return null;
            var current = Desired();
            if (current is null || current.Owner != want.Owner || current.Generation != want.Generation || current.Report.Key != key)
                return null;
            lock (_sync)
            {
                if (epoch != _epoch) return null;
                var seq = _nextSeq(want.Owner);
                attempt.Sent = true; attempt.Seq = seq;
                if (!_entries.TryGetValue(want.Owner, out var entry)) _entries[want.Owner] = entry = new();
                entry.MayHaveEntry = true; entry.Source = want.Report.SourceRef;
                return seq;
            }
        }
        OfficialFleetConnectedResult result;
        try { result = await _transport.ReportAsync(target, want.Report, Admit, attempt.Cancel.Token).ConfigureAwait(false); }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (Exception error) { result = new(OfficialFleetConnectedStatus.Failed); Record("code=report-failed type=" + error.GetType().Name); }
        finally
        {
            lock (_sync) if (ReferenceEquals(_put, attempt)) _put = null;
            attempt.Done.TrySetResult();
            attempt.Cancel.Dispose();
        }
        // A 403 stops this account's choice even if a withdrawal raced it (R2).
        if (result is { Status: OfficialFleetConnectedStatus.Refused, HttpStatus: 403 }) _staleChoices[want.Owner] = want.ChoiceRef;
        lock (_sync) if (epoch != _epoch) return TimeSpan.Zero; // The withdrawal owns the follow-up DELETE.
        now = _clock.GetUtcNow();
        switch (result.Status)
        {
            case OfficialFleetConnectedStatus.NotSent:
                return TimeSpan.Zero; // Conditions moved just before sending: evaluate again now.
            case OfficialFleetConnectedStatus.Superseded:
                // 409: HK holds a newer seq (a withdrawal or another computer).
                // Nothing to do; never retried. The next change or cadence sends a newer seq.
                Volatile.Write(ref _sentReport, want.Report);
                _nextReport = now + OfficialFleetConnectedContract.ReportInterval;
                return LocalRecheck;
            case OfficialFleetConnectedStatus.Accepted:
                _failures = 0; _retryAt = default; _lastAccepted = now;
                Volatile.Write(ref _sentReport, want.Report);
                _nextReport = now + TimeSpan.FromSeconds(Math.Clamp(result.NextReportSeconds, 15, 120));
                // Conditions may have closed while the PUT was in flight.
                var after = Desired();
                if (after is null || after.Owner != want.Owner || after.Generation != want.Generation)
                {
                    await WithdrawEntriesAsync(_ => true).ConfigureAwait(false);
                    return TimeSpan.Zero;
                }
                return Shorter(_nextReport - now);
            case OfficialFleetConnectedStatus.Refused:
                // HK removes the entry on 403; after 400 an older entry may remain,
                // so withdraw it either way. 403 (also OFFICIAL_FLEET_CHOICE_STALE)
                // waits for a newly saved choice; 400 for any change of the report.
                Record("code=report-refused status=" + result.HttpStatus);
                await WithdrawEntriesAsync(owner => owner == want.Owner).ConfigureAwait(false);
                if (result.HttpStatus != 403) _refusedKey = key;
                return LocalRecheck;
            case OfficialFleetConnectedStatus.Unsupported:
                // Quiet: no error, at most one diagnostic, no periodic retry.
                if (!_unsupportedRecorded) { _unsupportedRecorded = true; Record("code=report-unsupported status=404"); }
                _unsupported = true; _unsupportedChoice = want.ChoiceRef; _unsupportedSawClose = false;
                Volatile.Write(ref _sentReport, null);
                lock (_sync) if (_entries.TryGetValue(want.Owner, out var gone)) { gone.MayHaveEntry = false; gone.Source = null; }
                return LocalRecheck;
            case OfficialFleetConnectedStatus.RetryLater:
                Record("code=report-retry-later status=" + result.HttpStatus);
                var delay = result.RetryAfter is { } retry && retry > TimeSpan.Zero ? retry : TimeSpan.FromSeconds(5);
                if (delay > TimeSpan.FromMinutes(5)) delay = TimeSpan.FromMinutes(5);
                _retryAt = now + delay;
                return Shorter(delay);
            default:
                // Includes a PUT timeout: the next attempt re-samples and takes a new seq.
                _failures = Math.Min(_failures + 1, 8);
                var backoff = TimeSpan.FromSeconds(Math.Min(60, 5 * (1 << (_failures - 1))));
                _retryAt = now + backoff;
                if (result.HttpStatus != 0) Record("code=report-failed status=" + result.HttpStatus);
                return Shorter(backoff);
        }
    }

    private static TimeSpan Shorter(TimeSpan value) =>
        value < TimeSpan.Zero ? TimeSpan.Zero : value < LocalRecheck ? value : LocalRecheck;

    private void Record(string value)
    {
        try { Diagnostic?.Invoke(value); } catch { /* Diagnostics never affect reporting. */ }
    }

    private async Task RunAsync()
    {
        while (!_lifetime.IsCancellationRequested)
        {
            TimeSpan delay;
            try { delay = await EvaluateAsync(_lifetime.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { return; }
            catch { delay = LocalRecheck; }
            var wake = Volatile.Read(ref _wake);
            if (delay > TimeSpan.Zero && !wake.Task.IsCompleted)
            {
                try { await Task.WhenAny(wake.Task, Task.Delay(delay, _clock, _lifetime.Token)).ConfigureAwait(false); }
                catch (OperationCanceledException) { return; }
            }
            if (wake.Task.IsCompleted) Interlocked.CompareExchange(ref _wake,
                new(TaskCreationOptions.RunContinuationsAsynchronously), wake);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        // Closes admission and cancels a PUT in flight before the lifetime ends;
        // the graceful path is the bounded exit withdrawal at shutdown.
        var withdrawal = WithdrawNowAsync();
        _lifetime.Cancel();
        _ = withdrawal.ContinueWith(_ => { }, TaskScheduler.Default);
    }
}

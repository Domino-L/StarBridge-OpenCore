using System.Text.Json;
using System.Security.Cryptography;
using System.Text;
using StarBridge.Core.Identity;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogRuntime : IDisposable, IAsyncDisposable
{
    private readonly object _sync = new();
    private readonly GameLogSettingsStore _store;
    private readonly Func<(BridgeAccountContext? Context, long Generation)> _current;
    private readonly Func<string?> _verifiedHandle;
    private readonly Func<bool> _recordingAllowed;
    private readonly Func<GameplayContinuity>? _continuity;
    private readonly Func<(BridgeAccountContext? Context, long Generation)>? _authentication;
    private OwnerOutage? _ownerOutage;
    private long _lastOutageIdentityLine = -1;
    private bool _identityMismatchDuringOutage;
    private long _identityRejectionVersion;
    internal long IdentityRejectionVersion => Interlocked.Read(ref _identityRejectionVersion);
    private readonly GameLogIdentityReader _transientIdentityReader = new();
    private readonly Func<GameProcessSession> _probe;
    private readonly TimeProvider _time;
    private readonly GameLogSessionTracker _session;
    private readonly Support.GameLogJournalBatch? _journal;
    private readonly GameLogIdentityReader _reader;
    private readonly GameLogIdentityReader _recentReader = new();
    private readonly GameLogLocator _locator;
    private readonly Lifecycle.AsyncWorkRetirement _accountWork = new();
    private readonly Lifecycle.AsyncWorkRetirement _samplingWork = new();
    private bool AccountSlotBlocked => _samplingWork.IsClosed || _accountWork.IsClosed || _localSlot?.BlocksAccountSlot == true;
    private Onboarding.LocalGameLogRuntime? _localSlot;
    private bool _usingLocalSlot;
    // Internal composition seam, not a Bridge command or mode acknowledgement.
    // There is still only this runtime's one timer and one selected live reader.
    internal void AttachLocalSlot(Onboarding.LocalGameLogRuntime slot)
    {
        ArgumentNullException.ThrowIfNull(slot);
        lock (_sync)
        {
            lock (_samplingStopGate)
            {
                if (_disposed || _samplingStop is not null || _samplingWork.IsClosed ||
                    _localSlot is not null && !ReferenceEquals(_localSlot, slot))
                    throw new InvalidOperationException("The game log sampling slot is already owned.");
                _localSlot = slot;
            }
        }
    }
    private GameLogLocation _location = new("notFound");
    private DateTimeOffset? _lastDiscovery;
    private string? _processKey, _searchHint;
    private GameProcessSession? _lastProcess;
    // Live status expires from the last complete read. A partial read cannot renew it.
    internal static readonly TimeSpan PresenceHold = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan OwnerOutageGrace = TimeSpan.FromMinutes(2);
    private bool _checkingUnknownProcess;
    internal Action? BeforeCatchUpCheck { set => _reader.BeforeCatchUpCheck = value; }
    internal Action? BeforeTransientCatchUpCheck { set => _transientIdentityReader.BeforeCatchUpCheck = value; }
    private readonly Lifecycle.DeferredWorkTimer _timer;
    private (BridgeAccountContext? Context, long Generation) _owner;
    private GameLogSettingsStore.Lease? _lease;
    private GameLogSettings? _settings;
    private GameLogIdentityObservation _observation = new("notSelected");
    private DateTimeOffset _observedAt;
    private bool _disposed;
    private bool _stopped;
    private string? _error;
    private string _samplingStage = "resolve";
    private sealed record OwnerOutage(BridgeAccountContext Authentication, long Generation, DateTimeOffset Since,
        DateTimeOffset? RecoveredAt = null);
    private sealed record Published((BridgeAccountContext? Context, long Generation) Owner, string Handle,
        string Channel, DateTimeOffset At, OwnerOutage? Outage = null);
    private sealed record PublishedIdentityCheck(
        (BridgeAccountContext? Context, long Generation) Owner,
        LocalIdentityCheckState State, BridgeAccountContext? Authentication, DateTimeOffset ConfirmedAt, string? HandleHash);
    private sealed record PublishedSession(
        (BridgeAccountContext? Context, long Generation) Owner,
        GameLogSessionSnapshot Snapshot,
        DateTimeOffset At);
    private Published? _published;
    private Published? _recentPublished;
    private PublishedIdentityCheck? _publishedIdentityCheck;
    private PublishedSession? _publishedSession;
    internal event Action? PublicationChanged;
    internal event Action<Achievements.CrashEvidence>? FatalCollision;
    private string? _crashPilot;
    internal event Action<Achievements.EscapeEvidence>? NarrowEscape;
    private string? _escapeHandle;
    internal event Action<Achievements.CollectionEvidence>? CollectionPickup;
    private readonly HashSet<(string Handle, string? Gun)> _pickups = [];
    internal event Action<Achievements.CollectionItemEvidence>? ItemCollected;
    private readonly HashSet<(string Handle, string Item)> _harvested = [];
    internal event Action<Achievements.FirstDeathEvidence>? FirstDeath;
    private string? _firstDeathHandle;
    internal Achievements.LastDrinkDetector? LastDrinkDetector { get; init; }
    internal event Action<Achievements.LastDrinkEvidence>? LastDrink;
    private string? _lastDrinkHandle;
    private bool _lastDrinkPending;

    internal void NoteLastDrinkQualified()
    {
        lock (_sync)
        {
            if (!_disposed && _lastDrinkHandle is not null && LastDrinkDetector?.Qualified is not null)
                _lastDrinkPending = true;
        }
    }

    // Unlike a single log event, the drink must survive ordinary identified samples.
    private void ResetLastDrink()
    {
        _lastDrinkPending = false;
        _lastDrinkHandle = null;
        LastDrinkDetector?.Reset();
    }

    private void ClearAchievementEvidence()
    {
        _crashPilot = null;
        _escapeHandle = null;
        _pickups.Clear();
        _harvested.Clear();
        _firstDeathHandle = null;
        _cityArrivals.Clear();
    }
    internal event Action<Achievements.CityArrivalEvidence>? CityArrival;
    private readonly List<(string Handle, string City, string Evidence)> _cityArrivals = [];
    private sealed record PublicationState(Published? Identity, PublishedSession? Session, PublishedIdentityCheck? Check);
    private PublicationState _lastPublication = new(null, null, null);
    private void NotifyPublicationChanged()
    {
        var state = new PublicationState(_published is { } identity ? identity with { At = default, Outage = null } : null,
            _publishedSession is { } session ? session with { At = default } : null,
            _publishedIdentityCheck is { } check ? check with { ConfirmedAt = default } : null);
        if (state == _lastPublication) return;
        _lastPublication = state;
        // Consumers only schedule work; sampling never awaits remote publication.
        foreach (var handler in PublicationChanged?.GetInvocationList() ?? [])
            try { ((Action)handler)(); } catch { /* A wake must not invalidate log evidence. */ }
    }

    public GameLogRuntime(GameLogSettingsStore store,
        Func<(BridgeAccountContext? Context, long Generation)> current, Func<string?> verifiedHandle,
        Func<GameProcessSession>? probe = null, TimeProvider? time = null, bool startTimer = true,
        GameLogLocator? locator = null, Support.LocalGameEventJournal? journal = null,
        Func<bool>? recordingAllowed = null, Func<GameplayContinuity>? continuity = null,
        Func<(BridgeAccountContext? Context, long Generation)>? authentication = null)
    {
        _store = store; _current = current; _verifiedHandle = verifiedHandle;
        _continuity = continuity; _authentication = authentication;
        _recordingAllowed = recordingAllowed ?? (() => true);
        _probe = probe ?? SharedGameProcesses.PresenceSession; _time = time ?? TimeProvider.System;
        _locator = locator ?? new();
        _journal = journal is null ? null : new(journal, _time);
        _session = new(_journal) { ContractCollaboration = new(_time) };
        _session.FatalCollision += handle =>
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) _crashPilot = handle;
        };
        _session.NarrowEscape += handle =>
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) _escapeHandle = handle;
        };
        _session.Pickup += (handle, gun) =>
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) _pickups.Add((handle, gun));
        };
        _session.Harvested += (handle, item) =>
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) _harvested.Add((handle, item));
        };
        _session.DrinkInHand += (item, at) =>
        {
            var handle = _verifiedHandle();
            if (handle is null || !_session.MatchesLocalHandle(handle) || !AccountSlotCurrent()) return;
            if (_lastDrinkHandle is not null && !_lastDrinkHandle.Equals(handle, StringComparison.OrdinalIgnoreCase))
                ResetLastDrink();
            _lastDrinkHandle = handle;
            LastDrinkDetector?.Pickup(item, at);
        };
        _session.FirstDeath += handle =>
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) _firstDeathHandle = handle;
        };
        _session.CityArrived += AddCityArrival;
        _reader = new(_session, _journal);
        _reader.PresenceInvalidated += InvalidateLivePresence;
        _transientIdentityReader.PresenceInvalidated += InvalidateLivePresence;
        _reader.HandleObserved += ClearConflictingPresence;
        _transientIdentityReader.HandleObserved += ClearConflictingPresence;
        void ClearConflictingPresence(string handle)
        {
            if (Volatile.Read(ref _published) is { } published &&
                !published.Handle.Equals(handle, StringComparison.OrdinalIgnoreCase))
                InvalidateLivePresence("handle");
        }
        _reader.SourceReset += ClearAchievementEvidence;
        _reader.SourceReset += ResetLastDrink;
        _reader.SourceReset += _blueprints.Clear;
        _reader.SourceReset += () => DiscardContractEvents("source_reset");
        _reader.ContractReadInterrupted += ContractReadInterrupted;
        _session.ContractFault += ContractReadFault;
        _session.ContractReadingBlocked = () => _contractReadFaulted;
        _session.ContractLineSkipped = QuarantineContractLine;
        _reader.ContractSourceEnded += CompleteContractSource;
        _timer = new(_time, () => { Sample(); return Task.CompletedTask; },
            TimeSpan.FromMilliseconds(500), TimeSpan.FromMilliseconds(500));
        if (startTimer) _timer.Start();
    }
    private readonly List<(string Handle, BlueprintReceipt Receipt)> _blueprints = [];
    private Support.LocalBlueprintRecords? _blueprintRecords;
    internal void ConfigureBlueprintRecords(Support.LocalBlueprintRecords records)
    {
        lock (_sync)
        {
            if (_blueprintRecords is null)
                _session.BlueprintReceived += (handle, receipt) => _blueprints.Add((handle, receipt));
            _blueprintRecords = records;
        }
    }

    private void AddCityArrival(string handle, string city, string evidence)
    {
        var expected = _verifiedHandle();
        _cityArrivals.RemoveAll(candidate => !candidate.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase));
        // Retain the first arrival for each known location token while identity is still reading.
        // Repeated arrivals cannot grow the list or evict another city's valid evidence.
        if (expected is not null && handle.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
            Core.Achievements.JourneyAchievementPolicy.IsToken(city) &&
            !_cityArrivals.Any(candidate => candidate.City == city))
            _cityArrivals.Add((handle, city, evidence));
    }
    internal bool StartDeferredSampling() => !_disposed && !_samplingWork.IsClosed && _timer.Start();
    public string? DetectedHandle => ReadLivePresence()?.Handle;
    public string? ConfirmedVersion => ReadLivePresence()?.Channel;

    private Published? ReadLivePresence()
    {
        if (AccountSlotBlocked || Volatile.Read(ref _published) is not { } published) return null;
        // Account policy reads must not wait behind log IO.
        var now = _time.GetUtcNow();
        if (now < published.At || now - published.At >= PresenceHold ||
            !published.Handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase)) return null;
        var owner = _current();
        if (published.Outage is { } outage)
        {
            if (now < outage.Since || now - outage.Since >= OwnerOutageGrace ||
                owner.Generation != published.Owner.Generation ||
                owner.Context is not null && owner.Context != published.Owner.Context) return null;
            // The installed Host supplies a cheap authentication fence. Its full
            // owner probe can itself consult DetectedHandle through identity policy.
            var authentication = _authentication?.Invoke();
            if (authentication is null && _continuity?.Invoke() is { } state)
                authentication = (state.Authentication, state.Generation);
            if (authentication != (outage.Authentication, published.Owner.Generation)) return null;
        }
        else if (owner != published.Owner) return null;
        // R2 P1: return only the snapshot that was checked. If a sample replaced
        // it meanwhile (cleared, or fenced with the original outage deadline),
        // this read reports nothing rather than the unchecked old snapshot.
        return !AccountSlotBlocked && ReferenceEquals(Volatile.Read(ref _published), published) ? published : null;
    }
    // Identity-only observation is separate from live process/session evidence.
    public string? RecentDetectedHandle
    {
        get {
            if (AccountSlotBlocked) return null;
            var value = Volatile.Read(ref _recentPublished);
            var now = _time.GetUtcNow();
            return value is not null && value.Owner == _current() && now >= value.At &&
                now - value.At < TimeSpan.FromSeconds(10) && !AccountSlotBlocked ? value.Handle : null;
        }
    }
    public LocalIdentityCheckState IdentityPolicyState
    {
        get
        {
            if (AccountSlotBlocked) return LocalIdentityCheckState.NotObserved;
            var published = Volatile.Read(ref _publishedIdentityCheck);
            if (published is not null && _continuity is not null)
            {
                var state = _continuity();
                var expected = _verifiedHandle();
                if (state.Authentication != published.Authentication || state.Generation != published.Owner.Generation ||
                    state.Identity != "match" || expected is null)
                    return LocalIdentityCheckState.NotObserved;
                if (published.HandleHash is not null && IdentityHash(expected) != published.HandleHash)
                    return LocalIdentityCheckState.Mismatch;
                if (published.State == LocalIdentityCheckState.Mismatch) return published.State;
                if (!state.OwnerAvailable)
                    return _time.GetUtcNow() >= published.ConfirmedAt &&
                        _time.GetUtcNow() - published.ConfirmedAt < TimeSpan.FromMinutes(30)
                        ? published.State : LocalIdentityCheckState.NotObserved;
            }
            return published is not null && _current() == published.Owner && !AccountSlotBlocked
                ? published.State
                : LocalIdentityCheckState.NotObserved;
        }
    }
    public GameLogSessionSnapshot CurrentSession
    {
        get
        {
            if (AccountSlotBlocked) return GameLogSessionSnapshot.Empty;
            var published = Volatile.Read(ref _publishedSession);
            var now = _time.GetUtcNow();
            return published is not null && _current() == published.Owner &&
                now >= published.At && now - published.At < TimeSpan.FromSeconds(10) && !AccountSlotBlocked
                ? published.Snapshot
                : GameLogSessionSnapshot.Empty;
        }
    }
    private void InvalidateLivePresence(string reason)
    {
        if (Interlocked.Exchange(ref _published, null) is not null)
        {
            Volatile.Write(ref _publishedSession, null);
            RecordLivePresence("unconfirmed", reason);
        }
    }

    private static void RecordLivePresence(string state, string reason) =>
        Support.IdentityGateJournal.Changed("gamelog-live-presence", $"state={state} reason={reason}");

    public void Suspend() => SuspendCore(null);

    private void SuspendCore(PendingAttach? pending)
    {
        Volatile.Write(ref _recentPublished, null);
        InvalidateLivePresence("slot");
        Volatile.Write(ref _publishedIdentityCheck, null);
        Volatile.Write(ref _publishedSession, null);
        lock (_sync)
        {
            _pendingAttach = pending;
            _identityMismatchDuringOutage = false;
            _ownerOutage = null;
            _lastOutageIdentityLine = -1;
            _transientIdentityReader.Reset();
            BreakContractReading();
            _contractLogEvents.Clear();
            _lease?.Dispose(); _lease = null; _settings = null; _owner = default;
            _observation = new("notSelected"); _error = null; _stopped = false;
            _reader.Reset(); _recentReader.Reset();
            _session.ContractCollaboration?.ResetAccount();
            _location = new("notFound"); _lastDiscovery = null; _processKey = null; _searchHint = null; _lastProcess = null;
            NotifyPublicationChanged();
        }
    }
    internal Achievements.FirstEntryEvidence? CaptureFirstEntry()
    {
        if (AccountSlotBlocked) return null;
        var identity = Volatile.Read(ref _published);
        var session = Volatile.Read(ref _publishedSession);
        var owner = _current(); var now = _time.GetUtcNow(); var expected = _verifiedHandle();
        var matched = identity is not null && session is not null && identity.Owner == owner && session.Owner == owner &&
            identity.At == session.At && now >= identity.At && now - identity.At < TimeSpan.FromSeconds(10) &&
            expected is not null && identity.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase);
        if (!Core.Achievements.FirstEntryAchievementPolicy.CanUnlock(owner.Context is not null, matched,
                identity?.Channel, session?.Snapshot.Server.State) || _current() != owner || AccountSlotBlocked) return null;
        return new(owner.Context!, owner.Generation,
            new(1, Achievements.FirstEntryObservation.HashHandle(identity!.Handle), identity.Channel));
    }
    // Diagnostics borrows the existing owner/selection, never a second store lease.
    internal string? SelectedPathForDiagnostics
    {
        get
        {
            lock (_sync)
            {
                if (AccountSlotBlocked) return null;
                if (_current().Context is null) return null;
                if (_disposed || _owner != _current() || _settings is null)
                    throw new InvalidOperationException("Game log selection is unavailable.");
                _lease?.ValidateOwner();
                if (AccountSlotBlocked) return null;
                return _settings.Selection == "automatic" && _settings.Enabled && !_stopped
                    ? _location.Path : _settings.Path;
            }
        }
    }

    // Borrow this account's existing binding; do not discover another installation or test channel.
    internal string? BoundLivePathForHistory
    {
        get
        {
            lock (_sync)
            {
                if (_disposed || !Resolve()) return null;
                var path = _settings!.Selection == "automatic" ? _location.Path : _settings.Path;
                return _settings.Channel == "LIVE" && GameLogLocator.ChannelOf(path) == "LIVE"
                    ? path : null;
            }
        }
    }

    private void InvalidateSettingsCache()
    {
        try { _lease?.Dispose(); } catch (Exception) { /* Best effort: the next Resolve reopens. */ }
        _lease = null; _settings = null;
    }

    private string DescribeStorageError(Exception error) =>
        error is Privacy.LocalPrivacyOwnerUnavailableException ? "code=owner-pending" :
        $"code={_samplingStage} exception={Support.IdentityGateJournal.Type(error)}";

    private bool Resolve()
    {
        _samplingStage = "resolve";
        if (AccountSlotBlocked) return false;
        var owner = _current();
        CheckHeldSlot(owner);
        if (_owner != owner)
        {
            SuspendCore(_pendingAttach?.Generation == owner.Generation ? _pendingAttach : null);
            _owner = owner;
        }
        if (owner.Context is null) return false;
        try { _lease?.ValidateOwner(); }
        catch
        {
            _lease?.Dispose(); _lease = null; _settings = null;
            throw;
        }
        if (_settings is null)
        {
            _samplingStage = "lease-open";
            _lease ??= _store.Open(owner.Context);
            _samplingStage = "settings-read";
            _settings = _lease.Read();
            PublishIdentityCheck();
        }
        return true;
    }
    public void Sample()
    {
        using var sampling = _samplingWork.Enter(default);
        if (sampling is null) return;
        // Timer ticks never queue behind an ongoing scan or command.
        if (!Monitor.TryEnter(_sync)) return;
        Lifecycle.AsyncWorkRetirement.Lease? work = null;
        try
        {
            if (_disposed || !sampling.IsCurrent) return;
            if (_localSlot?.BlocksAccountSlot == true)
            {
                if (!_usingLocalSlot) { CheckHeldSlot(default); Suspend(); }
                _usingLocalSlot = true;
                _localSlot.Sample();
                return;
            }
            if (_usingLocalSlot) { _localSlot?.Suspend(); _usingLocalSlot = false; }
            work = _accountWork.Enter(default);
            if (work is null) return;
            if (ObserveTransientIdentity()) return;
            if (!Resolve()) return;
            // A temporary owner/storage failure is not a permanent identity
            // veto. This sample has revalidated the owner and settings lease;
            // any new observation failure below still sets storage as before.
            _error = null;
            Observe(work.Token);
        }
        catch (Exception sampleError)
        {
            Support.IdentityGateJournal.Changed("gamelog-sample", DescribeStorageError(sampleError));
            // Drop the cached settings/lease: the next sample must reopen and reread them,
            // so a persistent storage fault stays visible instead of being masked by cache.
            InvalidateSettingsCache();
            BreakContractReading();
            ClearAchievementEvidence();
            _journal?.Reset();
            _error = sampleError is Privacy.LocalPrivacyOwnerUnavailableException ? "ownerPending" : "storage";
            _observation = new("unknown");
            Volatile.Write(ref _recentPublished, null);
            InvalidateLivePresence(_error == "ownerPending" ? "owner-pending" : "storage");
            Volatile.Write(ref _publishedSession, null);
            NotifyPublicationChanged();
        }
        finally { Monitor.Exit(_sync); work?.Dispose(); }
    }
    private void Observe(CancellationToken token = default, bool rediscover = false)
    {
        _blueprints.Clear();
        _samplingStage = "observe";
        _contractReadToken = token;
        _contractReadFaulted = false;
        _session.ContractCollaboration?.BeginSample();
        ContractStep(ContractHeartbeat);
        if (_contractEvents.Count == 0)
        {
            try { _contractHistoryRevision = _contractHistory?.ClearRevision ?? 0; }
            catch (Exception error) { Support.IdentityGateJournal.Changed("contract-history", $"code=read exception={Support.IdentityGateJournal.Type(error)}"); }
        }
        var settings = _settings!;
        var mayHold = false;
        var confirmedThisSample = false;
        _contractHistoryFaultsAtSample = _contractTracker?.HistoryFaults ?? 0;
        GameLogIdentityObservation? recent = null;
        var pending = _pendingAttach;
        _pendingAttach = null;
        if (!settings.Enabled || _stopped)
        {
            BreakContractReading();
            _reader.Reset(); _recentReader.Reset(); _observation = new("stopped");
        }
        else
        {
            var process = _probe();
            if (token.IsCancellationRequested || !AccountSlotCurrent())
            {
                InvalidateLivePresence("slot"); BreakContractReading(); ClearAchievementEvidence();
                NotifyPublicationChanged(); return;
            }
            var now = _time.GetUtcNow();
            var sameProcess = IsLastProcess(process);
            if (!sameProcess || process.State == "notRunning")
                InvalidateLivePresence(process.State == "notRunning" ? "quit" : "process");
            if (process.State == "running") _lastProcess = process;
            else if (!sameProcess) _lastProcess = null;

            if (Volatile.Read(ref _published) is { } published)
            {
                if (!published.Handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase))
                    InvalidateLivePresence("handle");
                else if (now < published.At || now - published.At >= PresenceHold)
                    InvalidateLivePresence("timeout");
            }
            var checkUnknown = process.State == "unknown" && sameProcess && _published is not null;
            var readProcess = checkUnknown ? _lastProcess! : process;
            var key = readProcess.State + "|" + readProcess.LogPath + "|" + readProcess.SessionId;
            if (settings.Selection == "automatic" &&
                (rediscover || _lastDiscovery is null || key != _processKey ||
                 now < _lastDiscovery || now - _lastDiscovery >= TimeSpan.FromSeconds(30)))
            {
                _location = _locator.Find(settings.Channel, readProcess, _searchHint ?? settings.Path);
                _lastDiscovery = now; _processKey = key;
                if (_location.Path is not null) _searchHint = _location.Path;
                if (_location.Path is { } found && settings.Path != found)
                    settings = _settings = _lease!.Save(settings, settings with { Path = found },
                        () => !token.IsCancellationRequested && AccountSlotCurrent());
            }
            var path = settings.Selection == "automatic" ? _location.Path : settings.Path;
            var otherVersion = process.State == "running" && GameLogLocator.ChannelOf(process.LogPath) is { } running &&
                running != settings.Channel;
            if (otherVersion || path is null)
            {
                InvalidateLivePresence(otherVersion ? "process" : "file");
                BreakContractReading();
                _reader.Reset(); _recentReader.Reset();
                _observation = new(otherVersion ? "otherVersion" : _location.State);
            }
            else {
                _checkingUnknownProcess = checkUnknown;
                try
                {
                    _observation = _reader.ReadCurrent(path, readProcess, now, requireCompleteLines: false,
                        attach: !checkUnknown && settings.Channel == "LIVE" ? pending?.Point : null);
                }
                finally { _checkingUnknownProcess = false; }
                mayHold = (process.State == "running" || checkUnknown) &&
                    _observation.State is ("reading" or "identified") && !_reader.IdentityInvalidated;
                if (checkUnknown && mayHold)
                {
                    _observation = new("unknown");
                    BreakContractReading();
                }
                if (process.State == "notRunning") recent = _recentReader.ReadRecentWhenIdle(path, now);
                else {
                    _recentReader.Reset();
                    recent = _observation;
                }
            }
        }
        _observedAt = _time.GetUtcNow();
        Volatile.Write(ref _recentPublished, _error is null && recent is { State: "identified", Handle: not null } &&
            AccountSlotCurrent() ? new(_owner, recent.Handle, settings.Channel, _observedAt) : null);
        var expected = _verifiedHandle();
        if (_error is null && _observation.State == "identified" && _observation.Handle is not null &&
            expected is not null)
        {
            var before = _settings!;
            var matches = _observation.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase);
            if (!matches && !_identityMismatchDuringOutage) Interlocked.Increment(ref _identityRejectionVersion);
            _identityMismatchDuringOutage = !matches;
            if (!matches) PublishIdentityCheck();
            var desired = before with {
                IdentityCheck = matches ? "match" : "mismatch",
                IdentityHandleHash = IdentityHash(expected),
                VerifiedChannels = matches
                    ? GameLogLocator.AddOptionalChannel(before.VerifiedChannels, before.Channel)
                    : before.VerifiedChannels
            };
            if (desired != before)
                _settings = _lease!.Save(before, desired,
                    () => !token.IsCancellationRequested && AccountSlotCurrent());
        }
        PublishIdentityCheck();
        // Resolve a silent channel timeout while ServerLeft can still join this read's batch.
        if (_error is null && _observation.State == "identified")
            _session.ExpirePendingDisconnect(_observedAt);
        bool MayRecord() => !token.IsCancellationRequested && !_disposed && _recordingAllowed() &&
            AccountSlotCurrent() && _owner.Context is not null &&
            _settings?.Enabled == true && !_stopped && _error is null &&
            expected is not null && string.Equals(expected, _verifiedHandle(), StringComparison.OrdinalIgnoreCase);
        if (_observation.State is not ("reading" or "identified" or "waiting")) _journal?.ExpireEnd();
        _journal?.Complete(() => MayRecord() &&
            (_observation.State == "reading" ||
             (_observation.State == "identified" && _observation.Handle is not null &&
              _observation.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase))),
            incomplete: _observation.State == "reading",
            cleanQuit: () => MayRecord() && _observation.State == "waiting" &&
                _reader.CleanlyEndedContractHandle is { } ended &&
                ended.Equals(expected, StringComparison.OrdinalIgnoreCase));
        var session = _error is null && _observation.State == "identified" &&
            _observation.Handle is not null && expected is not null &&
            _observation.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
            AccountSlotCurrent()
            ? _reader.SessionSnapshot(_observedAt)
            : GameLogSessionSnapshot.Empty;
        Volatile.Write(ref _publishedSession,
            session == GameLogSessionSnapshot.Empty
                ? null
                : new PublishedSession(_owner, session, _observedAt));
        if (token.IsCancellationRequested || !AccountSlotCurrent())
            InvalidateLivePresence("slot");
        else if (_error is null && _observation is { State: "identified", Handle: { } handle })
        {
            if (handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase))
            {
                confirmedThisSample = true;
                Volatile.Write(ref _published, new(_owner, handle, _settings!.Channel, _observedAt));
                RecordLivePresence("confirmed", "identified");
            }
            else
            {
                InvalidateLivePresence("handle");
                Volatile.Write(ref _publishedSession, null);
                RecordLivePresence("unconfirmed", "handle");
            }
        }
        else if (mayHold && Volatile.Read(ref _published) is { } prior &&
            prior.Handle.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase))
        {
            if (_observedAt < prior.At || _observedAt - prior.At >= PresenceHold)
                InvalidateLivePresence("timeout");
            else
                RecordLivePresence("holding", _observation.State);
        }
        else
            InvalidateLivePresence(_reader.IdentityInvalidated ? "identity" : _observation.State);
        var identity = Volatile.Read(ref _published);
        ContractStep(() => CompleteContractRead(token, expected));
        CompleteContractCollaboration(confirmedThisSample, token);
        CompleteDetailedRecords(token, expected);
        if (identity is not null && _owner.Context is not null && identity.Owner == _owner &&
            confirmedThisSample && identity.At == _observedAt && expected is not null &&
            identity.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase))
        {
            if (_crashPilot is { } pilot && pilot.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
                !token.IsCancellationRequested && AccountSlotCurrent())
            {
                _crashPilot = null;
                try
                {
                    FatalCollision?.Invoke(new(_owner.Context, _owner.Generation,
                        new(1, Achievements.FirstEntryObservation.HashHandle(identity.Handle), "player-pilot")));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("fatal-collision", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            if (_escapeHandle is { } patient && patient.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
                !token.IsCancellationRequested && AccountSlotCurrent())
            {
                _escapeHandle = null;
                try
                {
                    NarrowEscape?.Invoke(new(_owner.Context, _owner.Generation,
                        new(1, Achievements.FirstEntryObservation.HashHandle(identity.Handle), "medbed-t1x3")));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("narrow-escape", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            foreach (var (handle, gun) in _pickups)
            {
                if (!handle.Equals(expected, StringComparison.OrdinalIgnoreCase) ||
                    token.IsCancellationRequested || !AccountSlotCurrent()) continue;
                try
                {
                    CollectionPickup?.Invoke(new(_owner.Context, _owner.Generation,
                        Achievements.FirstEntryObservation.HashHandle(identity.Handle), gun));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("collection", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            _pickups.Clear();
            foreach (var (handle, item) in _harvested)
            {
                if (!handle.Equals(expected, StringComparison.OrdinalIgnoreCase) ||
                    token.IsCancellationRequested || !AccountSlotCurrent()) continue;
                try
                {
                    ItemCollected?.Invoke(new(_owner.Context, _owner.Generation,
                        Achievements.FirstEntryObservation.HashHandle(identity.Handle), item));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("collection-items", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            _harvested.Clear();
            if (_firstDeathHandle is { } deceased && deceased.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
                !token.IsCancellationRequested && AccountSlotCurrent())
            {
                _firstDeathHandle = null;
                try
                {
                    FirstDeath?.Invoke(new(_owner.Context, _owner.Generation,
                        new(1, Achievements.FirstEntryObservation.HashHandle(identity.Handle), "player-died")));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("first-death", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            if (_lastDrinkPending && string.Equals(_lastDrinkHandle, expected, StringComparison.OrdinalIgnoreCase) &&
                !token.IsCancellationRequested && AccountSlotCurrent())
            {
                _lastDrinkPending = false;
                try
                {
                    LastDrink?.Invoke(new(_owner.Context, _owner.Generation,
                        new(1, Achievements.FirstEntryObservation.HashHandle(identity.Handle), "drink-then-liftoff")));
                }
                catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                {
                    Support.IdentityGateJournal.Event("last-drink", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                }
            }
            if (_blueprints.Count > 0 && settings.Channel == "LIVE" && !_reader.IdentityInvalidated && _recordingAllowed())
            {
                var owner = _owner;
                bool Current() => !token.IsCancellationRequested && !_disposed && !AccountSlotBlocked &&
                    _current() == owner && _recordingAllowed() &&
                    expected.Equals(_verifiedHandle(), StringComparison.OrdinalIgnoreCase);
                _blueprintRecords?.Observe(owner.Context!, _blueprints
                    .Where(b => b.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase))
                    .Select(b => b.Receipt).ToArray(), Current);
                _blueprints.Clear();
            }
            // City achievements are a downstream consumer, like contracts: a fault there
            // (for example an unreadable outbox) drops these arrivals and never turns
            // the whole recognition into a storage error or replays every sample.
            var cityFaulted = false;
            foreach (var candidate in _cityArrivals)
                if (!cityFaulted && candidate.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase) &&
                    !token.IsCancellationRequested && AccountSlotCurrent())
                {
                    try
                    {
                        CityArrival?.Invoke(new(_owner.Context, _owner.Generation,
                            new(1, Achievements.FirstEntryObservation.HashHandle(identity.Handle), candidate.City, candidate.Evidence)));
                    }
                    catch (Exception error) when (error is not OperationCanceledException || !token.IsCancellationRequested)
                    {
                        cityFaulted = true;
                        Support.IdentityGateJournal.Event("city-arrival", $"code=deliver exception={Support.IdentityGateJournal.Type(error)}");
                    }
                }
            if (cityFaulted) _cityArrivals.Clear();
        }
        if (!string.Equals(_crashPilot, expected, StringComparison.OrdinalIgnoreCase)) _crashPilot = null;
        _pickups.RemoveWhere(item => !item.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase));
        _harvested.RemoveWhere(item => !item.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase));
        if (!string.Equals(_escapeHandle, expected, StringComparison.OrdinalIgnoreCase)) _escapeHandle = null;
        if (!string.Equals(_firstDeathHandle, expected, StringComparison.OrdinalIgnoreCase)) _firstDeathHandle = null;
        if (_lastDrinkHandle is not null && (!_lastDrinkHandle.Equals(expected, StringComparison.OrdinalIgnoreCase) ||
            _reader.IdentityInvalidated || _identityMismatchDuringOutage || !AccountSlotCurrent()))
            ResetLastDrink();
        // A bounded read may consume live events before it can verify the whole identity.
        // Only the same account/source may carry them forward; Reset/Suspend clear them.
        if (_observation.State != "reading" || _reader.IdentityInvalidated || _error is not null ||
            token.IsCancellationRequested || !AccountSlotCurrent() || expected is null)
            ClearAchievementEvidence();
        else
            _cityArrivals.RemoveAll(candidate => !candidate.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase));
        NotifyPublicationChanged();
    }
    private void PublishIdentityCheck()
    {
        if (AccountSlotBlocked) { Volatile.Write(ref _publishedIdentityCheck, null); return; }
        var expected = _verifiedHandle();
        var state = LocalIdentityCheckState.NotObserved;
        if (_settings is not null && expected is not null &&
            _settings.IdentityHandleHash == IdentityHash(expected))
        {
            state = _settings.IdentityCheck switch
            {
                "match" => LocalIdentityCheckState.Match,
                "mismatch" => LocalIdentityCheckState.Mismatch,
                _ => LocalIdentityCheckState.NotObserved
            };
        }
        if (_identityMismatchDuringOutage) state = LocalIdentityCheckState.Mismatch;
        var continuity = _continuity?.Invoke();
        Volatile.Write(ref _publishedIdentityCheck,
            _owner.Context is null || AccountSlotBlocked ? null : new(_owner, state,
                continuity?.Authentication ?? _owner.Context, continuity?.ConfirmedAt ?? _time.GetUtcNow(),
                expected is null ? null : IdentityHash(expected)));
    }
    // Keep identity observation alive without opening or writing any owner file.
    // No session/event publication is granted by this retained Match.
    private bool ObserveTransientIdentity()
    {
        if (_continuity is null) return false;
        var state = _continuity();
        var now = _time.GetUtcNow();
        if (_pendingAttach is { } pending &&
            (pending.Authentication != state.Authentication || pending.Generation != state.Generation))
            _pendingAttach = null;
        if (state.OwnerAvailable)
        {
            if (_ownerOutage is { RecoveredAt: null } active)
            {
                _ownerOutage = active with { RecoveredAt = now };
                // R2 P1: keep the last accepted confirmation line across a short
                // recovery, so the reader's rescan cannot renew on it again.
                _transientIdentityReader.Reset();
                if (Volatile.Read(ref _published) is { Outage: not null } retained)
                    Interlocked.CompareExchange(ref _published, retained with { Outage = null }, retained);
            }
            return false;
        }
        var check = Volatile.Read(ref _publishedIdentityCheck);
        var owner = _current();
        CheckHeldSlot(state.Authentication == null || state.Generation != owner.Generation ||
            check != null && check.Authentication != state.Authentication ? default : owner);
        if (check is null || state.Authentication is null || check.Authentication != state.Authentication ||
            check.Owner.Generation != state.Generation || owner.Generation != state.Generation ||
            owner.Context is not null && owner.Context != check.Owner.Context)
        {
            var stopped = _stopped;
            SuspendCore(_pendingAttach);
            _stopped = stopped;
            if (check is null && state.Generation == owner.Generation) CapturePendingAttach(state);
            _error = "ownerPending";
            Support.IdentityGateJournal.Changed("gamelog-owner", "code=owner-pending");
            return true;
        }
        _error = "ownerPending";
        Support.IdentityGateJournal.Changed("gamelog-owner", "code=owner-pending");
        var published = Volatile.Read(ref _published);
        // An owner recovery shorter than PresenceHold keeps the original deadline.
        var outage = _ownerOutage;
        if (outage is null || outage.Authentication != state.Authentication || outage.Generation != state.Generation ||
            outage.RecoveredAt is { } recovered && (now < recovered || now - recovered >= PresenceHold))
            outage = new(state.Authentication, state.Generation, now);
        else if (outage.RecoveredAt is not null)
            outage = outage with { RecoveredAt = null };
        _ownerOutage = outage;
        BreakContractReading();
        ClearAchievementEvidence(); _journal?.Reset();
        Volatile.Write(ref _recentPublished, null);
        Volatile.Write(ref _publishedSession, null);
        // Fence the retained snapshot before log IO so the getter observes the
        // original deadline even if a read straddles it after a short recovery.
        if (published is { Outage: null })
        {
            var retained = published with { Outage = outage };
            if (ReferenceEquals(Interlocked.CompareExchange(ref _published, retained, published), published))
                published = retained;
        }
        var expected = _verifiedHandle();
        DateTimeOffset? confirmedAt = null;
        if (_settings is { Enabled: true } && !_stopped && expected is not null)
        {
            var path = _settings.Selection == "automatic" ? _location.Path : _settings.Path;
            if (path is not null)
            {
                var process = _probe();
                var observation = _transientIdentityReader.ReadCurrent(path, process, now, requireCompleteLines: true);
                var newIdentity = _transientIdentityReader.TakeNewIdentitySince(_reader, ref _lastOutageIdentityLine);
                if (_transientIdentityReader.HasObservedOtherHandle(expected))
                {
                    InvalidateLivePresence("handle");
                    if (!_identityMismatchDuringOutage) Interlocked.Increment(ref _identityRejectionVersion);
                    _identityMismatchDuringOutage = true;
                    RejectHeld("handle");
                    Interlocked.CompareExchange(ref _publishedIdentityCheck,
                        check with { State = LocalIdentityCheckState.Mismatch }, check);
                }
                else if (process.State == "notRunning" || process.State == "running" && !IsLastProcess(process))
                    InvalidateLivePresence(process.State == "notRunning" ? "quit" : "process");
                else if (_transientIdentityReader.IdentityInvalidated)
                    InvalidateLivePresence("identity");
                else if (newIdentity && process.State == "running" &&
                    observation is { State: "identified", Handle: { } handle } &&
                    handle.Equals(expected, StringComparison.OrdinalIgnoreCase))
                    confirmedAt = now;
            }
        }
        if (published is not null && ReferenceEquals(Volatile.Read(ref _published), published))
        {
            var afterRead = _time.GetUtcNow();
            if (afterRead < outage.Since || afterRead - outage.Since >= OwnerOutageGrace)
                InvalidateLivePresence("slot");
            else if (now < published.At || now - published.At >= PresenceHold ||
                afterRead - (confirmedAt ?? published.At) >= PresenceHold)
                InvalidateLivePresence("timeout");
            else if (published.Owner != check.Owner || _identityMismatchDuringOutage || AccountSlotBlocked ||
                !published.Handle.Equals(expected, StringComparison.OrdinalIgnoreCase))
                InvalidateLivePresence("slot");
            else if (confirmedAt is { } renewedAt)
                Interlocked.CompareExchange(ref _published, published with { At = renewedAt }, published);
        }
        NotifyPublicationChanged();
        return true;
    }

    private bool IsLastProcess(GameProcessSession process) =>
        _lastProcess is { } last && process.SessionId is not null &&
        process.SessionId == last.SessionId && process.StartedAt == last.StartedAt &&
        string.Equals(process.LogPath, last.LogPath, StringComparison.OrdinalIgnoreCase);

    private bool AccountSlotCurrent() => !AccountSlotBlocked && _current() == _owner && !AccountSlotBlocked;

    private static string IdentityHash(string handle) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(handle.Trim().ToLowerInvariant())));

    public BridgeDispatchBatch Dispatch(BridgeEnvelope request, CancellationToken token = default)
    {
        using var sampling = _samplingWork.Enter(default);
        if (sampling is null) return Error(request, "localMode");
        using var work = _accountWork.Enter(default);
        if (work is null) return Error(request, "localMode");
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(token, work.Token);
        token = lifetime.Token;
        lock (_sync)
        {
            try
            {
                _samplingStage = "request";
                BridgeEnvelopeValidator.ValidateWireShape(request);
                BridgeEnvelopeValidator.RequireCurrentVersion(request);
                if (AccountSlotBlocked) return Error(request, "localMode");
                var owner = _current();
                if (_disposed || owner.Context is null || request.MessageType != BridgeMessageTypes.Request ||
                    request.AccountContext != owner.Context || request.SessionGeneration != owner.Generation)
                    return Error(request, "accountChanged");
                var body = request.Payload;
                var select = request.Name == "gameLog.select";
                var addVersion = request.Name == "gameLog.addVersion";
                var removeVersion = request.Name == "gameLog.removeVersion";
                var configure = request.Name == "gameLog.configure";
                if (body.GetRawText().Length > 4096 || body.GetProperty("schemaVersion").GetInt32() != 1 ||
                    request.Name is not ("gameLog.read" or "gameLog.select" or "gameLog.addVersion" or
                        "gameLog.removeVersion" or "gameLog.find" or "gameLog.stop" or "gameLog.retry" or
                        "gameLog.configure" or "gameLog.resume") ||
                    body.EnumerateObject().Any(p => p.Name != "schemaVersion" &&
                        !((select || addVersion) && p.Name == "path") &&
                        !((configure || removeVersion) && p.Name == "channel")) ||
                    (configure || removeVersion) && (!body.TryGetProperty("channel", out var configuredChannel) ||
                        !GameLogLocator.ValidChannel(GameLogLocator.NormalizeChannel(configuredChannel.GetString()))))
                    return Error(request, "invalid");
                Profiles.LocalPersonalProfileStore.RejectDuplicates(body);
                token.ThrowIfCancellationRequested();
                if (ObserveTransientIdentity())
                {
                    if (request.Name == "gameLog.stop")
                    {
                        _pendingAttach = null;
                        _stopped = true;
                        InvalidateLivePresence("stopped");
                        NotifyPublicationChanged();
                    }
                    return Error(request, "ownerPending");
                }
                if (!Resolve()) return Error(request, "accountChanged");
                _samplingStage = "request";
                if (request.Name == "gameLog.stop") {
                    BreakContractReading();
                    _stopped = true; _observation = new("stopped"); _reader.Reset();
                    _recentReader.Reset(); Volatile.Write(ref _recentPublished, null);
                    InvalidateLivePresence("stopped");
                    Volatile.Write(ref _publishedSession, null);
                }
                var next = _settings!;
                if (select || addVersion)
                {
                    var path = body.GetProperty("path").GetString();
                    if (path is null) return Error(request, "notFound");
                    try { path = GameLogIdentityReader.ValidatePath(path); }
                    catch { return Error(request, "path"); }
                    var channel = GameLogLocator.ChannelOf(path);
                    if (channel is null) return Error(request, "path");
                    next = next with {
                        Path = path, Enabled = true,
                        Selection = addVersion ? "automatic" : "manual",
                        Channel = channel,
                        Channels = GameLogLocator.AddChannel(next.Channels, channel),
                        VerifiedChannels = GameLogLocator.RemoveChannelIfPresent(next.VerifiedChannels, channel)
                    };
                }
                else if (configure)
                {
                    var channel = GameLogLocator.NormalizeChannel(body.GetProperty("channel").GetString());
                    if (!GameLogLocator.ContainsChannel(next.Channels, channel))
                        return Error(request, "notFound");
                    next = next with { Channel = channel, Path = null, Selection = "automatic",
                        Channels = next.Channels };
                }
                else if (removeVersion)
                {
                    var channel = GameLogLocator.NormalizeChannel(body.GetProperty("channel").GetString());
                    if (channel == "LIVE") return Error(request, "requiredVersion");
                    if (!GameLogLocator.ContainsChannel(next.Channels, channel)) return Error(request, "notFound");
                    var removingActive = next.Channel == channel;
                    next = next with {
                        Channel = removingActive ? "LIVE" : next.Channel,
                        Path = removingActive ? null : next.Path,
                        Selection = removingActive ? "automatic" : next.Selection,
                        Channels = GameLogLocator.RemoveChannel(next.Channels, channel),
                        VerifiedChannels = GameLogLocator.RemoveChannelIfPresent(next.VerifiedChannels, channel)
                    };
                }
                else if (request.Name == "gameLog.find") next = next with { Selection = "automatic", Enabled = true };
                else if (request.Name == "gameLog.resume") next = next with { Enabled = true };
                else if (request.Name == "gameLog.stop") next = next with { Enabled = false };
                else if (request.Name == "gameLog.retry") { _samplingStage = "settings-read"; _settings = _lease!.Read(); next = _settings; }
                bool Current() => !token.IsCancellationRequested && !AccountSlotBlocked && _current() == owner &&
                    !AccountSlotBlocked;
                if (next != _settings)
                {
                    var hint = _settings?.Path;
                    Volatile.Write(ref _recentPublished, null); _recentReader.Reset();
                    InvalidateLivePresence("selection");
                    Volatile.Write(ref _publishedSession, null);
                    _samplingStage = "settings-write";
                    _settings = _lease!.Save(_settings!, next, Current);
                    _samplingStage = "request";
                    _stopped = !_settings.Enabled;
                    BreakContractReading();
                    _reader.Reset(); _lastDiscovery = null;
                    _searchHint = configure || removeVersion ? hint : next.Path;
                }
                if (!Current()) return Error(request, "accountChanged");
                if (request.Name is "gameLog.select" or "gameLog.addVersion" or "gameLog.find" or "gameLog.resume")
                    _stopped = false;
                _error = null;
                Observe(token, request.Name is "gameLog.find" or "gameLog.retry");
                if (!Current()) { _observation = new("unknown"); return Error(request, "accountChanged"); }
                var expected = _verifiedHandle();
                var handle = DetectedHandle;
                var mismatch = _observation is { State: "identified", Handle: { } observed } &&
                    expected is not null && !observed.Equals(expected, StringComparison.OrdinalIgnoreCase);
                var match = mismatch ? "mismatch" : handle is not null && expected is not null &&
                    handle.Equals(expected, StringComparison.OrdinalIgnoreCase) ? "match" : "unknown";
                var localSession = match == "match" && _observation.State == "identified"
                    ? CurrentSession
                    : GameLogSessionSnapshot.Empty;
                if (!Current()) return Error(request, "accountChanged");
                return new(BridgeEnvelope.Response(request, new {
                    schemaVersion = 1, state = _observation.State,
                    observedAtUtc = _observedAt,
                    path = _settings!.Selection == "automatic" && _settings.Enabled && !_stopped ? _location.Path : _settings.Path,
                    enabled = _settings.Enabled && !_stopped, handle, recentHandle = RecentDetectedHandle,
                    expectedHandle = expected, match,
                    channel = _settings.Channel, selection = _settings.Selection,
                    channels = GameLogLocator.Channels(_settings.Channels),
                    verifiedChannels = GameLogLocator.Channels(_settings.VerifiedChannels),
                    session = SessionPayload(localSession, match == "match" && _observation.State == "identified")
                }), []);
            }
            catch (OperationCanceledException) { BreakContractReading(); ClearAchievementEvidence(); return Error(request, "cancelled"); }
            catch (Exception e) when (_samplingStage == "request" && e is (JsonException or InvalidOperationException or KeyNotFoundException or FormatException))
            { return Error(request, "invalid"); }
            catch (Exception commandError)
            {
                Support.IdentityGateJournal.Event("gamelog-command", DescribeStorageError(commandError));
                InvalidateSettingsCache();
                BreakContractReading();
                ClearAchievementEvidence();
                _error = commandError is Privacy.LocalPrivacyOwnerUnavailableException ? "ownerPending" : "storage";
                _observation = new("unknown");
                Volatile.Write(ref _recentPublished, null);
                InvalidateLivePresence(_error == "ownerPending" ? "owner-pending" : "storage");
                Volatile.Write(ref _publishedSession, null);
                NotifyPublicationChanged();
                return Error(request, _error);
            }
        }
    }
    internal static object SessionPayload(GameLogSessionSnapshot localSession, bool identified) => new {
            schemaVersion = 1,
            state = identified ? "ready" : "unavailable",
            server = new {
                state = localSession.Server.State,
                region = localSession.Server.Region,
                shard = localSession.Server.Shard
            },
            location = new {
                state = localSession.Location.State,
                englishName = localSession.Location.EnglishName,
                names = new {
                    zhHans = localSession.Location.ChineseName,
                    zhHant = (string?)null
                }
            },
            ship = new {
                state = localSession.Ship.State,
                key = localSession.Ship.Key,
                englishName = localSession.Ship.EnglishName,
                names = new {
                    zhHans = localSession.Ship.ChineseName,
                    zhHant = localSession.Ship.TraditionalChineseName
                }
            }
        };

    private static BridgeDispatchBatch Error(BridgeEnvelope request, string code) =>
        new(BridgeEnvelope.ErrorResponse(request, new BridgeError("gameLog." + code, "Game recognition is unavailable.")), []);
    // Retire only the account slot. The single existing timer remains available
    // for an explicitly active local slot after composition completes the handoff.
    internal async Task RetireAccountAsync()
    {
        var drained = _accountWork.Close();
        await drained.ConfigureAwait(false);
        lock (_sync) CheckHeldSlot(default);
        Suspend();
    }
}

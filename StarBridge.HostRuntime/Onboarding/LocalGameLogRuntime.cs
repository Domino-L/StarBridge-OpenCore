using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Onboarding;

// This local view is not Presence, an SCM identity receipt or a publication grant.
// Raw paths, process IDs, GEIDs and profile IDs never enter this projection.
internal sealed record LocalGameLogView(string State, string? SourceKey = null, string? Version = null,
    bool? ListeningEnabled = null, DateTimeOffset? ObservedAt = null, string? Handle = null,
    GameLogSessionSnapshot? Session = null, bool IdentityConfirmed = false, string? LocalIdentityBlocked = null)
{
    internal GameLogSessionSnapshot LocalSession => Session ?? GameLogSessionSnapshot.Empty;
}

/// <summary>
/// Independent local-profile Adapter for the existing log/session parser. No timer,
/// journal, history replay, network writer or fabricated account context. An explicitly
/// attached independent statistics owner is driven after this reader, not by a second timer.
/// The one GameLogRuntime sampler may select this slot only after its mode owner has
/// actually stopped online work; this slot alone cannot acknowledge that transition.
/// </summary>
internal sealed class LocalGameLogRuntime(LocalFirstUseStore store,
    Func<(bool Active, long Generation)> localMode, Func<GameProcessSession>? probe = null, TimeProvider? time = null)
{
    private readonly object _gate = new();
    private readonly Lifecycle.AsyncWorkRetirement _work = new();
    private readonly Func<GameProcessSession> _probe = probe ?? GameLogIdentityReader.Probe;
    private readonly TimeProvider _clock = time ?? TimeProvider.System;
    private readonly GameLogIdentityReader _reader = new(new GameLogSessionTracker(), strictLocalEvidence: true);
    private readonly GameLogIdentityReader _statusReader = new(new GameLogSessionTracker(), strictLocalEvidence: true);
    private LocalFirstUseSource? _statusSource;
    private sealed record Owner(long Generation, LocalFirstUseSource Source, LocalDeviceProfile Profile);
    private sealed record Observation(Owner Owner, LocalGameLogView View, DateTimeOffset At);
    private Observation? _published;
    private Owner? _readerOwner;
    private LocalGameplayTimeRuntime? _statistics;
    // Projection readers must not acquire the sampler/IO gate: statistics can
    // read Current while holding its own gate. This lock only protects fields.
    private readonly object _autoStateGate = new();
    private Func<string, CancellationToken, (bool Confirmed, string? BlockedReason)>? _autoConfirm;
    private string? _autoSourceKey;
    private DateTimeOffset? _autoAttemptAt;
    private string? _identityBlocked;
    internal void AttachAutoConfirm(Func<string, CancellationToken, (bool Confirmed, string? BlockedReason)> value)
    {
        lock (_gate)
        {
            if (_work.IsClosed) return;
            _autoConfirm = value; // Latest owner wins; see AccountBridgeRuntime.AttachFirstUseAutoConfirm.
        }
    }
    internal void AttachStatistics(LocalGameplayTimeRuntime value)
    {
        lock (_gate)
        {
            if (_work.IsClosed || !value.IsFor(this) || _statistics is not null && !ReferenceEquals(_statistics, value))
                throw new InvalidOperationException("The local statistics slot is already owned.");
            _statistics = value;
        }
    }

    // Unknown/failed mode observations must not fall back to an authorized account
    // slot. This is a suppression gate, never acknowledgement that local mode is ready.
    internal bool BlocksAccountSlot
    {
        get
        {
            try { var mode = ReadMode(); return mode.Active || mode.Generation < 0; }
            catch (LocalFirstUseException) { return true; }
        }
    }
    internal LocalGameLogView Current
    {
        get
        {
            try
            {
                var mode = ReadMode();
                if (mode.Generation < 0) return new("unavailable");
                if (!mode.Active) return new("inactive");
                var snapshot = store.Read(); var source = Selected(snapshot);
                var owner = Resolve(snapshot, mode.Generation);
                var seen = Volatile.Read(ref _published); var now = _clock.GetUtcNow();
                if (owner is not null && seen?.Owner == owner && now >= seen.At &&
                    now - seen.At <= TimeSpan.FromSeconds(10) && ReadMode() == mode) return seen.View;
                return View(source is null ? "unselected" : source.ListeningEnabled == false ? "stopped" :
                    owner is null ? "needsIdentity" : source.ListeningEnabled is null ? "choiceRequired" : "waiting", source);
            }
            catch (LocalFirstUseException) { return new("unavailable"); }
        }
    }

    internal LocalGameLogView ApplyListening(string sourceKey, bool enabled)
    {
        using var work = _work.Enter(default);
        if (work is null) throw new LocalFirstUseException("firstUse.context_changed");
        lock (_gate)
        {
            var mode = ReadMode();
            if (!mode.Active || mode.Generation < 0) throw new LocalFirstUseException("firstUse.context_changed");
            var old = store.Read(); var source = Selected(old);
            if (source is null || source.SourceKey != sourceKey) throw new LocalFirstUseException("firstUse.source_changed");
            store.SetListening(old.Revision, Op(), sourceKey, enabled,
                () => ReadMode() == mode && Selected(store.Read()) == source);
            Suspend(); Sample();
            var saved = store.Read();
            if (saved.SelectedSourceKey != sourceKey || Selected(saved)?.ListeningEnabled != enabled || ReadMode() != mode)
                throw new LocalFirstUseException("firstUse.context_changed");
            return Current;
        }
    }

    // Account settings only. This reader never installs a profile, publishes
    // presence, or drives recording, including when no identity was confirmed.
    internal LocalGameLogView ReadStatus(CancellationToken token)
    {
        using var work = _work.Enter(token);
        if (work is null) return new("unavailable");
        lock (_gate)
        {
            work.Token.ThrowIfCancellationRequested();
            var mode = ReadMode();
            if (mode.Generation < 0) return new("unavailable");
            var snapshot = store.Read();
            var source = Selected(snapshot);
            SyncAutoSource(source);
            if (source is null) return new("unselected");
            // Report the same selected-source/profile gate used by the sampler;
            // recognizing a Handle in the status reader alone is not confirmation.
            var identityConfirmed = Resolve(snapshot, mode.Generation) is not null;
            if (source.ListeningEnabled == false)
                return View("stopped", source) with { IdentityConfirmed = identityConfirmed };
            var process = _probe();
            var now = _clock.GetUtcNow();
            if (_statusSource != source)
            {
                _statusReader.Reset();
                _statusSource = source;
            }
            if (!FreshGameEvidenceReader.Matches(process, source.LogPath, now))
            {
                _statusReader.Reset();
                return View(process.State == "notRunning" ? "notRunning" :
                    process.State == "unknown" ? "processUnknown" : "otherSource", source, now)
                    with { IdentityConfirmed = identityConfirmed };
            }
            var observation = _statusReader.ReadCurrent(source.LogPath, process, now);
            work.Token.ThrowIfCancellationRequested();
            if (_probe() != process || ReadMode() != mode || Selected(store.Read()) != source)
            {
                _statusReader.Reset();
                return new("unavailable");
            }
            return View(observation.State == "identified" ? "ready" : observation.State, source, now,
                observation.Handle, observation.State == "identified" ? _statusReader.SessionSnapshot(now) : null)
                with { IdentityConfirmed = identityConfirmed };
        }
    }

    internal void Suspend()
    {
        lock (_gate) { Volatile.Write(ref _published, null); _readerOwner = null; _reader.Reset(); _statistics?.Suspend(); }
    }

    // Called by the owning sampler; elapsed ticks do not queue behind IO/commands.
    internal void Sample()
    {
        using var work = _work.Enter(default);
        if (work is null) return;
        if (!Monitor.TryEnter(_gate)) return;
        try
        {
            var mode = ReadMode();
            if (!mode.Active || mode.Generation < 0) { Suspend(); return; }
            var before = store.Read(); var source = Selected(before); var owner = Resolve(before, mode.Generation);
            SyncAutoSource(source);
            if (owner is null && source is { ConfirmedProfileId: null } && source.ListeningEnabled != false &&
                _autoConfirm is { } autoConfirm)
            {
                var at = _clock.GetUtcNow();
                if (FreshGameEvidenceReader.Matches(_probe(), source.LogPath, at) && TryBeginAutoAttempt(source, at))
                {
                    var result = autoConfirm(source.SourceKey, work.Token);
                    var saved = store.Read();
                    var selected = Selected(saved);
                    SyncAutoSource(selected);
                    if (ReadMode() != mode || selected is null || selected.SourceKey != source.SourceKey) { Suspend(); return; }
                    before = saved; source = selected; owner = Resolve(saved, mode.Generation);
                    lock (_autoStateGate)
                    {
                        if (_autoSourceKey == source.SourceKey)
                            _identityBlocked = !result.Confirmed && owner is null && result.BlockedReason is ("handleChanged" or "confirmRequired")
                                ? result.BlockedReason : null;
                    }
                }
            }
            if (owner != _readerOwner) { _reader.Reset(); _readerOwner = owner; Volatile.Write(ref _published, null); }
            if (owner is null || source!.ListeningEnabled != true) { Suspend(); return; }
            var process = _probe(); var now = _clock.GetUtcNow();
            if (!FreshGameEvidenceReader.Matches(process, source.LogPath, now))
            {
                _reader.Reset();
                Publish(process.State == "notRunning" ? "notRunning" : process.State == "unknown" ? "processUnknown" : "otherSource",
                    owner, mode, now); return;
            }
            var observation = _reader.ReadCurrent(source.LogPath, process, now);
            var after = _probe();
            if (after != process || ReadMode() != mode || Resolve(store.Read(), mode.Generation) != owner || _clock.GetUtcNow() < now)
            { Suspend(); return; }
            if (observation.State == "ambiguous" || observation.State == "identified" &&
                !owner.Profile.Handle.Equals(observation.Handle, StringComparison.OrdinalIgnoreCase))
            {
                // Keep all profiles/data. This selected source no longer activates
                // the old Handle; explicit rechecking/confirmation must choose again.
                store.InvalidateSourceIdentity(before.Revision, Op(), source.SourceKey,
                    () => ReadMode() == mode && Resolve(store.Read(), mode.Generation) == owner && _probe() == process);
                Suspend(); return;
            }
            Publish(observation.State == "identified" ? "ready" : observation.State, owner, mode, now,
                observation.State == "identified" ? _reader.SessionSnapshot(now) : null);
        }
        catch (Exception error) when (error is LocalFirstUseException or IOException or UnauthorizedAccessException or
            InvalidOperationException or ArgumentException or NotSupportedException or System.Security.SecurityException)
        { Suspend(); }
        finally { Monitor.Exit(_gate); if (!_work.IsClosed) _statistics?.Sample(); }
    }

    internal async Task RetireAsync()
    {
        await _work.Close().ConfigureAwait(false);
        Suspend();
    }

    private void Publish(string state, Owner owner, (bool Active, long Generation) mode, DateTimeOffset at,
        GameLogSessionSnapshot? session = null)
    {
        if (ReadMode() != mode || Resolve(store.Read(), mode.Generation) != owner) { Suspend(); return; }
        Volatile.Write(ref _published, new(owner, View(state, owner.Source, at,
            state == "ready" ? owner.Profile.Handle : null, session), at));
    }
    private void SyncAutoSource(LocalFirstUseSource? source)
    {
        lock (_autoStateGate)
        {
            if (_autoSourceKey != source?.SourceKey)
            {
                _autoSourceKey = source?.SourceKey;
                _autoAttemptAt = null;
                _identityBlocked = null;
            }
            if (source?.ConfirmedProfileId is not null) _identityBlocked = null;
        }
    }

    private bool TryBeginAutoAttempt(LocalFirstUseSource source, DateTimeOffset at)
    {
        lock (_autoStateGate)
        {
            SyncAutoSource(source);
            if (_autoAttemptAt is { } previous && at - previous < TimeSpan.FromSeconds(15)) return false;
            _autoAttemptAt = at;
            _identityBlocked = null;
            return true;
        }
    }

    private LocalGameLogView View(string state, LocalFirstUseSource? source, DateTimeOffset? at = null,
        string? handle = null, GameLogSessionSnapshot? session = null)
    {
        lock (_autoStateGate)
        {
            SyncAutoSource(source);
            return new(state, source?.SourceKey, source?.Version, source?.ListeningEnabled, at, handle, session,
                LocalIdentityBlocked: _identityBlocked);
        }
    }
    private static Owner? Resolve(LocalFirstUseSnapshot snapshot, long generation)
    {
        var source = Selected(snapshot);
        var profile = snapshot.Profiles.SingleOrDefault(p => p.Id == source?.ConfirmedProfileId);
        return source is not null && profile is not null && !source.NeedsFreshGameEvidence &&
            snapshot.ActiveProfileId == profile.Id ? new(generation, source, profile) : null;
    }
    private static LocalFirstUseSource? Selected(LocalFirstUseSnapshot snapshot) =>
        snapshot.Sources.SingleOrDefault(s => s.SourceKey == snapshot.SelectedSourceKey);
    private static string Op() => Guid.NewGuid().ToString("N");
    private (bool Active, long Generation) ReadMode()
    {
        if (_work.IsClosed) return (false, -1);
        try
        {
            var mode = localMode();
            return _work.IsClosed ? (false, -1) : mode;
        }
        catch { throw new LocalFirstUseException("firstUse.context_changed"); }
    }
}

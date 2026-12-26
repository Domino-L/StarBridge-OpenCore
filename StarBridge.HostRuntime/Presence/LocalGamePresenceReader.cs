namespace StarBridge.HostRuntime.Presence;

public sealed record LocalGamePresenceSnapshot(int SchemaVersion, string State, string? Version = null);
public sealed record LocalGameProcessObservation(bool Running, string? Version = null);

/// <summary>Local process observation with an optional borrowed event journal.
/// No login, network publication, new poller or playtime recording.</summary>
public sealed class LocalGamePresenceReader : IDisposable
{
    private readonly Func<LocalGameProcessObservation?> _probe;
    private readonly object _sync = new();
    private readonly Support.LocalGameEventJournal? _journal;
    private bool _disposed;
    private readonly Func<string?>? _trustedVersion;
    private readonly TimeProvider _time;
    private bool _running;
    private string? _version;
    private DateTimeOffset? _missingSince;
    private readonly Func<GameProcessSession>? _process;
    private GameProcessSession? _displaySession;
    private CheckedGameLogAccess.FileStamp? _lastLog;
    private bool _written;

    public LocalGamePresenceReader(Func<bool?>? probe = null, TimeProvider? time = null,
        Func<string?>? trustedVersion = null, Support.LocalGameEventJournal? journal = null)
    {
        if (probe is null) _process = GameLogIdentityReader.Probe;
        _probe = probe is null ? () => Probe(false) : () => probe() is { } running ? new(running) : null;
        _time = time ?? TimeProvider.System;
        _trustedVersion = trustedVersion;
        _journal = journal;
    }
    public LocalGamePresenceReader(Func<LocalGameProcessObservation?> probe, TimeProvider? time = null,
        Func<string?>? trustedVersion = null, Support.LocalGameEventJournal? journal = null)
    {
        _probe = probe ?? throw new ArgumentNullException(nameof(probe));
        _time = time ?? TimeProvider.System;
        _trustedVersion = trustedVersion;
        _journal = journal;
    }

    /// <summary>One-shot notification gate. Does not advance session debounce or
    /// write the event journal: sparse notification reads are not a polling clock.</summary>
    public string ReadCurrentState()
    {
        lock (_sync)
        {
            if (_disposed) return "unknown";
            try { return _probe() is { } observed ? observed.Running ? "running" : "notRunning" : "unknown"; }
            catch { return "unknown"; }
        }
    }

    internal LocalGamePresenceReader(Func<GameProcessSession> process, TimeProvider time)
        : this(time: time) => _process = process;

    public LocalGamePresenceSnapshot Read() => Read(false);

    internal LocalGamePresenceSnapshot ReadForDisplay() => Read(true);

    private LocalGamePresenceSnapshot Read(bool display)
    {
        lock (_sync)
        {
            if (_disposed) return new(1, "unknown");
            var clearRevision = _journal?.ClearRevision;
            LocalGameProcessObservation? observed;
            try { observed = display && _process is not null ? Probe(true) : _probe(); }
            catch { observed = null; }
            if (observed is null)
            {
                // Unknown must not turn the previous positive observation into a
                // stop/start pair. A new run of negative observations is required.
                _version = null;
                _missingSince = null;
                return new(1, "unknown");
            }
            var now = _time.GetUtcNow();
            var wasRunning = _running;
            if (observed.Running)
            {
                _running = true;
                string? version;
                try { version = _trustedVersion is null ? observed.Version : _trustedVersion(); }
                catch { version = null; }
                _version = GameLogLocator.ValidChannel(version) ? version : null;
                _missingSince = null;
            }
            else if (_running)
            {
                if (_missingSince is null || _missingSince > now) _missingSince = now;
                // Same existing WPF-compatible 10-second exit confirmation.
                if (now - _missingSince >= TimeSpan.FromSeconds(10))
                {
                    _running = false;
                    _version = null;
                    _missingSince = null;
                }
            }
            if (wasRunning != _running && _journal is not null)
            {
                // A history error cannot turn a confirmed process observation into unknown.
                // Journal owns persistence errors, lifetime and the clear/append lock.
                try
                {
                    _journal.RecordProcess(_running, now, clearRevision);
                }
                catch { }
            }
            // The journal and overlay still track the process with their original exit grace.
            if (display && _process is not null && (!observed.Running || !_written))
                return new(1, "notRunning");
            return new(1, _running ? "running" : "notRunning", _running ? _version : null);
        }
    }

    public void Dispose()
    {
        lock (_sync) { _disposed = true; _missingSince = null; _version = null; }
        // The Native Host owns the journal. Disposing observation never emits an exit.
    }

    private LocalGameProcessObservation? Probe(bool display)
    {
        var process = _process!();
        if (display && process != _displaySession)
        {
            _displaySession = process;
            _lastLog = null;
            _written = false;
        }
        if (process.State == "notRunning") return new(false);
        if (process.State != "running" || process.LogPath is null) return null;
        var version = GameLogLocator.ChannelOf(process.LogPath);
        if (version is null) return null;
        try
        {
            var path = GameLogIdentityReader.ValidatePath(process.LogPath);
            using var log = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            if (display) ObserveWrite(process, CheckedGameLogAccess.Describe(log.SafeFileHandle, path));
            else _ = log.Length;
            return new(true, version);
        }
        catch { return null; }
    }

    private void ObserveWrite(GameProcessSession process, CheckedGameLogAccess.FileStamp log)
    {
        // An open writer can defer the Windows last-write stamp. Growth of the same
        // file between two samples of this process also proves a current write.
        var sameFile = _lastLog is { } prior && prior.Volume == log.Volume &&
            prior.IndexHigh == log.IndexHigh && prior.IndexLow == log.IndexLow &&
            prior.Created == log.Created;
        _written = process.StartedAt is { } start && log.Length > 0 &&
            (log.Write >= start.ToFileTime() ||
             sameFile && (_written || log.Length > _lastLog!.Length));
        _lastLog = log;
    }
}

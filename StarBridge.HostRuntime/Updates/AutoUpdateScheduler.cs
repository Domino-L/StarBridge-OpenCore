using System.Net.NetworkInformation;
using System.Reflection;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Updates;

public sealed partial class AutoUpdateScheduler : IAsyncDisposable
{
    private static readonly TimeSpan StartupDelay = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan CheckInterval = TimeSpan.FromHours(6);
    private static readonly TimeSpan ActiveCheckInterval = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(30);
    private readonly object _gate = new();
    private readonly CancellationTokenSource _lifetime = new();
    private readonly DeviceNetworkAdmission _network;
    private readonly string _dataRoot;
    private readonly string _currentVersion;
    private readonly string _platform;
    private readonly FlutterUpdateMirror[] _mirrors;
    private readonly IReadOnlyDictionary<string, string> _keys;
    private readonly AutoUpdateStore _store;
    private readonly HttpClient _manifestHttp;
    private readonly HttpClient _downloadHttp;
    private readonly AutoUpdateDownloader _downloader;
    private readonly FlutterDeltaUpdates _delta;
    private readonly Action<IReadOnlyList<string>> _markCurrentBlocked;
    private readonly IApplicationUpdateSource _legacy;
    private readonly Func<bool?> _domestic;
    private readonly Func<GameNetworkObservation> _observeGame;
    private readonly Func<long> _freeBytes;
    private readonly Func<DateTimeOffset> _now;
    private readonly Action<string> _diagnostic;
    private AutoUpdateSnapshot _snapshot;
    private CancellationTokenSource? _checkCancellation;
    private Transfer? _transfer;
    private Task? _loop;
    private bool _retry;
    // The release of this channel that a check by hand would offer now, whatever the state shows.
    private string? _installable;
    // Moves when the channel or the known answer changes, so a slower check by hand sees it is late.
    private long _newsVersion;
    private bool _gameDeferred;
    private bool _disposed;
    private bool _storageUnsafe;
    private long? _lastProgressTick;
    private readonly SemaphoreSlim _checkLock = new(1);

    internal event Action<AutoUpdateSnapshot>? Changed;

    public static AutoUpdateScheduler Create(Assembly assembly, string dataRoot, string currentVersion,
        string platform, DeviceNetworkAdmission network, Func<bool?> domestic)
    {
        var keys = FlutterReleaseUpdateSource.ReadTrustedKeysV3();
        return new AutoUpdateScheduler(dataRoot, currentVersion, platform, FlutterReleaseUpdateSource.ReadManifestUrlsV3(assembly),
            keys, network, FlutterReleaseUpdateSource.CreateTransport(),
            FlutterReleaseUpdateSource.CreateTransport(),
            beforeSend => FlutterReleaseUpdateSource.FromRelease(assembly, currentVersion, platform,
                domestic, () => new GameGuard(FlutterReleaseUpdateSource.CreateTransport(), beforeSend), dataRoot),
            domestic, SharedGameProcesses.ObserveForNetwork, () => FreeBytes(dataRoot),
            FlutterInstallerPublisherVerifier.VerifyAsync) { _serviceStore = new(dataRoot, currentVersion, keys) };
    }

    internal AutoUpdateScheduler(string dataRoot, string currentVersion, string platform, FlutterUpdateMirror[] mirrors,
        IReadOnlyDictionary<string, string> keys, DeviceNetworkAdmission network, HttpMessageHandler manifestTransport,
        HttpMessageHandler downloadTransport, Func<Action, IApplicationUpdateSource> legacy,
        Func<bool?> domestic, Func<GameNetworkObservation> observeGame, Func<long> freeBytes,
        Func<string, string, CancellationToken, Task> verifyPublisher, Func<DateTimeOffset>? now = null,
        Action<string>? diagnostic = null, Action<IReadOnlyList<string>>? markCurrentBlocked = null)
    {
        _dataRoot = dataRoot;
        _currentVersion = currentVersion;
        _platform = platform;
        _mirrors = mirrors;
        _keys = keys;
        _network = network;
        _observeGame = observeGame;
        _freeBytes = freeBytes;
        _now = now ?? (() => DateTimeOffset.UtcNow);
        _domestic = domestic;
        _diagnostic = diagnostic ?? AutoUpdateDiagnostics.Write;
        _store = new(dataRoot, _diagnostic);
        _markCurrentBlocked = markCurrentBlocked ?? (versions => _store.MarkCurrentBlocked(versions));
        var preferences = _store.ReadState();
        _snapshot = new(preferences.Enabled, preferences.TestChannel, preferences.Enabled ? "idle" : "disabled");
        _snapshot = WithServiceStatus(_snapshot, preferences);
        try
        {
            _store.ValidateDirectories();
            if (!preferences.Enabled) _store.RevokeReady(null);
        }
        catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error))
        {
            DisableUnsafeStorage(error);
            _diagnostic($"step=storage {AutoUpdateDiagnostics.Failure(error)}");
        }
        if (!_storageUnsafe && preferences.Failures.Count > 0)
        {
            try { _store.UpdateState(state => { state.Failures.Clear(); return state; }); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or InvalidDataException)
            { _diagnostic($"step=reset-failures {AutoUpdateDiagnostics.Failure(error)}"); }
        }
        _manifestHttp = new(new GameGuard(manifestTransport, BeforeSend)) { Timeout = Timeout.InfiniteTimeSpan };
        _downloadHttp = new(new GameGuard(downloadTransport, BeforeSend)) { Timeout = Timeout.InfiniteTimeSpan };
        _downloader = new(_store, _downloadHttp, verifyPublisher, _diagnostic);
        _delta = new(_store, _manifestHttp, _keys);
        _legacy = legacy(BeforeSend);
        RelayServicePolicy.Current.MigrationChanged += MigrationChanged;
    }

    public void Start()
    {
        lock (_gate)
        {
            if (_disposed || _storageUnsafe || _loop is not null) return;
            NetworkChange.NetworkAvailabilityChanged += NetworkChanged;
            _loop = Task.Run(RunAsync);
        }
    }

    internal AutoUpdateSnapshot Snapshot { get { lock (_gate) return WithAvailability(_snapshot); } }

    internal AutoUpdateSnapshot SetPreferences(bool? enabled, bool? testChannel)
    {
        lock (_gate)
        {
            if (_disposed) throw new InvalidOperationException();
            if ((enabled ?? _snapshot.Enabled) == _snapshot.Enabled &&
                (testChannel ?? _snapshot.TestChannel) == _snapshot.TestChannel) return _snapshot;
            if (_storageUnsafe) return _snapshot;
            AutoUpdatePreferences preferences;
            try
            {
                preferences = _store.UpdateState(state => state with
                {
                    Enabled = enabled ?? state.Enabled,
                    TestChannel = testChannel ?? state.TestChannel
                });
            }
            catch (InvalidDataException error) when (DisableUnsafeStorage(error))
            {
                _diagnostic($"step=storage {AutoUpdateDiagnostics.Failure(error)}");
                return _snapshot;
            }
            _checkCancellation?.Cancel();
            _transfer?.Cancel();
            _gameDeferred = false;
            if (preferences.TestChannel != _snapshot.TestChannel) Learn(null);
            // Off as well: the notice of a newer release must not wait for the next regular check.
            _retry = true;
            Publish(WithServiceStatus(new(preferences.Enabled, preferences.TestChannel,
                preferences.Enabled ? "idle" : "disabled", preferences.Enabled ? null : _installable), preferences));
            if (!preferences.Enabled) _store.RevokeReady(null);
            return _snapshot;
        }
    }

    /// <summary>With updates off this snapshot is what the notice follows, so it also has to know what
    /// a check by hand found; only then can a later check take the release back.</summary>
    /// <returns>False when the channel or the known answer changed since <paramref name="since"/>.</returns>
    internal bool NoteManualCheck(ApplicationUpdateCheck result, long since)
    {
        lock (_gate)
        {
            if (since != _newsVersion) return false;
            if (_disposed || result.Status is not ("available" or "up-to-date")) return true;
            _installable = result.Status == "available" ? result.Version : null;
            if (_snapshot is { Enabled: false, State: "disabled" }) SetState("disabled", _installable);
            else Publish(_snapshot);
            return true;
        }
    }

    internal long NewsVersion { get { lock (_gate) return _newsVersion; } }

    private void Learn(string? installable)
    {
        _installable = installable;
        _newsVersion++;
    }

    private async Task RunAsync()
    {
        var lastTick = _now();
        var due = lastTick + StartupDelay;
        var firstCheck = true;
        DateTimeOffset? lastCheck = null;
        var wasOnline = NetworkAvailable();
        Task? check = null;
        using var timer = new PeriodicTimer(PollInterval);
        try
        {
            while (await timer.WaitForNextTickAsync(_lifetime.Token))
            {
                var now = _now();
                var woke = now - lastTick >= PollInterval + TimeSpan.FromSeconds(5) || now < lastTick;
                lastTick = now;
                var online = NetworkAvailable();
                ObserveGame();
                lock (_gate)
                {
                    if ((!wasOnline && online) || woke) _retry = true;
                    if (wasOnline && !online)
                    {
                        _checkCancellation?.Cancel();
                        _transfer?.Cancel();
                        if (_snapshot.State is "checking" or "downloading") SetState("idle");
                    }
                    wasOnline = online;
                    var activeDue = _transfer?.IsActive == true &&
                        now - lastCheck >= ActiveCheckInterval;
                    if (_disposed || _storageUnsafe || !online || (firstCheck && now < due && !woke) ||
                        check is { IsCompleted: false } || (!activeDue && !_retry && now < due)) continue;
                    if (GameBlocksNetwork())
                    {
                        _gameDeferred = true;
                        _retry = true;
                        PauseForGame();
                        continue;
                    }
                    _retry = false;
                    firstCheck = false;
                    if (now >= due || woke) due = now + CheckInterval;
                    lastCheck = now;
                    check = Task.Run(CheckOnceAsync);
                }
            }
        }
        catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { }
        finally { if (check is not null) await check; }
    }

    private bool NetworkAvailable()
    {
        try { if (!NetworkInterface.GetIsNetworkAvailable()) return false; }
        catch (NetworkInformationException) { return false; }
        using var lease = _network.Enter();
        return lease?.IsCurrent == true;
    }

    private void NetworkChanged(object? sender, NetworkAvailabilityEventArgs args)
    {
        if (!args.IsAvailable) return;
        lock (_gate) if (!_disposed) _retry = true;
    }

    internal void ObserveGame()
    {
        lock (_gate)
        {
            if (_disposed || _storageUnsafe) return;
            var blocked = GameBlocksNetwork();
            if (blocked && (_checkCancellation is not null || _transfer?.IsActive == true))
                DeferForGame();
            else if (_gameDeferred && !blocked)
            {
                _gameDeferred = false;
                _retry = true;
            }
        }
    }

    private void BeforeSend()
    {
        try { _store.ValidateDirectories(); }
        catch (InvalidDataException error)
        {
            lock (_gate)
                if (!_disposed && DisableUnsafeStorage(error))
                    _diagnostic($"step=storage {AutoUpdateDiagnostics.Failure(error)}");
            throw;
        }
        if (!GameBlocksNetwork()) return;
        lock (_gate)
            if (!_disposed && !_storageUnsafe) DeferForGame();
        throw new OperationCanceledException("auto-update-game-running");
    }

    private bool GameBlocksNetwork()
    {
        try { return _observeGame() != GameNetworkObservation.NotRunning; }
        catch (Exception error) when (error is IOException or InvalidOperationException or
            System.ComponentModel.Win32Exception or UnauthorizedAccessException or NotSupportedException)
        { return true; }
    }

    private void DeferForGame()
    {
        _gameDeferred = true;
        _checkCancellation?.Cancel();
        _transfer?.Cancel();
        PauseForGame();
    }

    // The game state is shown as an offer, so it must not carry a release that is paused.
    private void PauseForGame()
    {
        if (_snapshot.Enabled) SetState("pausedForGame", _snapshot.State == "paused" ? null : _snapshot.Version);
    }

    private bool DisableUnsafeStorage(Exception error)
    {
        if (error is not InvalidDataException || error.Message != "unsafe-auto-update-directory") return false;
        _storageUnsafe = true;
        _checkCancellation?.Cancel();
        _transfer?.Cancel();
        SetState("failed");
        return true;
    }

    internal async Task CheckOnceAsync()
    {
        if (!await _checkLock.WaitAsync(0)) return;
        CancellationTokenSource? round = null;
        DeviceNetworkAdmission.Lease? lease = null;
        try
        {
            AutoUpdatePreferences state;
            lock (_gate)
            {
                if (_disposed || _storageUnsafe) return;
                _store.ValidateDirectories();
                if (GameBlocksNetwork())
                {
                    _gameDeferred = true;
                    PauseForGame();
                    return;
                }
                lease = _network.Enter(_lifetime.Token);
                if (lease is null) return;
                round = _checkCancellation = CancellationTokenSource.CreateLinkedTokenSource(lease.Token);
                round.CancelAfter(UpdateTimeBudget.Check);
                state = _store.ReadStateForCheck();
                if (_snapshot.Enabled && _transfer?.IsActive != true) SetState("checking");
            }
            {
                var token = round.Token;
                var domestic = _domestic();
                QueueServiceRefresh(domestic);
                var outdated = false;
                var result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(_manifestHttp, _mirrors,
                    domestic, _platform, _keys, token, accept: manifest =>
                    {
                        var decision = Decide(manifest, state);
                        if (IsFresh(decision))
                            return true;
                        outdated |= decision.Status == FlutterAutoUpdateStatus.Replayed;
                        _diagnostic($"step=manifest result={decision.Status}");
                        return false;
                    });
                foreach (var detail in result.Diagnostics) _diagnostic(detail);
                if (result.Manifest is { } accepted)
                {
                    lock (_gate)
                    {
                        token.ThrowIfCancellationRequested();
                        lease.RequireCurrent();
                        var acceptedDecision = Decide(accepted, _store.ReadStateForCheck());
                        if (!IsFresh(acceptedDecision))
                        {
                            if (_snapshot.Enabled && _transfer?.IsActive != true) SetState("idle");
                            return;
                        }
                        var release = _snapshot.Enabled && acceptedDecision.Status == FlutterAutoUpdateStatus.AutoEligible
                            ? acceptedDecision.Release : null;
                        if (_transfer?.IsActive == true && (release is null || !_transfer.Matches(release)))
                            _transfer.Cancel();
                        if (!_store.AcceptManifest(accepted.ReadIssuedAt(), accepted.PayloadSha256(), release,
                            _currentVersion, acceptedDecision.CurrentIsBlocked))
                        {
                            // A check by hand accepted a newer one in between; that one is read next.
                            _retry = true;
                            if (_snapshot.Enabled && _transfer?.IsActive != true) SetState("idle");
                            return;
                        }
                        _markCurrentBlocked(accepted.BlockedVersions);
                        Publish(WithServiceStatus(_snapshot, _store.ReadStateForCheck()));
                        // A check by hand does not take a manifest from the future, so it is no news for the notice either.
                        var usableByHand = FlutterInstallerUpdateSource.UsableByHand(accepted, _now());
                        // Rollout and the oldest automatic version do not stop an install by hand; a paused or blocked
                        // release does (FlutterAutoUpdateDecision.InstallableByHand).
                        if (usableByHand) Learn(acceptedDecision.Status is FlutterAutoUpdateStatus.UpToDate or
                            FlutterAutoUpdateStatus.Paused or FlutterAutoUpdateStatus.Blocked
                            ? null : acceptedDecision.Release?.Version);
                        if (_snapshot.Enabled) ApplyDecision(acceptedDecision, result.ManifestBytes!, domestic);
                        // Updates are off: only name the release. It is never fetched from here.
                        else SetState("disabled", _installable);
                    }
                }
                else if (outdated)
                {
                    // The older feeds beside an outdated manifest may still offer what the newer one took
                    // back. What is known stays until a current manifest can be read.
                    lock (_gate)
                    {
                        token.ThrowIfCancellationRequested();
                        lease.RequireCurrent();
                        if (_snapshot.Enabled && _snapshot.State == "checking") SetState("idle");
                    }
                }
                else
                {
                    var legacy = await _legacy.CheckForUpdateAsync(token);
                    lock (_gate)
                    {
                        token.ThrowIfCancellationRequested();
                        lease.RequireCurrent();
                        // A version this computer had to roll back is not advertised again.
                        if (legacy.Status is "available" or "up-to-date")
                            Learn(legacy.Version is { } offered &&
                                _store.ReadStateForCheck().BlockedVersions.Any(value => SameVersion(value, offered)) ? null : legacy.Version);
                        if (!_snapshot.Enabled) SetState("disabled", _installable);
                        else if (_transfer?.IsActive != true)
                        {
                            if (legacy is { Status: "available", Version: not null }) SetState("notifyOnly", legacy.Version);
                            else SetState("idle");
                        }
                    }
                }
                await ReadServiceNoticeAsync(domestic, token, lease);
            }
        }
        catch (OperationCanceledException) when (round?.IsCancellationRequested == true || _lifetime.IsCancellationRequested)
        {
            lock (_gate)
                if (!_disposed && _snapshot.Enabled && _snapshot.State == "checking") SetState("idle");
        }
        catch (Exception error)
        {
            _diagnostic($"step=check {AutoUpdateDiagnostics.Failure(error)}");
            lock (_gate)
                if (!_disposed && !DisableUnsafeStorage(error) && _snapshot.Enabled &&
                    round?.IsCancellationRequested != true && _transfer?.IsActive != true &&
                    // A finished download is kept: its package is verified and stored, and a later optional step failing must not discard it.
                    _snapshot.State != "ready") SetState("failed");
        }
        finally
        {
            lease?.Dispose();
            lock (_gate)
            {
                _checkCancellation = null;
                round?.Dispose();
            }
            _checkLock.Release();
        }
    }

    private FlutterAutoUpdateDecision Decide(FlutterInstallerManifestV3 manifest, AutoUpdatePreferences state)
    {
        var channel = state.TestChannel ? FlutterUpdateChannel.Test : FlutterUpdateChannel.Stable;
        var release = FlutterAutoUpdateDecision.SelectRelease(manifest, state.TestChannel);
        var bucket = FlutterAutoUpdateDecision.InstallBucket(
            AutoUpdateInstallIdentity.ReadOrCreateChecked(_dataRoot, _diagnostic), release.Version);
        return FlutterAutoUpdateDecision.Decide(manifest, _currentVersion, channel, bucket, state.BlockedVersions,
            state.LastSeenIssuedAt, state.LastSeenPayloadSha256, _now());
    }

    private static bool IsFresh(FlutterAutoUpdateDecision decision) =>
        decision.Status is not (FlutterAutoUpdateStatus.Replayed or FlutterAutoUpdateStatus.FromFuture);

    private void ApplyDecision(FlutterAutoUpdateDecision decision, byte[] manifest, bool? domestic)
    {
        if (decision.Status != FlutterAutoUpdateStatus.AutoEligible || decision.Release is not { } release)
        {
            SetState(decision.Status == FlutterAutoUpdateStatus.Paused ? "paused" : "idle",
                decision.Status == FlutterAutoUpdateStatus.Paused ? decision.Release?.Version : null);
            return;
        }
        var previous = _transfer;
        if (previous?.IsActive == true)
        {
            previous.Manifest = manifest;
            return;
        }
        var preferences = _store.ReadStateForCheck();
        if (preferences.Failures.GetValueOrDefault(release.Version) >= 3)
        {
            SetState("failed", release.Version);
            return;
        }
        var transfer = new Transfer(release, manifest, CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token));
        _transfer = transfer;
        SetState("downloading", release.Version);
        transfer.Work = Task.Run(() => DownloadAsync(transfer, previous?.Work, domestic));
    }

    private async Task DownloadAsync(Transfer transfer, Task? previous, bool? domestic)
    {
        var release = transfer.Release;
        var totalBytes = release.DownloadBytes;
        var cancellation = transfer.Cancellation.Token;
        try
        {
            if (previous is not null) await previous;
            using var lease = _network.Enter(cancellation);
            if (lease is null) { Finish("idle"); return; }
            using var token = CancellationTokenSource.CreateLinkedTokenSource(cancellation, lease.Token);
            BeforeSend();
            var delta = await _delta.ReadAsync(release, _mirrors, domestic, _now(), token.Token);
            var selection = await _delta.SelectAsync(release, delta, _currentVersion, null, _freeBytes, token.Token);
            // Block the selected package, not every package for this version.
            // A new patch or a republished full package has a distinct identity.
            if (_store.ReadStateForCheck().SilentInstallFailures.Contains(
                AutoUpdateStore.PackageKey(release.Version, selection.Release.DownloadSha256))) {
                Finish("failed", clearReady: true); return;
            }
            using var prepared = await _delta.PrepareAsync(_downloader, selection, release, domestic, _freeBytes, Progress, token.Token,
                selected => totalBytes = selected.DownloadBytes);
            var package = prepared.File;
            var downloaded = prepared.Selection.Release;
            lock (_gate)
            {
                if (!IsCurrent()) return;
                token.Token.ThrowIfCancellationRequested();
                lease.RequireCurrent();
                var preferences = _store.ReadStateForCheck();
                if (preferences.BlockedVersions.Any(version => SameVersion(version, release.Version)) ||
                    preferences.SilentInstallFailures.Contains(AutoUpdateStore.PackageKey(release.Version, downloaded.DownloadSha256)))
                {
                    _store.RevokeReady(release);
                    SetState("idle");
                    return;
                }
                _store.UpdateState(state => { state.Failures.Remove(release.Version); return state; });
                _store.WriteReady(new(release.Version, downloaded.DownloadSha256, downloaded.DownloadBytes,
                    package.Name, Convert.ToBase64String(transfer.Manifest), _now(), Patch: prepared.Selection.Patch), package);
                SetState("ready", release.Version);
            }
        }
        catch (AutoUpdateLowDiskException) { Finish("lowDisk", clearReady: true); }
        catch (OperationCanceledException) { Finish("idle"); }
        catch (Exception error)
        {
            _diagnostic($"step=download {AutoUpdateDiagnostics.Failure(error)}");
            lock (_gate)
            {
                if (!IsCurrent() || DisableUnsafeStorage(error)) return;
                try { ClearReadyForRelease(); }
                catch (Exception storeError) { _diagnostic($"step=ready {AutoUpdateDiagnostics.Failure(storeError)}"); }
                try
                {
                    _store.UpdateState(state =>
                    {
                        state.Failures[release.Version] = Math.Min(3, state.Failures.GetValueOrDefault(release.Version) + 1);
                        return state;
                    });
                }
                catch (Exception storeError) { _diagnostic($"step=failures {AutoUpdateDiagnostics.Failure(storeError)}"); }
                SetState("failed", release.Version);
            }
        }
        finally
        {
            lock (_gate)
            {
                // A retiring worker must stay visible to the next worker until its file handles are closed.
                transfer.Retire();
            }
        }

        bool IsCurrent() => !_disposed && ReferenceEquals(_transfer, transfer) && !cancellation.IsCancellationRequested;
        void Finish(string state, bool clearReady = false)
        {
            lock (_gate)
            {
                if (!IsCurrent()) return;
                if (clearReady)
                {
                    try { ClearReadyForRelease(); }
                    catch (Exception error) { _diagnostic($"step=ready {AutoUpdateDiagnostics.Failure(error)}"); }
                }
                SetState(state, release.Version);
            }
        }
        void ClearReadyForRelease() => _store.RevokeReady(release);
        void Progress(long bytes)
        {
            lock (_gate)
            {
                if (!IsCurrent()) return;
                var tick = Environment.TickCount64;
                if (_lastProgressTick is long last && tick - last < 1000) return;
                _lastProgressTick = tick;
                SetState("downloading", release.Version, (double)bytes / totalBytes);
            }
        }
    }

    private static bool SameVersion(string value, string expected)
    {
        try { return ApplicationUpdateVersion.Parse(value) == ApplicationUpdateVersion.Parse(expected); }
        catch (Exception error) when (error is InvalidDataException or ArgumentException) { return false; }
    }

    internal Task WaitForDownloadAsync()
    {
        lock (_gate) return _transfer?.Work ?? Task.CompletedTask;
    }

    private void SetState(string state, string? version = null, double? progress = null) =>
        Publish(_snapshot with { State = state, Version = version, Progress = progress });

    private void Publish(AutoUpdateSnapshot snapshot)
    {
        snapshot = snapshot with { ManualInstallable = _installable is not null };
        if (_snapshot == snapshot) return;
        _snapshot = snapshot;
        Changed?.Invoke(WithAvailability(snapshot));
    }

    private static long FreeBytes(string dataRoot) =>
        new DriveInfo(Path.GetPathRoot(Path.GetFullPath(dataRoot))!).AvailableFreeSpace;

    public async ValueTask DisposeAsync()
    {
        Task? loop;
        lock (_gate)
        {
            if (_disposed) return;
            _disposed = true;
            RelayServicePolicy.Current.MigrationChanged -= MigrationChanged;
            _lifetime.Cancel();
            loop = _loop;
        }
        if (loop is not null)
        {
            NetworkChange.NetworkAvailabilityChanged -= NetworkChanged;
            await loop;
        }
        await _checkLock.WaitAsync();
        _checkLock.Release();
        await WaitForDownloadAsync();
        await _serviceRefresh;
        _legacy.Dispose();
        _manifestHttp.Dispose();
        _downloadHttp.Dispose();
        _lifetime.Dispose();
    }

    private sealed class Transfer(FlutterUpdateChannelRelease release, byte[] manifest, CancellationTokenSource cancellation)
    {
        internal FlutterUpdateChannelRelease Release { get; } = release;
        internal byte[] Manifest { get; set; } = manifest;
        internal CancellationTokenSource Cancellation { get; } = cancellation;
        internal Task Work { get; set; } = Task.CompletedTask;
        private bool _retired;
        internal bool IsActive => !_retired && !Cancellation.IsCancellationRequested;
        internal void Cancel() { if (IsActive) Cancellation.Cancel(); }
        internal void Retire()
        {
            _retired = true;
            Cancellation.Dispose();
        }
        internal bool Matches(FlutterUpdateChannelRelease candidate) =>
            Release.Version == candidate.Version && Release.DownloadSha256 == candidate.DownloadSha256 &&
            Release.DownloadBytes == candidate.DownloadBytes;
    }

    private sealed class GameGuard(HttpMessageHandler inner, Action beforeSend) : DelegatingHandler(inner)
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            beforeSend();
            cancellationToken.ThrowIfCancellationRequested();
            return base.SendAsync(request, cancellationToken);
        }
    }
}

internal sealed record AutoUpdateSnapshot(bool Enabled, bool TestChannel, string State, string? Version = null,
    double? Progress = null, bool CurrentVersionBlocked = false, string? EndOfServiceAt = null,
    string? UpdateUnavailableReason = null)
{
    /// Whether a check by hand would still find a release, in every state: once false, an earlier
    /// find is out of date.
    public bool ManualInstallable { get; init; }
    public int SchemaVersion => 1;
    public IReadOnlyDictionary<string, string> ServiceModes => RelayServicePolicy.Current.Modes;
    public string[]? MigratedServices => RelayServicePolicy.Current.MigratedServices;
}

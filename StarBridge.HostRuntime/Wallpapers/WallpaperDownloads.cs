using System.Security.Cryptography;
using System.Text.Json;
using StarBridge.HostRuntime.Lifecycle;

namespace StarBridge.HostRuntime.Wallpapers;

internal enum WallpaperPriority { Current, Visitor, Pack }
internal sealed record WallpaperStatus(string ImageId, string State, string? LocalPath = null,
    long ReceivedBytes = 0, long TotalBytes = 0, string? Error = null, long? RequiredMb = null,
    string? FallbackId = null, bool ReadyForUse = false, string? ThumbnailPath = null, string? Guidance = null);
internal sealed record WallpaperPackStatus(string PackId, long DownloadedBytes, long TotalBytes, bool InUse);

internal sealed class WallpaperDownloads : IAsyncDisposable
{
    private sealed class Job(string pack, WallpaperImage image, WallpaperPriority priority, long sequence)
    {
        internal string Pack { get; } = pack;
        internal WallpaperImage Image { get; } = image;
        internal WallpaperPriority Priority = priority;
        internal bool Automatic;
        internal bool DiscardPartial;
        internal long? Generation;
        internal bool VisitorOnly = priority == WallpaperPriority.Visitor;
        internal long Sequence { get; } = sequence;
        internal long Progress;
        internal int NetworkFailures;
        internal int IntegrityFailures;
        internal DateTimeOffset Due;
        internal string? Error;
        internal bool Stopped;
        internal WallpaperTransport.Transfer Transfer = new();
        internal TaskCompletionSource<bool> Completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private static readonly int[] BackoffMinutes = [1, 5, 30];
    private readonly object _gate = new();
    private readonly WallpaperStorage _storage;
    private readonly WallpaperTransport _transport;
    private readonly IReadOnlyDictionary<string, string> _keys;
    private readonly TimeProvider _clock;
    private readonly Func<bool> _gameRunning;
    private readonly Action<string, string, int> _log;
    private readonly Func<string, long?> _freeSpace;
    private readonly bool _remoteConfigured;
    private readonly DeviceNetworkAdmission? _publicNetwork;
    private readonly Func<long>? _currentGeneration;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly SemaphoreSlim _wake = new(0, 1);
    private readonly SemaphoreSlim _maintenanceWake = new(0, 1);
    private readonly SemaphoreSlim _refreshLock = new(1);
    private readonly SemaphoreSlim _refreshRequested = new(0, 1);
    private CancellationTokenSource? _refreshCancellation;
    private bool _disposed;
    private readonly Dictionary<string, Job> _jobs = new(StringComparer.Ordinal);
    private readonly Dictionary<string, (WallpaperPack Pack, WallpaperImage Image)> _images = new(StringComparer.Ordinal);
    private readonly Dictionary<string, WallpaperPack> _packs = new(StringComparer.Ordinal);
    private readonly HashSet<string> _withdrawnIds = new(StringComparer.Ordinal);
    private readonly Dictionary<string, HashSet<string>> _pendingDeletion = new(StringComparer.Ordinal);
    private WallpaperDownloadSettings _settings;
    private WallpaperManifest? _manifest;
    private WallpaperManifestFloor? _floor;
    private static readonly HashSet<string> PublicImages = new(StringComparer.Ordinal)
    {
        "sc-4k-exterior-3", "sc-21", "sc-38", "sc-11", "w54", "w121", "w06", "w29", "w30", "w33", "w36"
    };
    private long? _generation;
    private readonly HashSet<string> _owned = new(StringComparer.Ordinal);
    private bool _autoPending;
    private long _sequence;
    private long? _requiredMb;
    private string? _preparedId;
    private DateTimeOffset _preparedUntil;
    private Job? _active;
    private CancellationTokenSource? _activeCancellation;
    private Task _worker = Task.CompletedTask;
    private Task _maintenance = Task.CompletedTask;
    private Task _refresh = Task.CompletedTask;

    internal WallpaperDownloads(WallpaperStorage storage, WallpaperTransport transport, IReadOnlyDictionary<string, string> keys,
        TimeProvider clock, Func<bool> gameRunning, Action<string, string, int> log, Func<string, long?> freeSpace,
        bool remoteConfigured, DeviceNetworkAdmission? publicNetwork = null, Func<long>? currentGeneration = null)
    {
        _currentGeneration = currentGeneration;
        _storage = storage;
        _transport = transport;
        _keys = keys;
        _clock = clock;
        _gameRunning = gameRunning;
        _log = log;
        _freeSpace = freeSpace;
        _remoteConfigured = remoteConfigured;
        _publicNetwork = publicNetwork;
        _settings = _storage.ReadSettings();
        _storage.LoadCache();
        RestoreManifest();
        RefreshPin();
        try { _storage.Trim(); }
        catch (Exception error) when (StorageFault(error)) { _log("-", "cache_cleanup_failed", 1); }
    }

    internal void Start()
    {
        _worker = Task.Run(WorkAsync);
        _maintenance = Task.Run(MaintainAsync);
        if (_remoteConfigured) _refresh = Task.Run(RefreshLoopAsync);
    }

    internal WallpaperDownloadSettings Settings { get { lock (_gate) return _settings; } }
    internal string[] Lines => _transport.Lines;
    /// <summary>False when this build has no real download sites (a preview build's
    /// placeholder addresses), so no manifest can ever arrive.</summary>
    internal bool RemoteConfigured => _remoteConfigured;
    internal WallpaperManifest? Manifest { get { lock (_gate) return _manifest; } }
    internal event Action? ManifestChanged;
    internal void NetworkChanged()
    {
        _transport.NetworkChanged();
        lock (_gate)
        {
            if (_disposed || _transport.Effective(_settings.Line) != "auto") return;
            if (_manifest is null && _remoteConfigured) RequestRefresh();
            foreach (var job in _jobs.Values) job.Transfer = new() { Switches = job.Transfer.Switches };
            _activeCancellation?.Cancel();
            Wake();
        }
    }

    internal void SetSettings(WallpaperDownloadSettings settings)
    {
        if (settings.Line is not ("auto" or "jp" or "hk")) throw new ArgumentException("line");
        lock (_gate)
        {
            _storage.SaveSettings(settings);
            if (_settings.Line != settings.Line)
            {
                _activeCancellation?.Cancel();
                if (_remoteConfigured) RequestRefresh();
                foreach (var job in _jobs.Values)
                {
                    job.Transfer = new();
                    if (job.Error is "wallpaper.network" or "wallpaper.manual_unavailable") Reset(job);
                }
            }
            if (_settings.AutoDownloadUnlocked != settings.AutoDownloadUnlocked)
            {
                _autoPending = settings.AutoDownloadUnlocked;
                if (!_autoPending)
                    foreach (var job in _jobs.Values.Where(job => job.Automatic).ToArray()) RemoveJob(job);
            }
            _settings = settings;
            Wake();
        }
    }

    internal void ObserveCurrent(string? id)
    {
        lock (_gate)
        {
            _storage.Pin(WallpaperManifest.ValidId(id) && id != "none" ? id : null);
            if (_preparedId == id) _preparedId = null;
            RefreshPin();
            _storage.Trim();
        }
    }

    private void RefreshPin()
    {
        if (_storage.Pinned is not { } id || IsWithdrawn(id)) return;
        var entry = _images.GetValueOrDefault(id);
        try
        {
            _storage.ImportBundled(id, entry.Pack, entry.Image);
            if (entry.Image is not null) Queue(id, WallpaperPriority.Current);
        }
        catch (IOException error) when (WallpaperTransport.IsDiskFull(error))
        { StopForDisk(id, entry.Image?.Size ?? 1); }
        catch (Exception error) when (StorageFault(error)) { _log(id, "import_failed", 1); }
    }

    internal WallpaperStatus Status(string id, bool visitor = false)
    {
        lock (_gate)
        {
            if (IsWithdrawn(id)) return new(id, "withdrawn", FallbackId: "w54");
            var entry = _images.GetValueOrDefault(id);
            _jobs.TryGetValue(id, out var job);
            var canRead = entry.Image is not null &&
                (!_pendingDeletion.ContainsKey(entry.Pack.Id) || IsProtected(id));
            var current = canRead ? _storage.Existing(entry.Pack.Id, entry.Image!) : null;
            var local = current ?? _storage.Previous(id, allowRemote: canRead);
            if (visitor && local is not null)
            {
                try { _storage.TouchVisitor(local); }
                catch (Exception fault) when (StorageFault(fault)) { _log(id, "visitor_touch_failed", 1); }
            }
            var bundled = local is null && _storage.BundledFile(id) is not null;
            var error = job?.Error ?? (_requiredMb.HasValue && job is not null ? "wallpaper.disk_full" : null);
            var state = current is not null ? "local" : error is not null ? "failed" :
                job is not null && !job.Stopped ? "downloading" : local is not null || bundled ? "local" :
                entry.Image is not null ? "thumbnailOnly" : "unknown";
            return new(id, state, local, current is not null ? entry.Image!.Size : job?.Progress ?? 0,
                entry.Image?.Size ?? 0, error, _requiredMb,
                ReadyForUse: current is not null || entry.Image is null && (local is not null || bundled) || id == "none",
                ThumbnailPath: entry.Image is null ? null : _storage.Thumbnail(entry.Image),
                Guidance: error == "wallpaper.manual_unavailable" ? "所选下载线路暂时不可用，可以改回自动" : null);
        }
    }

    internal WallpaperPackStatus PackStatus(string id)
    {
        lock (_gate)
        {
            var pack = GetPack(id);
            return new(id, _storage.PackSize(id), pack.Images.Sum(image => image.Size),
                pack.Images.Any(image => IsProtected(image.Id)));
        }
    }

    internal async Task<WallpaperStatus> DownloadAsync(string id, WallpaperPriority priority, bool wait, CancellationToken token)
    {
        Task<bool>? completion;
        lock (_gate) completion = Queue(id, priority)?.Completion.Task;
        if (wait && completion is not null) await completion.WaitAsync(token).ConfigureAwait(false);
        return Status(id);
    }

    internal void ObserveVisitor(string id)
    {
        lock (_gate) Queue(id, WallpaperPriority.Visitor);
    }

    internal async Task<WallpaperStatus> PrepareAsync(string id, CancellationToken token)
    {
        var status = await DownloadAsync(id, WallpaperPriority.Current, true, token).ConfigureAwait(false);
        lock (_gate)
        {
            if (!status.ReadyForUse) return status;
            status = Status(id);
            if (status.ReadyForUse)
            {
                _preparedId = id;
                _preparedUntil = _clock.GetUtcNow().AddMinutes(2);
            }
            return status;
        }
    }

    private bool IsProtected(string id) =>
        id == _storage.Pinned || id == _preparedId && _preparedUntil > _clock.GetUtcNow();

    internal string[] DownloadPack(string id, bool newlyUnlocked, long? generation = null,
        IReadOnlySet<string>? candidates = null)
    {
        lock (_gate)
        {
            var pack = GetPack(id);
            if (newlyUnlocked)
            {
                var skipped = candidates?.ToHashSet(StringComparer.Ordinal);
                QueueAutomatic(pack, generation, skipped);
                return skipped?.ToArray() ?? [];
            }
            if (_pendingDeletion.ContainsKey(id)) return [];
            _storage.MarkCleared(id, false);
            foreach (var image in pack.Images) Queue(image.Id, WallpaperPriority.Pack);
            return [];
        }
    }

    internal void SelectGeneration(long? generation)
    {
        lock (_gate)
        {
            _generation = generation;
            _owned.Clear();
            foreach (var job in _jobs.Values.Where(job => job.Generation.HasValue).ToArray())
            {
                RemoveJob(job);
                if (job == _active) job.DiscardPartial = true;
                else DeletePartial(job);
            }
        }
    }

    internal void ObserveOwned(long generation, IEnumerable<string> ids)
    {
        lock (_gate)
        {
            if (_generation != generation) return;
            if (_owned.SetEquals(ids)) return;
            _owned.Clear();
            _owned.UnionWith(ids);
            foreach (var job in _jobs.Values.Where(job => job.Generation.HasValue &&
                !_owned.Contains(job.Image.Id)).ToArray()) RemoveJob(job);
            _autoPending = true;
        }
    }

    internal void QueueUnlockedPacks()
    {
        lock (_gate)
        {
            if (_disposed || !_autoPending || !_settings.AutoDownloadUnlocked || _manifest is null) return;
            _autoPending = false;
            foreach (var pack in _packs.Values.Where(pack => !pack.Withdrawn))
            {
                try { QueueAutomatic(pack, _generation, null); }
                catch (Exception error) when (StorageFault(error))
                { _log("-", "unlocks_queue_unavailable", 1); }
            }
        }
    }

    private void QueueAutomatic(WallpaperPack pack, long? generation, HashSet<string>? remaining)
    {
        if (!_settings.AutoDownloadUnlocked || _storage.Cleared(pack.Id) || _pendingDeletion.ContainsKey(pack.Id)) return;
        foreach (var image in pack.Images)
        {
            if (remaining is not null && !remaining.Contains(image.Id)) continue;
            var shared = PublicImages.Contains(image.Id);
            if (!shared && (generation is null || generation != _generation || !_owned.Contains(image.Id))) continue;
            remaining?.Remove(image.Id);
            if (_jobs.ContainsKey(image.Id)) continue;
            Queue(image.Id, WallpaperPriority.Pack, automatic: true, generation: shared ? null : generation);
        }
    }

    internal void DeletePack(string id)
    {
        lock (_gate)
        {
            var pack = GetPack(id);
            var ids = pack.Images.Select(image => image.Id).ToHashSet(StringComparer.Ordinal);
            if (ids.Any(IsProtected) || _storage.HasPin(id, ids)) throw new InvalidOperationException("wallpaper.in_use");
            _storage.MarkCleared(id, true);
            foreach (var job in _jobs.Values.Where(job => job.Pack == id).ToArray()) RemoveJob(job);
            if (_active?.Pack == id) MergeDeletion(id, ids);
            else _storage.Delete(id, ids, false);
            Wake();
        }
    }

    internal void Retry(string id)
    {
        lock (_gate)
        {
            _requiredMb = null;
            if (_jobs.TryGetValue(id, out var job)) Reset(job);
            else Queue(id, WallpaperPriority.Current);
            Wake();
        }
    }

    private static void Reset(Job job)
    {
        job.Error = null;
        job.Stopped = false;
        job.Due = default;
        job.NetworkFailures = 0;
        job.IntegrityFailures = 0;
        job.Transfer = new();
        if (job.Completion.Task.IsCompleted)
            job.Completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private WallpaperPack GetPack(string id) => _packs.TryGetValue(id, out var pack) && !pack.Withdrawn
        ? pack : throw new InvalidOperationException("wallpaper.pack_unavailable");
    private bool IsWithdrawn(string id) => _withdrawnIds.Contains(id);

    private Job? Queue(string id, WallpaperPriority priority, bool automatic = false, long? generation = null)
    {
        if (!_images.TryGetValue(id, out var entry) || entry.Pack.Withdrawn || _pendingDeletion.ContainsKey(entry.Pack.Id)) return null;
        if (_storage.Existing(entry.Pack.Id, entry.Image) is not null)
        {
            _storage.Record(entry.Pack.Id, entry.Image, priority == WallpaperPriority.Visitor);
            if (_jobs.TryGetValue(id, out var completed))
            {
                completed.Completion.TrySetResult(true);
                RemoveJob(completed);
            }
            return null;
        }
        if (!_jobs.TryGetValue(id, out var job))
        {
            job = new(entry.Pack.Id, entry.Image, priority, ++_sequence) { Automatic = automatic, Generation = generation };
            _jobs.Add(id, job);
        }
        else
        {
            // A current, visitor or explicit request independently needs the same transfer.
            if (!automatic)
            {
                job.Automatic = false;
                job.Generation = null;
            }
            if (priority < job.Priority) job.Priority = priority;
            if (priority != WallpaperPriority.Visitor) job.VisitorOnly = false;
        }
        if (_active is { } active && job.Priority < active.Priority && !job.Stopped && job.Due <= _clock.GetUtcNow())
            _activeCancellation?.Cancel();
        if (job.Completion.Task.IsCompleted && !job.Stopped && job.Error is null && !_requiredMb.HasValue)
            job.Completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
        if (_requiredMb.HasValue) job.Completion.TrySetResult(false);
        Wake();
        return job;
    }

    private async Task MaintainAsync()
    {
        var next = _clock.GetUtcNow().AddSeconds(1);
        try
        {
            while (!_lifetime.IsCancellationRequested)
            {
                bool needed;
                lock (_gate)
                {
                    needed = _jobs.Count != 0 || _pendingDeletion.Count != 0;
                    if (!needed) next = _clock.GetUtcNow().AddSeconds(1);
                }
                if (!needed) { await _maintenanceWake.WaitAsync(_lifetime.Token).ConfigureAwait(false); continue; }
                var delay = next - _clock.GetUtcNow();
                if (delay > TimeSpan.Zero)
                {
                    using var deadline = new CancellationTokenSource(delay, _clock);
                    using var waiting = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token, _lifetime.Token);
                    try { await _maintenanceWake.WaitAsync(waiting.Token).ConfigureAwait(false); }
                    catch (OperationCanceledException) when (deadline.IsCancellationRequested && !_lifetime.IsCancellationRequested) { }
                    continue;
                }
                lock (_gate)
                {
                    if (_active?.Priority == WallpaperPriority.Pack && _gameRunning()) _activeCancellation?.Cancel();
                    CleanPending();
                    if (_jobs.Count != 0 && _wake.CurrentCount == 0) _wake.Release();
                }
                next = _clock.GetUtcNow().AddSeconds(1);
            }
        }
        catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { }
    }

    internal static WallpaperPriority? NextPriority(IEnumerable<WallpaperPriority> pending, bool gameRunning) =>
        pending.Where(priority => !gameRunning || priority != WallpaperPriority.Pack)
            .Select(priority => (WallpaperPriority?)priority).Min();

    private Job? Next()
    {
        if (_requiredMb.HasValue) return null;
        var ready = _jobs.Values.Where(job => !job.Stopped && job.Due <= _clock.GetUtcNow() &&
            !_pendingDeletion.ContainsKey(job.Pack)).ToArray();
        if (ready.Length == 0) return null;
        var priority = NextPriority(ready.Select(job => job.Priority), _gameRunning());
        return ready.Where(job => job.Priority == priority).MinBy(job => job.Sequence);
    }

    private async Task WorkAsync()
    {
        try
        {
            while (true)
            {
                await _wake.WaitAsync(_lifetime.Token).ConfigureAwait(false);
                Job? job;
                string line;
                CancellationToken token;
                lock (_gate)
                {
                    job = Next();
                    if (job is null) continue;
                    _active = job;
                    _activeCancellation = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
                    token = _activeCancellation.Token;
                    line = _settings.Line;
                    job.Error = null;
                }
                try
                {
                    using var work = _publicNetwork?.Enter(token);
                    if (_publicNetwork is null || work is not null)
                        await RunJobAsync(job, line, work?.Token ?? token).ConfigureAwait(false);
                    if ((_publicNetwork is not null && work is null) ||
                        (work?.IsCurrent == false && !token.IsCancellationRequested))
                    {
                        lock (_gate)
                        {
                            if (!IsQueued(job)) continue;
                            job.Due = _clock.GetUtcNow().AddSeconds(5);
                            job.Completion.TrySetResult(false);
                        }
                    }
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { }
                finally
                {
                    lock (_gate)
                    {
                        _activeCancellation!.Dispose();
                        _activeCancellation = null;
                        _active = null;
                        if (job.DiscardPartial || (IsQueued(job) && DropStale(job))) DeletePartial(job);
                        CleanPending();
                        Wake();
                    }
                }
            }
        }
        catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { }
    }

    private bool DropStale(Job job)
    {
        if (job.Generation is not long generation || _currentGeneration is null ||
            _currentGeneration() == generation) return false;
        job.DiscardPartial = true;
        RemoveJob(job);
        return true;
    }

    private void DeletePartial(Job job)
    {
        try
        {
            var part = _storage.PathFor(job.Pack, job.Image) + ".part";
            _storage.RequireSafePath(part);
            File.Delete(part);
        }
        catch (DirectoryNotFoundException) { }
        catch (Exception error) when (StorageFault(error)) { _log(job.Image.Id, "partial_cleanup_failed", 1); }
    }

    private async Task RunJobAsync(Job job, string line, CancellationToken token)
    {
        var path = _storage.PathFor(job.Pack, job.Image);
        var part = path + ".part";
        var remaining = job.Image.Size;
        try
        {
            lock (_gate) if (!IsQueued(job) || DropStale(job)) return;
            _storage.RequireSafePath(path);
            _storage.RequireSafePath(part);
            var partial = File.Exists(part) ? new FileInfo(part).Length : 0;
            remaining = Math.Max(0, job.Image.Size - partial);
            if (partial > job.Image.Size) throw new WallpaperIntegrityException();
            if (remaining > 0)
            {
                if (_freeSpace(path) is { } free && free < remaining) throw new WallpaperDiskException(remaining - free);
                lock (_gate) if (!IsQueued(job) || DropStale(job)) return;
                await _transport.DownloadAsync(job.Pack, job.Image, path, line, job.Transfer,
                    bytes => { lock (_gate) job.Progress = bytes; }, token, _storage.RequireSafePath).ConfigureAwait(false);
            }
            _storage.RequireSafePath(part);
            if (!WallpaperStorage.Matches(part, job.Image.Size, job.Image.Sha256)) throw new WallpaperIntegrityException();
            lock (_gate)
            {
                token.ThrowIfCancellationRequested();
                if (!IsQueued(job)) return;
                _storage.RequireSafePath(part);
                _storage.RequireSafePath(path);
                if (DropStale(job)) return;
                File.Move(part, path, true);
                _storage.Record(job.Pack, job.Image, job.VisitorOnly);
                _jobs.Remove(job.Image.Id);
                job.Completion.TrySetResult(true);
                _log(job.Image.Id, "downloaded", 1);
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (WallpaperIntegrityException)
        {
            lock (_gate)
            {
                if (!IsQueued(job)) return;
                try
                {
                    _storage.RequireSafePath(part);
                    File.Delete(part);
                }
                catch (Exception error) when (StorageFault(error)) { Fail(job, "wallpaper.storage"); return; }
                job.Progress = 0;
                _log(job.Image.Id, "integrity_failed", ++job.IntegrityFailures);
                if (job.IntegrityFailures >= 2) Fail(job, "wallpaper.integrity");
            }
        }
        catch (WallpaperNetworkException error)
        {
            lock (_gate)
            {
                if (!IsQueued(job) || token.IsCancellationRequested) return;
                job.Error = error.Message;
                job.Completion.TrySetResult(false);
                var failures = ++job.NetworkFailures;
                _log(job.Image.Id, "network_failed", failures);
                if (failures > BackoffMinutes.Length) Fail(job, error.Message);
                else job.Due = _clock.GetUtcNow().AddMinutes(BackoffMinutes[failures - 1]);
            }
        }
        catch (WallpaperDiskException error) { lock (_gate) StopForDisk(job.Image.Id, error.Remaining); }
        catch (IOException error) when (WallpaperTransport.IsDiskFull(error))
        { lock (_gate) StopForDisk(job.Image.Id, Math.Max(1, remaining)); }
        catch (Exception error) when (StorageFault(error))
        { lock (_gate) if (IsQueued(job)) Fail(job, "wallpaper.storage"); }
    }

    private void StopForDisk(string id, long remaining)
    {
        _requiredMb = Math.Max(1, (remaining + 1048575) / 1048576);
        foreach (var job in _jobs.Values) job.Completion.TrySetResult(false);
        _log(id, "disk_full", 1);
    }

    private bool IsQueued(Job job) => _jobs.GetValueOrDefault(job.Image.Id) == job;

    private void Fail(Job job, string error)
    {
        job.Error = error;
        job.Stopped = true;
        job.Completion.TrySetResult(false);
    }

    private void RemoveJob(Job job)
    {
        if (job == _active) _activeCancellation?.Cancel();
        _jobs.Remove(job.Image.Id);
        job.Completion.TrySetResult(false);
    }

    private void RestoreManifest()
    {
        try { _floor = _storage.ReadManifestFloor(); }
        catch (Exception error) when (ManifestFault(error) || StorageFault(error))
        { _log("-", "manifest_floor_invalid", 1); }

        var primary = Load(_storage.ReadManifest);
        (WallpaperManifest Value, WallpaperSignedBytes Bytes)? best = null;
        void Consider((WallpaperManifest Value, WallpaperSignedBytes Bytes)? candidate)
        {
            if (candidate is not { } evidence) return;
            _storage.Trust(evidence.Value);
            if (evidence.Value.ManifestVersion > (best?.Value.ManifestVersion ?? 0) &&
                MeetsFloor(Identity(evidence.Value, evidence.Bytes))) best = evidence;
        }

        Consider(primary);
        foreach (var proof in _storage.ReadProofs()) Consider(Load(() => proof));
        Consider(Load(_storage.Snapshot));
        if (best is not { } selected) return;

        var identity = Identity(selected.Value, selected.Bytes);
        if (_floor != identity)
        {
            _floor = identity;
            try { _storage.SaveManifestProof(identity, selected.Bytes); }
            catch (Exception error) when (StorageFault(error)) { _log("-", "manifest_store_failed", 1); }
        }
        if (primary?.Bytes != selected.Bytes) SaveManifestCache(selected.Bytes);
        Apply(selected.Value);
    }

    private bool MeetsFloor(WallpaperManifestFloor candidate) =>
        _floor is not { } floor || candidate.Version > floor.Version || candidate == floor;

    private static WallpaperManifestFloor Identity(WallpaperManifest manifest, WallpaperSignedBytes bytes) =>
        new(manifest.ManifestVersion, Convert.ToHexString(SHA256.HashData(bytes.Manifest)).ToLowerInvariant());

    private void SaveManifestCache(WallpaperSignedBytes bytes)
    {
        try { _storage.SaveManifestCache(bytes); }
        catch (Exception error) when (StorageFault(error)) { _log("-", "manifest_cache_store_failed", 1); }
    }

    private (WallpaperManifest Value, WallpaperSignedBytes Bytes)? Load(Func<WallpaperSignedBytes?> read)
    {
        try
        {
            return read() is { } bytes ? (WallpaperManifest.Verify(bytes.Manifest, bytes.Signature, _keys), bytes) : null;
        }
        catch (Exception error) when (ManifestFault(error) || StorageFault(error))
        {
            _log("-", "manifest_invalid", 1);
            return null;
        }
    }

    internal bool Accept(WallpaperSignedBytes bytes, string? expectedLine = null, CancellationToken token = default)
    {
        lock (_gate)
        {
            token.ThrowIfCancellationRequested();
            if (expectedLine is not null && _settings.Line != expectedLine) return false;
            var candidate = WallpaperManifest.Verify(bytes.Manifest, bytes.Signature, _keys);
            var identity = Identity(candidate, bytes);
            if (!MeetsFloor(identity)) throw new InvalidDataException("manifest-rollback");
            if (candidate.ManifestVersion == _manifest?.ManifestVersion) return false;
            _storage.SaveManifestProof(identity, bytes);
            _floor = identity;
            SaveManifestCache(bytes);
            Apply(candidate);
            RefreshPin();
            Wake();
        }

        foreach (Action subscriber in ManifestChanged?.GetInvocationList() ?? [])
        {
            try { subscriber(); }
            catch (Exception) { _log("-", "manifest_subscriber_failed", 1); }
        }
        return true;
    }

    private void Apply(WallpaperManifest candidate)
    {
        var prior = _images.ToArray();
        _manifest = candidate;
        _autoPending = true;
        _storage.Trust(candidate);
        _packs.Clear();
        _images.Clear();
        _withdrawnIds.Clear();
        foreach (var pack in candidate.Packs)
        {
            _packs.Add(pack.Id, pack);
            foreach (var image in pack.Images) _images.Add(image.Id, (pack, image));
            if (!pack.Withdrawn) continue;
            var affected = pack.Images.Select(image => image.Id)
                .Concat(_storage.KnownIds(pack.Id))
                .Concat(prior.Where(entry => entry.Value.Pack.Id == pack.Id).Select(entry => entry.Key))
                .ToHashSet(StringComparer.Ordinal);
            _withdrawnIds.UnionWith(affected);
            MergeDeletion(pack.Id, affected);
        }
        foreach (var entry in _images.Values.Where(entry => !entry.Pack.Withdrawn)) _withdrawnIds.Remove(entry.Image.Id);
        foreach (var job in _jobs.Values.ToArray())
            if (!_images.TryGetValue(job.Image.Id, out var entry) || entry.Pack.Withdrawn ||
                entry.Pack.Id != job.Pack || entry.Image != job.Image) RemoveJob(job);
        CleanPending();
    }

    private void MergeDeletion(string pack, HashSet<string> ids)
    {
        if (_pendingDeletion.TryGetValue(pack, out var waiting)) waiting.UnionWith(ids);
        else _pendingDeletion.Add(pack, ids);
    }

    private void CleanPending()
    {
        foreach (var (pack, ids) in _pendingDeletion.ToArray())
        {
            if (_active?.Pack == pack) continue;
            try
            {
                var currentPack = _packs.GetValueOrDefault(pack);
                var withdrawn = currentPack?.Withdrawn == true;
                if (!withdrawn && (_storage.HasPin(pack, ids) || ids.Any(IsProtected) ||
                    currentPack?.Images.Any(image => IsProtected(image.Id)) == true))
                {
                    _pendingDeletion.Remove(pack);
                    RefreshPin();
                    continue;
                }
                _storage.Delete(pack, ids, withdrawn);
                _pendingDeletion.Remove(pack);
            }
            catch (Exception error) when (StorageFault(error) || error is InvalidOperationException)
            { _log("-", "cache_cleanup_failed", 1); }
        }
    }

    // The caller holds _gate. A manual route change interrupts any in-flight
    // automatic request before restarting refresh on the selected route.
    private void RequestRefresh()
    {
        _refreshCancellation?.Cancel();
        if (_refreshRequested.CurrentCount == 0) _refreshRequested.Release();
    }

    private async Task RefreshLoopAsync()
    {
        try
        {
            while (true)
            {
                using var attempt = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
                lock (_gate) _refreshCancellation = attempt;
                var admitted = true;
                try { admitted = await RefreshAsync(attempt.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) when (attempt.IsCancellationRequested) { }
                finally { lock (_gate) _refreshCancellation = null; }
                using var interval = new CancellationTokenSource(admitted ? TimeSpan.FromHours(24) : TimeSpan.FromSeconds(15), _clock);
                using var waiting = CancellationTokenSource.CreateLinkedTokenSource(interval.Token, _lifetime.Token);
                try { await _refreshRequested.WaitAsync(waiting.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) when (interval.IsCancellationRequested && !_lifetime.IsCancellationRequested) { }
            }
        }
        catch (OperationCanceledException) when (_lifetime.IsCancellationRequested) { }
    }

    internal async Task<bool> RefreshAsync(CancellationToken cancellationToken)
    {
        using var work = _publicNetwork?.Enter(cancellationToken);
        if (_publicNetwork is not null && work is null) return false;
        try
        {
            await RefreshCoreAsync(work?.Token ?? cancellationToken).ConfigureAwait(false);
            return work?.IsCurrent ?? true;
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested && work?.IsCurrent == false)
        {
            return false;
        }
    }

    private async Task RefreshCoreAsync(CancellationToken token)
    {
        await _refreshLock.WaitAsync(token).ConfigureAwait(false);
        try
        {
            var line = Settings.Line;
            var routes = await _transport.OrderAsync(line, token).ConfigureAwait(false);
            foreach (var route in routes)
            {
                try
                {
                    var bytes = await _transport.GetManifestAsync(route, token).ConfigureAwait(false);
                    Accept(bytes, line, token);
                    return;
                }
                catch (WallpaperNetworkException) { await _transport.RouteFailedAsync(route, line, token).ConfigureAwait(false); }
                catch (Exception error) when (ManifestFault(error)) { _log("-", "manifest_rejected", 1); }
                catch (Exception error) when (StorageFault(error)) { _log("-", "manifest_store_failed", 1); return; }
            }
        }
        finally { _refreshLock.Release(); }
    }

    private static bool ManifestFault(Exception error) =>
        error is InvalidDataException or JsonException or CryptographicException or FormatException or ArgumentException;
    private static bool StorageFault(Exception error) => error is IOException or UnauthorizedAccessException;

    private void Wake()
    {
        if (_wake.CurrentCount == 0) _wake.Release();
        if (_maintenanceWake.CurrentCount == 0) _maintenanceWake.Release();
    }

    public async ValueTask DisposeAsync()
    {
        lock (_gate)
        {
            _disposed = true;
            _lifetime.Cancel();
            foreach (var job in _jobs.Values) job.Completion.TrySetCanceled();
        }
        await Task.WhenAll(_worker, _maintenance, _refresh).ConfigureAwait(false);
        _lifetime.Dispose();
        _wake.Dispose();
        _maintenanceWake.Dispose();
        _refreshLock.Dispose();
        _refreshRequested.Dispose();
    }
}

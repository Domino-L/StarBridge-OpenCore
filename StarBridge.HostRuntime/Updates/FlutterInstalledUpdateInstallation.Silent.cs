using StarBridge.HostRuntime.Presence;

namespace StarBridge.HostRuntime.Updates;

public sealed partial class FlutterInstalledUpdateInstallation
{
    private Func<CancellationToken, Task>? _silentRecheck;
    private readonly object _exitPermitGate = new();
    private bool _exitRevoked;
    private CancellationTokenSource? _exitRound;

    public void RevokeSilentHandoff()
    {
        lock (_exitPermitGate) {
            _exitRevoked = true;
            _exitRound?.Cancel();
            if (_root is not null) InstalledUpdateExitPermit.Revoke(_root);
        }
    }

    public Task TrySilentHandoffAsync(Func<CancellationToken, Task<bool>> guardsAllow,
        CancellationToken cancellation) => SilentUpdatePolicy.RunBoundedAsync(
            token => TrySilentHandoffCoreAsync(guardsAllow, token), cancellation);

    private async Task TrySilentHandoffCoreAsync(Func<CancellationToken, Task<bool>> guardsAllow,
        CancellationToken cancellation)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _lifetime.Token);
        lock (_exitPermitGate) { _exitRevoked = false; _exitRound = deadline; }
        deadline.CancelAfter(SilentUpdatePolicy.HandoffBudget);
        var token = deadline.Token;
        var elapsed = System.Diagnostics.Stopwatch.StartNew();
        var stage = "guards";
        void Skip(string reason) => AutoUpdateDiagnostics.Write($"step=silent-handoff skipped={reason} elapsedMs={elapsed.ElapsedMilliseconds}");
        try
        {
            if (!await guardsAllow(token)) { Skip("guards"); return; }
            if (!await _work.WaitAsync(0, token)) { Skip("busy"); return; }
            try
            {
                // Everything slow happened after the download. Exit only starts what is
                // staged; an update that is not staged yet waits for a later exit.
                if (_handedOff || _recovery is not null || _stagedReady is not { } staged ||
                    _stagedPlan is not { } plan || _root is null) { Skip("not-staged"); return; }
                stage = "verify";
                RequireOriginal();
                var store = new AutoUpdateStore(_dataRoot);
                var keys = FlutterReleaseUpdateSource.ReadTrustedKeysV3();
                _silentRecheck = async ct =>
                {
                    if (!await guardsAllow(ct)) throw new InvalidOperationException("silent-guard");
                    RequireNoPendingTransaction(_registration.Directory, _root);
                    if (store.ReadReady() is not { } latest || !SamePackage(latest, staged)) throw new InvalidDataException("silent-ready-changed");
                    _ = SilentUpdatePolicy.RequireReady(latest, store.ReadStateForCheck(), _registration.Version, keys, DateTimeOffset.UtcNow);
                };
                using var preparation = AcquirePreparationGate(_registration.Directory);
                using (AcquireGate(_registration.Directory, "")) RequireNoPendingTransaction(_registration.Directory, _root);
                RequireStagedUnchanged(_root, plan);
                stage = "helper";
                await LaunchHelperAsync(Path.Combine(_root, "helper", "StarBridge.UpdateHelper.exe"), token);
                ForgetStaged();
                AutoUpdateDiagnostics.Write($"step=silent-handoff started elapsedMs={elapsed.ElapsedMilliseconds}");
            }
            catch
            {
                // A helper that wrote its journal cannot be started here again: leave that
                // workspace to it, so that the next staging round prepares a new one.
                if (_root is not null && HasTransaction(_root)) ReleaseUnhandedAttempt();
                throw;
            }
            finally { _work.Release(); }
        }
        catch (Exception error)
        {
            AutoUpdateDiagnostics.Write($"step=silent-handoff stage={stage} failure={error.GetType().Name} elapsedMs={elapsed.ElapsedMilliseconds}");
            // What is still staged is removed by the next staging round, on disposal, or at the next start.
            // Never extend exit with retry/recovery or show a dialog.
        }
        finally {
            _silentRecheck = null;
            lock (_exitPermitGate) { if (_exitRound == deadline) _exitRound = null; }
        }
    }

    // How long shutdown, and the user's own update, wait for staging to let go. On a slow
    // disk removing the copy takes a while; that must not look like another update.
    private static readonly TimeSpan StagingYield = TimeSpan.FromSeconds(5), ManualYield = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan GameCheck = TimeSpan.FromSeconds(2);
    private CoalescedWork? _stagingWork;
    private AutoUpdateReady? _stagedReady;
    private InstalledUpdatePlan? _stagedPlan;
    private FileStream? _stagedHelper;
    private CancellationTokenSource? _staging;

    /// <summary>Copies and verifies a finished download in the background, so that
    /// leaving the application only has to start the helper.</summary>
    public void StageAfterDownload(AutoUpdateScheduler updates)
    {
        _stagingWork = new(_work);
        updates.Changed += snapshot =>
        {
            // Any settled state: an update that was withdrawn or switched off is put away again.
            if (snapshot.State is not ("checking" or "downloading")) ResumeStaging();
        };
    }

    private void ResumeStaging()
    {
        if (_stagingWork is { } work && !_disposed) _ = Task.Run(async () =>
        {
            try { await work.RequestAsync(StageReadyAsync, _lifetime.Token); }
            catch (OperationCanceledException) { }
        });
    }

    private void CancelStaging() { lock (_exitPermitGate) _staging?.Cancel(); }

    private void ForgetStaged()
    {
        _stagedHelper?.Dispose();
        _stagedHelper = null; _stagedReady = null; _stagedPlan = null;
    }

    // Each check writes the ready record again; only these two fields differ.
    internal static bool SamePackage(AutoUpdateReady left, AutoUpdateReady right) =>
        left with { PreparedAt = right.PreparedAt, ReadyGeneration = right.ReadyGeneration } == right;

    private static bool GameRunning() => SharedGameProcesses.ObserveForNetwork() != GameNetworkObservation.NotRunning;

    // Runs with _work held.
    private async Task StageReadyAsync()
    {
        // A prepared manual update belongs to the user.
        if (_disposed || _handedOff || _recovery is not null || _root is not null && _stagedReady is null || GameRunning()) return;
        using var round = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        lock (_exitPermitGate) _staging = round;
        // Copying and hashing stops when a game starts; it begins again after the game.
        using var game = new Timer(_ => { if (GameRunning()) CancelStaging(); }, null, GameCheck, GameCheck);
        try
        {
            var store = new AutoUpdateStore(_dataRoot);
            var ready = store.ReadReady();
            if (_stagedReady is { } staged && ready is not null && SamePackage(staged, ready)) return;
            ReleaseUnhandedAttempt(round.Token);
            round.Token.ThrowIfCancellationRequested();
            if (ready is not null) await StageAsync(store, ready, round.Token);
        }
        catch (Exception error)
        {
            AutoUpdateDiagnostics.Write("step=silent-stage " + AutoUpdateDiagnostics.Failure(error));
            ReleaseUnhandedAttempt();
        }
        finally { lock (_exitPermitGate) _staging = null; }
    }

    private async Task StageAsync(AutoUpdateStore store, AutoUpdateReady ready, CancellationToken token)
    {
        RequireOriginal();
        FlutterDeltaUpdates.RequireHelperCapability(ready.Patch, _registration.Version);
        using var preparation = AcquirePreparationGate(_registration.Directory);
        using (AcquireGate(_registration.Directory, "")) RequireNoPendingTransaction(_registration.Directory);
        var state = store.ReadStateForCheck();
        var release = SilentUpdatePolicy.RequireReady(ready, state, _registration.Version,
            FlutterReleaseUpdateSource.ReadTrustedKeysV3(), DateTimeOffset.UtcNow);
        var directories = store.OpenDirectories();
        using var package = directories.Downloads.Open(ready.FileName) ?? throw new IOException();
        if (package.Id != ready.PackageId || package.Stream.Length != ready.Bytes) throw new InvalidDataException();
        RequireStagingSpace(new DriveInfo(Path.GetPathRoot(_registration.Directory)!).AvailableFreeSpace, ready.Bytes);
        _root = CreatePreparationWorkspace(_registration.Directory);
        var artifact = Path.Combine(_root, "installer-" + Guid.NewGuid().ToString("N") + ".exe");
        using (var output = new FileStream(artifact, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        {
            _own.Add(new(Path.GetFileName(artifact), ready.Bytes, ready.Sha256.ToLowerInvariant()), InstalledUpdatePathLease.Identify(output.SafeFileHandle));
            await package.Stream.CopyToAsync(output, token);
            output.Flush(true);
        }
        // Held until the helper has taken over: nobody can replace the package meanwhile.
        var lease = new FileStream(artifact, FileMode.Open, FileAccess.Read, FileShare.Read);
        try
        {
            await SilentUpdatePolicy.VerifyPackageAsync(lease, ready,
                ct => FlutterInstallerPublisherVerifier.VerifyAsync(artifact, ready.Version, ct), token);
            var bytes = Convert.FromBase64String(ready.ManifestBase64);
            var manifest = FlutterInstallerManifestV3.Read(bytes);
            var common = new FlutterInstallerUpdateSource.Manifest("flutter", "windows-x64", "inno-setup",
                release.Version, release.DownloadUrls[0].Url, release.DownloadSha256, release.Notes,
                manifest.SignatureKeyId, manifest.Signature);
            using var signed = System.Text.Json.JsonDocument.Parse(bytes);
            _download = new(artifact, common, lease, signedManifest: signed.RootElement.Clone())
                { Patch = ready.Patch, TestChannel = FlutterAutoUpdateDecision.SelectChannel(manifest, state.TestChannel) == FlutterUpdateChannel.Test, ChannelPreference = state.TestChannel };
        }
        catch { lease.Dispose(); throw; }
        _silent = true;
        (_, var plan, _stagedHelper) = await PrepareHelperAsync(artifact, token);
        (_stagedPlan, _stagedReady) = (plan, ready);
        // Withdrawn or switched off while this was copying.
        if (store.ReadReady() is not { } latest || !SamePackage(latest, ready)) throw new InvalidDataException("silent-ready-changed");
    }

    // The copy is a convenience: it never takes the last space of the user's disk.
    internal static void RequireStagingSpace(long free, long package)
    {
        if (free < checked(package + AutoUpdateDownloader.DiskReserve)) throw new IOException("silent-stage-low-disk");
    }

    // The package is leased since it was verified, and the helper verifies it again
    // before it moves anything. Its own files are compared with the verified copy here.
    internal static void RequireStagedUnchanged(string root, InstalledUpdatePlan plan)
    {
        if (InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName), 131072) != plan)
            throw new InvalidDataException("silent-staged-plan-changed");
        var current = InstalledUpdatePreservation.DescribeHelper(root, Path.Combine(root, "helper"))
            .Append(InstalledUpdatePreservation.Describe(root, Path.Combine(root, "installer-manifest.json")));
        if (!InstalledUpdatePreservation.Unpack(plan.HelperFiles).ToHashSet().SetEquals(current))
            throw new InvalidDataException("silent-staged-helper-changed");
    }

    internal static void RequireNoPendingTransaction(string installation, string? ownRoot = null, Func<InstalledUpdateRegistration>? readRegistration = null)
    {
        foreach (var directory in Directory.EnumerateDirectories(Path.GetDirectoryName(installation)!, InstalledUpdateFiles.Prefix + "*"))
        {
            if (directory == ownRoot) continue;
            InstalledUpdateFiles.RequireSibling(installation, directory);
            var journal = Path.Combine(directory, "installed-state.json");
            if (!File.Exists(journal)) continue;
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(directory, InstalledUpdatePlan.FileName), 131072);
            plan.Validate(directory);
            if (!InstalledUpdateRegistration.Same(plan.Installation, installation)) continue;
            var state = new InstalledUpdateTransaction(plan.Installation, directory).Read();
            if (state.Phase == "prepared") {
                // The caller holds the installation gate. An active helper holds
                // it for its lifetime; the journal lease closes the other race.
                using var journalGate = new FileStream(Path.Combine(directory, "installed-transaction.lock"),
                    FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                state = new InstalledUpdateTransaction(plan.Installation, directory).Read();
                var current = (readRegistration ?? InstalledUpdateRegistration.Read)();
                if (state.Phase == "prepared" && current.Version == plan.CurrentVersion && InstalledUpdateRegistration.Same(current.Directory, installation) &&
                    !Directory.Exists(Path.Combine(directory, "previous")) && !Directory.Exists(Path.Combine(directory, "failed"))) {
                    state = state with { Phase = "not-started" };
                    InstalledUpdateFiles.Write(journal, state, replace: true);
                }
            }
            if (state.Phase is not ("committed" or "rolled-back" or "not-started"))
                throw new IOException("silent-pending-transaction");
        }
    }
}

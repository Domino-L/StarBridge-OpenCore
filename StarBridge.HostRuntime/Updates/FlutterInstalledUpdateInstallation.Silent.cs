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
        try
        {
            if (!await guardsAllow(token)) return;
            if (!await _work.WaitAsync(0, token)) return;
            string artifact;
            try
            {
                if (_handedOff || _root is not null || _recovery is not null) return;
                RequireOriginal();
                using var preparation = AcquirePreparationGate(_registration.Directory);
                using (AcquireGate(_registration.Directory, "")) RequireNoPendingTransaction(_registration.Directory);
                PruneCompleted(_registration.Directory, _readRegistration);
                var store = new AutoUpdateStore(_dataRoot);
                var state = store.ReadStateForCheck();
                var ready = store.ReadReady();
                if (ready is null) return;
                var keys = FlutterReleaseUpdateSource.ReadTrustedKeysV3();
                var release = SilentUpdatePolicy.RequireReady(ready, state, _registration.Version, keys, DateTimeOffset.UtcNow);
                var directories = store.OpenDirectories();
                using var package = directories.Downloads.Open(ready.FileName) ?? throw new IOException();
                if (package.Id != ready.PackageId || package.Stream.Length != ready.Bytes) throw new InvalidDataException();
                _root = CreatePreparationWorkspace(_registration.Directory);
                artifact = Path.Combine(_root, "installer-" + Guid.NewGuid().ToString("N") + ".exe");
                using (var output = new FileStream(artifact, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    await package.Stream.CopyToAsync(output, token);
                    output.Flush(true);
                }
                var lease = new FileStream(artifact, FileMode.Open, FileAccess.Read, FileShare.Read);
                try
                {
                    await SilentUpdatePolicy.VerifyPackageAsync(lease, ready,
                        ct => FlutterInstallerPublisherVerifier.VerifyAsync(artifact, ready.Version, ct), token);
                    var manifest = FlutterInstallerManifestV3.Read(Convert.FromBase64String(ready.ManifestBase64));
                    var common = new FlutterInstallerUpdateSource.Manifest("flutter", "windows-x64", "inno-setup",
                        release.Version, release.DownloadUrls[0].Url, release.DownloadSha256, release.Notes,
                        manifest.SignatureKeyId, manifest.Signature);
                    using var signed = System.Text.Json.JsonDocument.Parse(Convert.FromBase64String(ready.ManifestBase64));
                    _download = new(artifact, common, lease, signedManifest: signed.RootElement.Clone())
                        { Patch = ready.Patch, TestChannel = FlutterAutoUpdateDecision.SelectChannel(manifest, state.TestChannel) == FlutterUpdateChannel.Test, ChannelPreference = state.TestChannel };
                }
                catch { lease.Dispose(); throw; }
                _silent = true;
                _silentRecheck = async ct =>
                {
                    if (!await guardsAllow(ct)) throw new InvalidOperationException("silent-guard");
                    RequireNoPendingTransaction(_registration.Directory, _root);
                    var latest = store.ReadReady();
                    if (latest != ready) throw new InvalidDataException("silent-ready-changed");
                    _ = SilentUpdatePolicy.RequireReady(ready, store.ReadStateForCheck(), _registration.Version, keys, DateTimeOffset.UtcNow);
                };
            }
            finally { _work.Release(); }
            await SilentUpdatePolicy.HandoffIfAllowedAsync(guardsAllow, ct => HandoffAsync(artifact, ct), token);
        }
        catch (Exception error)
        {
            AutoUpdateDiagnostics.Write("step=silent-handoff failure=" + error.GetType().Name);
            if (!_handedOff && _root is not null && !File.Exists(Path.Combine(_root, "installed-state.json")))
                ReleaseUnhandedAttempt();
            // Never extend exit with retry/recovery or show a dialog.
        }
        finally {
            _silentRecheck = null;
            lock (_exitPermitGate) { if (_exitRound == deadline) _exitRound = null; }
        }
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

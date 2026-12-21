using System.Diagnostics;
using System.Security.Cryptography;

namespace StarBridge.HostRuntime.Updates;

internal sealed class InstalledUpdateWindowsOperations : IInstalledUpdateOperations, IDisposable
{
    private readonly InstalledUpdatePlan _plan;
    private readonly string _root, _installer;
    private readonly FlutterInstallerUpdateSource.Manifest _manifest;
    private readonly long? _expectedBytes;
    internal string Version => _manifest.Version;
    private readonly Process? _client, _host;
    private readonly FlutterUpdateProcessActivation _activation = new();
    private readonly bool _recovery;
    private readonly IInstalledUpdateRecoveryEntry _recoveryEntry;
    private readonly EventWaitHandle? _exitRevoked;
    private readonly EventWaitHandle? _healthConfirmed;
    private FileStream? _installerLease;
    private Process? _installProcess;
    private Process? _probeProcess;
    private readonly List<FlutterPayloadFile> _preservationFiles = [];
    public FlutterPayloadFile[] PreservationFiles => _preservationFiles.ToArray();
    private string Executable => Path.Combine(_plan.Installation, "starbridge_flutter.exe");

    internal InstalledUpdateWindowsOperations(InstalledUpdatePlan plan, string root, bool recovery = false,
        IInstalledUpdateRecoveryEntry? recoveryEntry = null)
    {
        _plan = plan; _root = root; _recovery = recovery;
        _recoveryEntry = recoveryEntry ?? new InstalledUpdateRecoveryEntry();
        plan.Validate(root);
        if (plan.HealthRollback && !HasDurableRollbackAuthorization())
            _healthConfirmed = InstalledLaunchHealthHandoff.Open(plan.ClientPid, plan.ClientStartTicks);
        _installer = Path.Combine(root, plan.InstallerName);
        var record = InstalledUpdateFiles.Read<System.Text.Json.JsonElement>(Path.Combine(root, "installer-manifest.json"), 65536);
        var verified = VerifySignedManifest(record, record.TryGetProperty("schemaVersion", out var schema) && schema.GetInt32() == 3
            ? FlutterReleaseUpdateSource.ReadTrustedKeysV3() : FlutterReleaseUpdateSource.ReadTrustedKeys(), plan.TestChannel);
        _manifest = verified.Manifest;
        _expectedBytes = verified.Bytes;
        if (plan.Patch is not null) {
            var v3 = FlutterInstallerManifestV3.Read(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(record));
            var full = FlutterAutoUpdateDecision.SelectRelease(v3, plan.TestChannel);
            var patch = InstalledDeltaPatch.Verify(plan.Patch, full ?? throw new InvalidDataException(), plan.CurrentVersion,
                FlutterReleaseUpdateSource.ReadTrustedKeysV3(), recovery ? FlutterDeltaManifest.Read(Convert.FromBase64String(plan.Patch.DeltaManifestBase64)).Timestamp() : DateTimeOffset.UtcNow);
            _manifest = _manifest with { DownloadUrl = patch.DownloadUrls[0].Url, DownloadSha256 = patch.DownloadSha256 };
            _expectedBytes = patch.DownloadBytes;
        }
        if (plan.TargetVersion is not null && (plan.TargetVersion != _manifest.Version ||
            !string.Equals(plan.PackageSha256, _manifest.DownloadSha256, StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Plan package identity changed.");
        if (verified.Version <=
            ApplicationUpdateVersion.Parse(plan.CurrentVersion)) throw new InvalidDataException("Not a newer installed update.");
        (_client, _host) = PinOwners(plan, root, recovery, FlutterUpdateHandoff.HasContext);
        if (plan.Silent && !recovery) _exitRevoked = EventWaitHandle.OpenExisting(
            $"Local\\StarBridge.SilentExit.{plan.ClientPid}.{plan.ClientStartTicks}");
    }

    internal static (Process? Client, Process? Host) PinOwners(InstalledUpdatePlan plan, string root, bool recovery, bool hasHandoffContext)
    {
        var manualRecovery = recovery && !hasHandoffContext;
        if (manualRecovery || !recovery || File.Exists(Path.Combine(root, InstalledUpdateRecovery.AttemptFile))) {
            var executable = Path.Combine(plan.Installation, "starbridge_flutter.exe");
            var client = PinOwner(plan.ClientPid, plan.ClientStartTicks, executable, manualRecovery);
            try { return (client, PinOwner(plan.HostPid, plan.HostStartTicks, Path.Combine(plan.Installation, "native_host", "StarBridge.NativeHost.exe"), manualRecovery)); }
            catch { client?.Dispose(); throw; }
        }
        return (null, null);
    }

    internal static Process? PinOwner(int pid, long ticks, string path, bool allowExited)
    {
        if (!allowExited) return InstalledUpdatePlan.Pin(pid, ticks, path);
        Process process;
        try { process = Process.GetProcessById(pid); }
        catch (ArgumentException) { return null; }
        var pinned = false;
        try {
            // A reused PID is not an owner. Check time before inspecting its image,
            // then retain the verified handle just as in the strict handoff path.
            if (process.HasExited || process.StartTime.ToUniversalTime().Ticks != ticks ||
                !InstalledUpdateRegistration.Same(process.MainModule?.FileName, path)) return null;
            _ = process.SafeHandle;
            pinned = true;
            return process;
        }
        catch (InvalidOperationException) when (process.HasExited) { return null; }
        catch (System.ComponentModel.Win32Exception) when (process.HasExited) { return null; }
        finally { if (!pinned) process.Dispose(); }
    }

    internal static Task WaitForPinnedOwnersAsync(Process? client, Process? host, CancellationToken cancellation) =>
        Task.WhenAll(new[] { client, host }.OfType<Process>().Select(process => process.WaitForExitAsync(cancellation)));

    internal static (FlutterInstallerUpdateSource.Manifest Manifest, long? Bytes, Version Version) VerifySignedManifest(
        System.Text.Json.JsonElement record, IReadOnlyDictionary<string, string> keys, bool testChannel = false)
    {
        if (record.TryGetProperty("schemaVersion", out var schema) && schema.GetInt32() == 3)
        {
            var v3 = FlutterInstallerManifestV3.Read(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(record));
            v3.Verify("windows-x64", keys);
            var release = FlutterAutoUpdateDecision.SelectRelease(v3, testChannel);
            if (release is null || release.Paused || v3.BlockedVersions.Any(v =>
                ApplicationUpdateVersion.Parse(v) == ApplicationUpdateVersion.Parse(release.Version))) throw new InvalidDataException();
            var common = new FlutterInstallerUpdateSource.Manifest(v3.ClientKind, v3.Platform, v3.PackageKind,
                release.Version, release.DownloadUrls[0].Url, release.DownloadSha256, release.Notes, v3.SignatureKeyId, v3.Signature);
            return (common, release.DownloadBytes, ApplicationUpdateVersion.Parse(release.Version));
        }
        if (record.TryGetProperty("downloadUrls", out _))
        {
            var v2 = FlutterInstallerManifestV2.Read(record);
            return (v2.Common, v2.DownloadBytes, v2.Verify("windows-x64", keys));
        }
        var v1 = System.Text.Json.JsonSerializer.Deserialize<FlutterInstallerUpdateSource.Manifest>(record, InstalledUpdateFiles.Json)
            ?? throw new InvalidDataException();
        return (v1, null, FlutterInstallerUpdateSource.VerifyManifest(v1, "windows-x64", keys));
    }

    internal async Task VerifyInstallerAsync(CancellationToken cancellation)
    {
        if (_plan.Silent)
        {
            var store = new AutoUpdateStore(_plan.DataRoot);
            var state = store.ReadStateForCheck();
            var ready = store.ReadReady() ?? throw new InvalidDataException("silent-ready-unavailable");
            var release = SilentUpdatePolicy.RequireReady(ready, state, _plan.CurrentVersion,
                FlutterReleaseUpdateSource.ReadTrustedKeysV3(), DateTimeOffset.UtcNow);
            var selectedTest = FlutterAutoUpdateDecision.SelectChannel(
                FlutterInstallerManifestV3.Read(Convert.FromBase64String(ready.ManifestBase64)), state.TestChannel) == FlutterUpdateChannel.Test;
            if (selectedTest != _plan.TestChannel || release.Version != _manifest.Version ||
                release.DownloadSha256 != _manifest.DownloadSha256 || release.DownloadBytes != _expectedBytes)
                throw new InvalidDataException("silent-ready-changed");
        }
        InstalledUpdateFiles.Plain(_installer);
        _installerLease = new FileStream(_installer, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (_installerLease.Length <= 0 || _installerLease.Length > FlutterUpdateManifestVerifier.MaximumPackageBytes ||
            _expectedBytes is not null && _installerLease.Length != _expectedBytes ||
            !CryptographicOperations.FixedTimeEquals(await SHA256.HashDataAsync(_installerLease, cancellation), Convert.FromHexString(_manifest.DownloadSha256)))
            throw new InvalidDataException("Installer changed before handoff.");
        await FlutterInstallerPublisherVerifier.VerifyAsync(_installer, _manifest.Version, cancellation);
    }

    public void ValidateOriginal()
    {
        var record = InstalledUpdateRegistration.Read();
        if (!InstalledUpdateRegistration.Same(record.Directory, _plan.Installation) || record.Version != _plan.CurrentVersion)
            throw new InvalidDataException("Installation changed before update.");
        record.Require(Executable, Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), _plan.DataRoot);
    }
    public void ArmRecovery() => _recoveryEntry.Arm(_root);
    public void RemoveRecovery() => _recoveryEntry.Remove(_root);
    public void RequireRecoveryReplacementAllowed() {
        if (_plan.HealthRollback && !HasDurableRollbackAuthorization()) InstalledLaunchHealthHandoff.Require(_healthConfirmed);
    }
    internal bool HasDurableRollbackAuthorization() => _recovery && _plan.HealthRollback &&
        InstalledUpdateTransaction.HasRollbackAuthorization(_root, new InstalledUpdateTransaction(_plan.Installation, _root).Read());
    public async Task VerifyCommittedAsync(string version, CancellationToken cancellation) {
        var registration = InstalledUpdateRegistration.Read();
        if (ApplicationUpdateVersion.Parse(registration.Version) != ApplicationUpdateVersion.Parse(version)) throw new InvalidDataException();
        registration.Require(Executable, Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), _plan.DataRoot);
        await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Executable, version, cancellation);
        await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), version, cancellation);
    }
    public void RequireReplacementAllowed()
    {
        if (!_plan.Silent) return;
        InstalledUpdateExitPermit.Require(_root);
        if (!_preservationFiles.Any(f => f.Path == "silent-permit.json"))
            _preservationFiles.Add(InstalledUpdatePreservation.Describe(_root, Path.Combine(_root, "silent-permit.json")));
        if (_exitRevoked is null || _exitRevoked.WaitOne(0)) throw new InvalidDataException("silent-exit-revoked");
        var store = new AutoUpdateStore(_plan.DataRoot);
        var ready = store.ReadReady() ?? throw new InvalidDataException("silent-ready-unavailable");
        var release = SilentUpdatePolicy.RequireReady(ready, store.ReadStateForCheck(), _plan.CurrentVersion,
            FlutterReleaseUpdateSource.ReadTrustedKeysV3(), DateTimeOffset.UtcNow);
        if (release.Version != _manifest.Version || release.DownloadSha256 != _manifest.DownloadSha256 ||
            release.DownloadBytes != _expectedBytes) throw new InvalidDataException("silent-package-changed");
        if (!SilentUpdateEnvironment.AllowsReplacement() || _exitRevoked.WaitOne(0))
            throw new InvalidDataException("silent-environment-changed");
    }
    public void CaptureRegistration(string path) => InstalledUpdateFiles.Write(path, InstalledUpdateRegistrySnapshot.Capture());
    public void RestoreRegistration(string path)
    {
        ValidateRegistrationSnapshot(_plan, path);
        InstalledUpdateRegistrySnapshot.Restore(InstalledUpdateFiles.Read<InstalledUpdateRegistrySnapshot.Entry[]>(path), _plan.Installation);
    }

    internal static void ValidateRegistrationSnapshot(InstalledUpdatePlan plan, string path)
    {
        var entries = InstalledUpdateFiles.Read<InstalledUpdateRegistrySnapshot.Entry[]>(path);
        InstalledUpdateRegistrySnapshot.Validate(entries);
        string Value(string name) => entries.Single(e => e.Name == name && e.Kind == 1 && e.Data.Length == 1).Data[0];
        var snapshot = new InstalledUpdateRegistration(InstalledUpdateFiles.Normalize(Value("InstallLocation")), Value("DisplayVersion"),
            Value("StarBridgeProduct"), Value("UninstallString"));
        snapshot.RequireShape();
        if (!InstalledUpdateRegistration.Same(snapshot.Directory, plan.Installation) || snapshot.Version != plan.CurrentVersion)
            throw new InvalidDataException("Registration snapshot does not belong to the original client.");
    }

    public async Task WaitForOwnersAsync(CancellationToken cancellation)
    {
        if (_recovery) RequireNoInstaller();
        await WaitForPinnedOwnersAsync(_client, _host, cancellation);
        await WaitForStoppedAsync(cancellation);
    }

    public async Task InstallAsync(CancellationToken cancellation)
    {
        if (_recovery || _installerLease is null) throw new InvalidOperationException();
        RequireStopped();
        // Reserve our log; never overwrite an unknown transaction addition.
        using (new FileStream(Path.Combine(_root, "installer.log"), FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
        var start = CreateInstallerStart(_installer, _plan.Installation, _root);
        _installProcess = Process.Start(start) ?? throw new IOException("Installer did not start.");
        InstalledUpdateFiles.Write(Path.Combine(_root, "installer-process.json"), new InstallerProcess(_installProcess.Id,
            _installProcess.StartTime.ToUniversalTime().Ticks, _installer));
        _preservationFiles.Add(InstalledUpdatePreservation.Describe(_root, Path.Combine(_root, "installer-process.json")));
        // Do not infer child-process quiescence from killing an Inno loader.
        // Keep the journal/backup if the trusted installer is still active;
        // recovery refuses to touch files until it has exited normally.
        await _installProcess.WaitForExitAsync(cancellation);
        if (_installProcess.ExitCode != 0) throw new IOException("Installer did not complete.");
        _preservationFiles.Add(InstalledUpdatePreservation.Describe(_root, Path.Combine(_root, "installer.log")));
    }

    internal static ProcessStartInfo CreateInstallerStart(string installer, string installation, string root)
    {
        var start = new ProcessStartInfo(installer) { UseShellExecute = false, WorkingDirectory = root,
            CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden };
        // https://jrsoftware.org/ishelp/topic_setupcmdline.htm
        // Only our original owners have exited. Do not let Restart Manager close
        // unrelated applications or restart Windows behind the user's consent.
        foreach (var argument in new[] { "/SP-", "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/RESTARTEXITCODE=9",
            "/NOCLOSEAPPLICATIONS", "/NOFORCECLOSEAPPLICATIONS", "/NORESTARTAPPLICATIONS",
            "/DIR=" + installation, "/LOG=" + Path.Combine(root, "installer.log") }) start.ArgumentList.Add(argument);
        return start;
    }

    public async Task<bool> ProbeAsync(string version, string nonce, CancellationToken cancellation)
    {
        var record = InstalledUpdateRegistration.Read();
        if (!InstalledUpdateRegistration.Same(record.Directory, _plan.Installation) ||
            ApplicationUpdateVersion.Parse(record.Version) != ApplicationUpdateVersion.Parse(version)) return false;
        record.Require(Executable, Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), _plan.DataRoot);
        await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Executable, version, cancellation);
        await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), version, cancellation);
        return await ProbeByModeAsync(_plan.Silent, async () => {
            _probeProcess = Process.Start(CreateSilentProbeStart(Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe")))
                ?? throw new IOException("Probe did not start.");
            await _probeProcess.WaitForExitAsync(cancellation);
            return _probeProcess.ExitCode == 0;
        }, async () => {
            var receipt = await _activation.StartAndProbeAsync(Executable, nonce, cancellation);
            return receipt.Nonce == nonce && ApplicationUpdateVersion.ParseInstalled(receipt.Version) == ApplicationUpdateVersion.Parse(version) &&
                receipt.BridgeProtocol == 1 && receipt.FirstFrameRendered && receipt.HostReady;
        });
    }

    internal static Task<bool> ProbeByModeAsync(bool silent, Func<Task<bool>> runtimeProbe, Func<Task<bool>> clientProbe) =>
        silent ? runtimeProbe() : clientProbe();

    public async Task StopCandidateAsync(CancellationToken cancellation)
    {
        if (_probeProcess is { HasExited: false })
        {
            _probeProcess.Kill();
            await _probeProcess.WaitForExitAsync(cancellation);
        }
        // Recovery does not regain kill authority from a recorded PID.
        if (_recovery) {
            RequireNoInstaller(); await WaitForStoppedAsync(cancellation);
            // Recheck after waiting for owners: a late handoff must not undo a
            // healthy launch that completed while the native wait timed out.
            if (_plan.HealthRollback) {
                InstalledLaunchHealth.RequireRollback(new(_root, _plan,
                    new InstalledUpdateTransaction(_plan.Installation, _root).Read()));
                RequireRecoveryReplacementAllowed();
            }
        }
        else { if (_installProcess is { HasExited: false }) throw new IOException("Installer still running.");
            await _activation.QuiesceAsync(cancellation); await WaitForStoppedAsync(cancellation); }
    }
    public Task RestartRestoredAsync(CancellationToken cancellation) {
        if (_plan.Silent && !_plan.HealthRollback) return Task.CompletedTask;
        ValidateOriginal(); RequireStopped(); return _activation.StartRestoredAsync(Executable, cancellation);
    }
    public bool IsPatch => _plan.Patch is not null;
    public Task PreparePatchAsync(CancellationToken token) => _plan.Patch is { } patch
        ? InstalledDeltaPatch.PrepareAsync(_plan.Installation, patch, token) : Task.CompletedTask;
    public Task CopyPreviousAsync(string previous, CancellationToken token) =>
        InstalledDeltaPatch.CopyAsync(previous, _plan.Installation, token);
    public async Task VerifyPayloadAsync(CancellationToken token) {
        if (IsPatch) await InstalledDeltaPatch.VerifyPayloadAsync(_plan.Installation, token);
        InstalledUpdatePreservation.RecordInstalledMetadata(_plan.Installation, Version);
    }
    public void MarkPatchFailed() { if (IsPatch) new AutoUpdateStore(_plan.DataRoot).MarkPatchFailed(Version); }
    public void CommitRestoration() {
        MarkPatchFailed();
        if (_plan.Silent) new AutoUpdateStore(_plan.DataRoot).MarkSilentInstallFailed(_manifest.Version, _manifest.DownloadSha256);
        if (_plan.HealthRollback) {
            var store = new AutoUpdateStore(_plan.DataRoot);
            store.AddBlockedVersion(_manifest.Version);
            // A presentation receipt must never turn a completed restoration
            // into an installation failure. The bad-version block above is required.
            try {
                store.UpdateState(state => state with {
                    LastSilentRollback = new(_manifest.Version, _plan.CurrentVersion, DateTimeOffset.UtcNow)
                });
            } catch (Exception error) when (AutoUpdateDiagnostics.IsStorageFailure(error)) {
                AutoUpdateDiagnostics.Write($"step=rollback-notice {AutoUpdateDiagnostics.Failure(error)}");
            }
        }
    }
    internal async Task TryRestartSurvivorAsync()
    {
        // Failure after the receipt must not strand an otherwise usable current
        // or restored client. No further moves, registry writes or process kills.
        try {
            RequireNoInstaller(); RequireStopped();
            if (new InstalledUpdateTransaction(_plan.Installation, _root).Read().Phase == "committed") {
                var health = InstalledLaunchHealth.Read(_plan.Installation);
                if (health.Failures < 2 && !health.Blocked) return;
            }
            InstalledUpdateFiles.Tree(_plan.Installation);
            var version = FlutterInstallerPublisherVerifier.InstalledBinaryVersion(
                FileVersionInfo.GetVersionInfo(Executable).ProductVersion);
            if (version != ApplicationUpdateVersion.Parse(_plan.CurrentVersion) &&
                version != ApplicationUpdateVersion.Parse(_manifest.Version)) return;
            var actual = version.ToString();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(100));
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Executable, actual, timeout.Token);
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(
                Path.Combine(_plan.Installation, "native_host", "StarBridge.NativeHost.exe"), actual, timeout.Token);
            await _activation.StartRestoredAsync(Executable, timeout.Token);
        } catch { /* Retain journal and the consumed attempt for manual support. */ }
    }

    internal static ProcessStartInfo CreateSilentProbeStart(string host)
    {
        var start = new ProcessStartInfo(host) { UseShellExecute = false, CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden, WorkingDirectory = Path.GetDirectoryName(host)! };
        start.ArgumentList.Add("--update-probe");
        return start;
    }

    // A normal runner rejected by the entry lock can still be in its last few
    // instructions. Wait for that process to leave; never kill a reopening user.
    private Task WaitForStoppedAsync(CancellationToken token) => WaitForQuiescenceAsync(RequireStopped,
        ct => Task.Delay(50, ct), token);
    internal static async Task WaitForQuiescenceAsync(Action requireStopped,
        Func<CancellationToken, Task> retry, CancellationToken token)
    {
        while (true) {
            token.ThrowIfCancellationRequested();
            try { requireStopped(); return; }
            catch (IOException) { await retry(token); }
        }
    }
    private void RequireStopped()
    {
        foreach (var name in new[] { "starbridge_flutter", "StarBridge.NativeHost" })
        foreach (var process in Process.GetProcessesByName(name))
        using (process) {
            try {
                if (process.HasExited) continue;
                if (InstalledUpdateRegistration.Contains(_plan.Installation, process.MainModule?.FileName ?? throw new IOException()))
                    throw new IOException("Installed client is still running.");
            }
            catch (System.ComponentModel.Win32Exception) when (process.HasExited) { }
            catch (InvalidOperationException) when (process.HasExited) { }
        }
    }
    private sealed record InstallerProcess(int Pid, long StartTicks, string Path);
    private void RequireNoInstaller() => RequireNoInstaller(_plan, _root);
    internal static void RequireNoInstaller(InstalledUpdatePlan plan, string root, Func<Guid>? bootId = null)
    {
        var state = InstalledUpdateFiles.Read<InstalledUpdateTransaction.State>(Path.Combine(root, "installed-state.json"), 8192);
        var installing = state.Phase == "installing";
        // A later Windows boot proves every installer process has exited, even when
        // the interruption left no process record to check.
        if (installing && state.BootId is { } prior && prior != Guid.Empty &&
            InstalledUpdateBoot.TryRead(bootId) is { } now && now != prior) return;
        var path = Path.Combine(root, "installer-process.json");
        if (!File.Exists(path)) {
            if (installing) throw new IOException("Installer exit cannot be proved; recovery requires a later Windows boot.");
            return;
        }
        var record = InstalledUpdateFiles.Read<InstallerProcess>(path, 16384);
        if (record.Path != Path.Combine(root, plan.InstallerName) || record.Pid <= 0 || record.StartTicks <= 0) throw new InvalidDataException();
        try { using var process = Process.GetProcessById(record.Pid);
            if (!process.HasExited && process.StartTime.ToUniversalTime().Ticks == record.StartTicks) throw new IOException("Installer must exit before recovery."); }
        catch (ArgumentException) { }
    }
    public void Dispose() { _healthConfirmed?.Dispose(); _exitRevoked?.Dispose(); _probeProcess?.Dispose(); _installerLease?.Dispose(); _client?.Dispose(); _host?.Dispose(); _installProcess?.Dispose(); _activation.Dispose(); }
}

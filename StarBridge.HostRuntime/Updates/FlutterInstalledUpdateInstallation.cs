using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;

namespace StarBridge.HostRuntime.Updates;

/// <summary>Installed-product composition only. The downloaded EXE and helper are
/// leased/verified independently on both sides of the guarded exit handshake.</summary>
public sealed partial class FlutterInstalledUpdateInstallation : IDisposable
{
    private readonly FlutterInstallerUpdateSource _source;
    private readonly InstalledUpdateRegistration _registration;
    private readonly Process _client;
    private readonly string _dataRoot;
    private readonly Func<InstalledUpdateRegistration> _readRegistration;
    private VerifiedInstallerDownload? _download;
    private string? _root;
    private Process? _helper;
    private bool _handedOff, _disposed;
    private bool _silent;
    private InstalledUpdateStaging _own = new();
    private readonly CancellationTokenSource _lifetime = new();
    private readonly SemaphoreSlim _work = new(1, 1);
    // Three times the ten-minute limit on preparing an update.
    private static readonly TimeSpan AbandonedAfter = TimeSpan.FromMinutes(30);
    public FlutterUpdateInstallation Installation { get; }

    internal FlutterInstalledUpdateInstallation(FlutterInstallerUpdateSource source, InstalledUpdateRegistration registration,
        Process client, string dataRoot, Func<InstalledUpdateRegistration>? readRegistration = null)
    {
        _source = source; _registration = registration; _client = client; _dataRoot = dataRoot;
        _readRegistration = readRegistration ?? InstalledUpdateRegistration.Read;
        Installation = new FlutterUpdateInstallation(StageAsync, HandoffAsync) { CheckRecoveryAsync = CheckRecoveryAsync };
    }

    public static FlutterInstalledUpdateInstallation? TryCreate(IApplicationUpdateSource source, Process client, string dataRoot)
    {
        if (!OperatingSystem.IsWindows() || source is not FlutterInstallerUpdateSource installer) return null;
        try {
            var record = InstalledUpdateRegistration.Read(); record.RequireShape();
            var root = record.Directory;
            if (!InstalledUpdateRegistration.Same(client.MainModule?.FileName, Path.Combine(root, "starbridge_flutter.exe")) ||
                !InstalledUpdateRegistration.Same(Environment.ProcessPath, Path.Combine(root, "native_host", "StarBridge.NativeHost.exe"))) return null;
            return new(installer, record, client, InstalledUpdateFiles.Normalize(dataRoot));
        } catch { return null; }
    }

    private void RequireOriginal()
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (_registration != _readRegistration()) throw new InvalidDataException("Installation registration changed.");
        _client.Refresh();
        if (_client.HasExited) throw new IOException("Original client exited.");
        _registration.Require(_client.MainModule?.FileName ?? "", Environment.ProcessPath ?? "", _dataRoot);
    }

    private async Task<string> StageAsync(string version, Action<FlutterUpdateProgress>? progress, CancellationToken cancellation,
        FlutterUpdatePreparationDiagnostics? diagnostics)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _lifetime.Token);
        var token = timeout.Token;
        // The user's own update wins over background staging, which lets go at once.
        CancelStaging();
        if (!await _work.WaitAsync(ManualYield, token)) throw new InvalidOperationException("Update already active.");
        try {
            if (diagnostics is not null) diagnostics.Step = "registration";
            if (_handedOff) throw new InvalidOperationException("Update handoff already accepted.");
            if (_silentRecheck is not null) throw new InvalidOperationException("Silent update already active.");
            _silent = false;
            if (_recovery is not null) {
                if (version != _recovery.Plan.CurrentVersion) throw new InvalidOperationException("Recovery version changed.");
                return await StageRecoveryAsync(token);
            }
            timeout.CancelAfter(UpdateTimeBudget.Preparation);
            RequireOriginal();
            if (diagnostics is not null) diagnostics.Step = "prune";
            ReleaseUnhandedAttempt();
            using var gate = AcquirePreparationGate(_registration.Directory);
            var root = CreatePreparationWorkspace(_registration.Directory, diagnostics: diagnostics);
            _root = root;
            _download = await _source.DownloadAsync(root, version, progress, token, diagnostics);
            _own.Add(new(Path.GetFileName(_download.Path), new FileInfo(_download.Path).Length, _download.Manifest.DownloadSha256.ToLowerInvariant()));
            FlutterDeltaUpdates.RequireHelperCapability(_download.Patch, _registration.Version);
            token.ThrowIfCancellationRequested();
            if (diagnostics is not null) diagnostics.Step = "registration";
            RequireOriginal();
            return _download.Path;
        }
        catch { if (_recovery is null) ReleaseUnhandedAttempt(); throw; }
        finally { _work.Release(); ResumeStaging(); }
    }

    // Caller holds the preparation gate through workspace creation and download.
    internal static string CreatePreparationWorkspace(string installation,
        Func<InstalledUpdateRegistration>? readRegistration = null, FlutterUpdatePreparationDiagnostics? diagnostics = null,
        Action<string, string>? archiveMove = null, Action<string>? archiveCheck = null)
    {
        if (diagnostics is not null) diagnostics.Step = "prune";
        PruneCompleted(installation, readRegistration, archiveMove: archiveMove, archiveCheck: archiveCheck);
        if (diagnostics is not null) diagnostics.Step = "staging";
        var root = Path.Combine(Path.GetDirectoryName(installation)!, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
        InstalledUpdateFiles.RequireSibling(installation, root);
        if (Directory.Exists(root)) throw new IOException();
        Directory.CreateDirectory(root);
        return root;
    }

    private async Task HandoffAsync(string artifact, CancellationToken cancellation)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _lifetime.Token);
        timeout.CancelAfter(_recovery is null ? TimeSpan.FromMinutes(2) : TimeSpan.FromMinutes(5));
        var token = timeout.Token;
        CancelStaging();
        if (!await _work.WaitAsync(ManualYield, token)) throw new InvalidOperationException("Update already active.");
        try {
            if (_recovery is not null) { await HandoffRecoveryAsync(artifact, token); return; }
            FlutterDeltaUpdates.RequireHelperCapability(_download?.Patch, _registration.Version);
            RequireOriginal();
            if (_handedOff || _root is null || _download is null || artifact != _download.Path) throw new InvalidOperationException("Prepared installer is no longer available.");
            _source.RequireCurrentChannel(_download);
            using var gate = AcquirePreparationGate(_registration.Directory);
            var (helper, _, lease) = await PrepareHelperAsync(artifact, token);
            using var helperLease = lease;
            await LaunchHelperAsync(helper, token);
        }
        catch (Exception error) {
            if (_recovery is not null) {
                if (error is not OperationCanceledException) { _failedRecovery = _recovery.State.Nonce; _recovery = null; }
                RecoveryDiagnostic(error);
            }
            // Never remove a journal which may be needed to explain an uncertain
            // handoff. A new attempt cannot silently replace it.
            if (_root is not null && !File.Exists(Path.Combine(_root, "installed-state.json"))) ReleaseUnhandedAttempt();
            throw;
        }
        finally { _work.Release(); ResumeStaging(); }
    }

    // Caller holds _work and the preparation gate. Leaves a complete plan behind.
    private async Task<(string Helper, InstalledUpdatePlan Plan, FileStream Lease)> PrepareHelperAsync(string artifact, CancellationToken token)
    {
            var root = _root!;
            var maintenance = Path.Combine(_registration.Directory, "native_host", "maintenance");
            var helperSource = Path.Combine(maintenance, "StarBridge.UpdateHelper.exe");
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(helperSource, _registration.Version, token);
            InstalledUpdateFiles.Tree(maintenance);
            var helperRoot = Path.Combine(root, "helper");
            Directory.CreateDirectory(helperRoot);
            // Copy the complete helper runtime out of the directory Inno replaces.
            // The current package owns these dependencies; no remote helper URL.
            foreach (var source in Directory.EnumerateFiles(maintenance, "*", SearchOption.AllDirectories)) {
                token.ThrowIfCancellationRequested();
                InstalledUpdateFiles.Plain(source);
                var target = Path.Combine(helperRoot, Path.GetRelativePath(maintenance, source));
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                var described = InstalledUpdatePreservation.Describe(maintenance, source);
                _own.Add(described with { Path = "helper/" + described.Path });
                using var input = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read);
                using var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                // Stops between files, so that stopping never leaves half of one.
                await input.CopyToAsync(output, CancellationToken.None); output.Flush(true);
            }
            var helper = Path.Combine(helperRoot, "StarBridge.UpdateHelper.exe");
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(helper, _registration.Version, token);
            var helperLease = new FileStream(helper, FileMode.Open, FileAccess.Read, FileShare.Read);
            try {
            using var host = Process.GetCurrentProcess();
            var plan = CreatePlan(host, artifact) with {
                HelperFiles = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.DescribeHelper(root, helperRoot)),
                PreviousMetadata = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.PreviousMetadata(_registration.Directory, _registration.Version)) };
            plan.Validate(root);
            var manifest = Path.Combine(root, "installer-manifest.json");
            InstalledUpdateFiles.Write(manifest, _download!.SignedManifest);
            _own.Add(InstalledUpdatePreservation.Describe(root, manifest));
            plan = plan with { HelperFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.Unpack(plan.HelperFiles),
                InstalledUpdatePreservation.Describe(root, manifest)]) };
            var planPath = Path.Combine(root, InstalledUpdatePlan.FileName);
            InstalledUpdateFiles.Write(planPath, plan);
            _own.Add(InstalledUpdatePreservation.Describe(root, planPath)); // Last: until it goes it proves the others.
            return (helper, plan, helperLease);
            } catch { helperLease.Dispose(); throw; }
    }

    private async Task LaunchHelperAsync(string helper, CancellationToken token)
    {
            if (_silentRecheck is not null) await _silentRecheck(token);
            _source.RequireCurrentChannel(_download!);
            _helper = await FlutterUpdateHandoff.StartInstalledAsync(helper, Path.Combine(_root!, InstalledUpdatePlan.FileName), token);
            if (_silent) {
                token.ThrowIfCancellationRequested();
                if (_silentRecheck is not null) await _silentRecheck(token);
                lock (_exitPermitGate) {
                    token.ThrowIfCancellationRequested();
                    if (_exitRevoked) throw new OperationCanceledException();
                    using var permission = new UpdateStartPermission(token, SilentUpdatePolicy.HandoffBudget);
                    try {
                        permission.Start(token, () => { InstalledUpdateExitPermit.Grant(_root); return true; });
                        permission.RequireCurrent(token);
                    } catch { InstalledUpdateExitPermit.Revoke(_root); throw; }
                }
            }
            _handedOff = true;
            // The helper's independent validated read lease now owns the artifact.
            _download!.Dispose(); _download = null;
    }

    internal InstalledUpdatePlan CreatePlan(Process host, string artifact)
    {
        var download = _download ?? throw new InvalidOperationException("Prepared installer is no longer available.");
        return new InstalledUpdatePlan(1, _registration.Directory, _registration.Version, _dataRoot,
            _client.Id, _client.StartTime.ToUniversalTime().Ticks, host.Id, host.StartTime.ToUniversalTime().Ticks, Path.GetFileName(artifact))
            { Silent = _silent, TestChannel = download.TestChannel, Patch = download.Patch,
                TargetVersion = download.Version, PackageSha256 = download.Manifest.DownloadSha256.ToLowerInvariant() };
    }

    private void ReleaseUnhandedAttempt(CancellationToken token = default)
    {
        if (_handedOff) return;
        _download?.Dispose(); _download = null;
        ForgetStaged();
        var own = _own;
        _own = new();
        if (_root is not { } root) return;
        _root = null;
        // A started helper holds this gate; its files and its journal are not ours to touch.
        try {
            using var idle = AcquireGate(_registration.Directory, "");
            if (!HasTransaction(root) && own.Delete(root, token)) DeleteOwnedWorkspace(_registration.Directory, root);
        }
        catch (IOException) { } catch (OperationCanceledException) { }
    }

    private static bool HasTransaction(string root) => File.Exists(Path.Combine(root, "installed-state.json")) ||
        Directory.Exists(Path.Combine(root, "previous")) || Directory.Exists(Path.Combine(root, "failed"));

    // At most one pending workspace per installed product. Completed upgrades,
    // completed rollbacks and untouched failed handoffs retire on the NEXT update.
    // Superseded transactions get independent retention, then content-proven
    // cleanup. Unproven files are kept in same-volume sibling archives.
    internal static void PruneCompleted(string installation, Func<InstalledUpdateRegistration>? readRegistration = null,
        Func<Guid>? createArchiveId = null, Action<string, string>? archiveMove = null, Action<string>? archiveCheck = null)
    {
        foreach (var directory in Directory.EnumerateDirectories(Path.GetDirectoryName(installation)!, InstalledUpdateFiles.Prefix + "*")) {
            InstalledUpdateFiles.RequireSibling(installation, directory);
            var planPath = Path.Combine(directory, InstalledUpdatePlan.FileName);
            var statePath = Path.Combine(directory, "installed-state.json");
            var hasPlan = File.Exists(planPath);
            if (hasPlan) {
                InstalledUpdatePlan owner;
                try { owner = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath, 131072); }
                catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { continue; } // Another installation's cleanup got there first.
                owner.Validate(directory);
                if (!InstalledUpdateRegistration.Same(owner.Installation, installation)) continue;
            }
            if (!File.Exists(statePath)) { RetireAbandoned(installation, directory); continue; }
            if (!hasPlan) {
                using var idleOrphan = AcquireGate(installation, "");
                var orphan = new InstalledUpdateTransaction(installation, directory).Read();
                // Earlier cleanup could lose the plan first. Terminal journals,
                // or an untouched handoff with no trees moved, establish safety.
                if (orphan.Phase is not ("committed" or "rolled-back" or "prepared" or "not-started") ||
                    orphan.Phase is "prepared" or "not-started" && (Directory.Exists(Path.Combine(directory, "previous")) ||
                        Directory.Exists(Path.Combine(directory, "failed")))) throw new IOException("Previous update requires recovery.");
                InstalledUpdatePreservation.Archive(installation, directory, archiveMove);
                continue;
            }
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath, 131072);
            plan.Validate(directory);
            var state = InstalledUpdateFiles.Read<InstalledUpdateTransaction.State>(statePath, 8192);
            var current = (readRegistration ?? InstalledUpdateRegistration.Read)();
            current.RequireShape();
            if (!InstalledUpdateRegistration.Same(current.Directory, installation) ||
                !InstalledUpdateRegistration.Same(plan.Installation, installation) ||
                state.SchemaVersion != 1 || state.Installation != installation ||
                state.Nonce is not { Length: 64 } || state.Nonce.Any(c => !Uri.IsHexDigit(c)) ||
                state.Phase is not ("prepared" or "not-started" or "applying" or "moving-old" or "copying" or "verifying" or "installing" or
                    "probing" or "committed" or "rolling-back" or "restored" or "rolled-back"))
                throw new IOException("Previous update requires recovery.");
            // A third version supersedes the transaction, as does reinstalling
            // the original after a committed upgrade. No manifest is read here.
            var currentVersion = ApplicationUpdateVersion.Parse(current.Version);
            var superseded = currentVersion != ApplicationUpdateVersion.Parse(state.Version) &&
                (currentVersion != ApplicationUpdateVersion.Parse(plan.CurrentVersion) || state.Phase == "committed");
            IDisposable? acquiredHealth = null;
            LaunchHealth? activeHealth = null;
            if (plan.Silent && state.Phase == "committed") {
                try {
                    acquiredHealth = InstalledLaunchHealth.Lock(Path.GetFileName(directory)[InstalledUpdateFiles.Prefix.Length..]);
                    if (File.Exists(Path.Combine(installation, InstalledLaunchHealth.FileName))) activeHealth = InstalledLaunchHealth.Read(installation);
                } catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException or ArgumentException) {
                    acquiredHealth?.Dispose();
                    continue; // Metadata is a hint; an owned committed workspace may stay.
                }
            }
            using var healthLock = acquiredHealth;
            // Keep each protected backup in its own transaction. A subsequent
            // update can create a fresh workspace without destroying this one.
            if (plan.Silent && state.Phase == "committed" && Directory.Exists(Path.Combine(directory, "previous"))) {
                var retention = Path.Combine(directory, "health-retention.json");
                if (!File.Exists(retention)) {
                    if (!superseded) continue;
                    if (state.SupersededAt is null) {
                        using var idleRetention = AcquireGate(installation, "");
                        if (state != new InstalledUpdateTransaction(installation, directory).Read()) continue;
                        try { InstalledUpdateFiles.Write(statePath, state with { SupersededAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds() }, true); }
                        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException) { }
                        continue;
                    }
                    if (state.SupersededAt <= 0 || DateTimeOffset.UtcNow.ToUnixTimeSeconds() - state.SupersededAt < 3 * 86400) continue;
                } else {
                    try {
                        var health = InstalledUpdateFiles.Read<LaunchHealth>(retention, 2048);
                        InstalledLaunchHealth.Validate(health);
                        if (health.Nonce != state.Nonce || health.Version != state.Version ||
                            InstalledLaunchHealth.Root(installation, health) != directory) continue;
                        if (superseded ? DateTimeOffset.UtcNow.ToUnixTimeSeconds() - health.InstalledAt < 3 * 86400 :
                            !InstalledLaunchHealth.CanPrune(health, DateTimeOffset.UtcNow)) continue;
                    } catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or System.Text.Json.JsonException or ArgumentException) { continue; }
                }
            }
            var matchesOriginal = currentVersion == ApplicationUpdateVersion.Parse(plan.CurrentVersion);
            var matchesTarget = currentVersion == ApplicationUpdateVersion.Parse(state.Version);
            if (!matchesTarget && (!matchesOriginal || state.Phase == "committed")) {
                using var idleArchive = AcquireGate(installation, "");
                if (current != (readRegistration ?? InstalledUpdateRegistration.Read)())
                    throw new IOException("Installation registration changed.");
                if (plan != InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath, 131072) ||
                    state != InstalledUpdateFiles.Read<InstalledUpdateTransaction.State>(statePath, 8192))
                    throw new IOException("Update workspace changed.");
                if (plan.Silent || plan.PreviousMetadata is not null || state.InstalledMetadata is not null ||
                    plan.HelperFiles is not null || plan.PackageSha256 is not null) DeleteOwnedWorkspace(installation, directory, archiveMove, archiveCheck);
                else {
                    // Legacy/manual transactions have no retention receipt. Keep
                    // their entire recovery archive; a failed archive is nonfatal.
                    var archive = Path.Combine(Path.GetDirectoryName(installation)!, ".starbridge-retired-update-" +
                        (createArchiveId ?? Guid.NewGuid)().ToString("N"));
                    try {
                        (archiveCheck ?? InstalledUpdateFiles.Tree)(directory);
                        InstalledUpdateFiles.Plain(archive);
                        (archiveMove ?? Directory.Move)(directory, archive);
                    } catch (IOException) { } catch (UnauthorizedAccessException) { }
                }
                Auth.ScmAuthDiagnostics.Write("installed-update", "stale-transaction-retired", Directory.Exists(directory) ? "kept" : "completed");
                continue;
            }
            var final = state.Phase == "committed" && matchesTarget ||
                state.Phase == "rolled-back" && current.Version == plan.CurrentVersion;
            var untouched = state.Phase is "prepared" or "not-started" && current.Version == plan.CurrentVersion &&
                !Directory.Exists(Path.Combine(directory, "previous")) && !Directory.Exists(Path.Combine(directory, "failed"));
            if (!final && !untouched)
                throw new IOException("Previous update requires recovery.");
            // A live external helper retains this same named installation gate.
            using var idle = AcquireGate(installation, "");
            DeleteOwnedWorkspace(installation, directory, archiveMove, archiveCheck);
            if (activeHealth is not null && activeHealth.Nonce == state.Nonce && activeHealth.Version == state.Version &&
                InstalledLaunchHealth.Root(installation, activeHealth) == directory) {
                try { InstalledLaunchHealth.Write(installation, activeHealth with { Retired = true, Pending = false }); }
                catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException) { }
            }
        }
    }

    // The helper journals before it touches the installation, so a workspace with no
    // journal is a download cache a stopped Host left behind. Left in place it would
    // refuse every later update. Names and age confer no deletion authority:
    // old unproven caches are archived intact. Recent workspaces stay in place.
    // The gate refuses while a helper runs.
    private static void RetireAbandoned(string installation, string directory)
    {
        try {
            if (Directory.Exists(Path.Combine(directory, "previous")) || Directory.Exists(Path.Combine(directory, "failed")))
                throw new IOException("An incomplete update workspace needs inspection.");
            if (DateTime.UtcNow - Directory.GetCreationTimeUtc(directory) < AbandonedAfter) return;
            using var idle = AcquireGate(installation, "");
            // A filename is only a reason to check liveness, never deletion proof.
            // Keep a Host's still-leased staged installer at its original path.
            foreach (var file in Directory.EnumerateFiles(directory, "installer-*.exe")) {
                if (!Guid.TryParseExact(Path.GetFileName(file)[10..^4], "N", out _)) continue;
                try {
                    InstalledUpdateFiles.Plain(file);
                    using var lease = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.None);
                } catch (IOException) { return; } catch (UnauthorizedAccessException) { return; }
            }
            // No journal has proved this cache finished/superseded. Preserve the
            // stricter namespace refusal for abandoned, unclassified workspaces.
            InstalledUpdateFiles.Tree(directory);
            DeleteOwnedWorkspace(installation, directory);
        }
        catch (DirectoryNotFoundException) { } // Another cleanup got there first.
    }

    internal static void DeleteOwnedWorkspace(string installation, string root, Action<string, string>? archiveMove = null,
        Action<string>? archiveCheck = null)
    {
        InstalledUpdateFiles.RequireSibling(installation, root);
        if (!Directory.Exists(root)) return;
        try {
            (archiveCheck ?? InstalledUpdateFiles.Tree)(root);
            var planPath = Path.Combine(root, InstalledUpdatePlan.FileName);
            if (File.Exists(planPath)) {
                var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath);
                plan.Validate(root);
                if (!InstalledUpdateRegistration.Same(plan.Installation, installation)) throw new InvalidDataException();
                InstalledUpdatePreservation.KeepWorkspace(installation, root, plan.DataRoot, archiveMove);
                return;
            }
            // No content record means no deletion authority, regardless of names.
            InstalledUpdatePreservation.Archive(installation, root, archiveMove);
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException) { }
    }
    private static IDisposable AcquirePreparationGate(string installation) => AcquireGate(installation, "Prepare.");
    internal const string ActiveUpdateMessage = "An installed update is already active.";
    internal static IDisposable AcquireGate(string installation, string suffix)
    {
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(installation.ToUpperInvariant())));
        var semaphore = new Semaphore(1, 1, "Local\\StarBridge.InstalledUpdate." + suffix + id);
        if (!semaphore.WaitOne(0)) { semaphore.Dispose(); throw new IOException(ActiveUpdateMessage); }
        return new Gate(semaphore);
    }
    private sealed class Gate(Semaphore semaphore) : IDisposable { public void Dispose() { semaphore.Release(); semaphore.Dispose(); } }

    public void Dispose()
    {
        _disposed = true; _lifetime.Cancel();
        // Background staging stops at the cancellation above; let it remove its files.
        if (_work.Wait(_staging is null ? TimeSpan.Zero : StagingYield)) {
            try { if (!_handedOff && (_root is null || !File.Exists(Path.Combine(_root, "installed-state.json")))) ReleaseUnhandedAttempt(); }
            catch (IOException) { } catch (UnauthorizedAccessException) { }
            finally { _work.Release(); }
        }
        _helper?.Dispose();
    }
}

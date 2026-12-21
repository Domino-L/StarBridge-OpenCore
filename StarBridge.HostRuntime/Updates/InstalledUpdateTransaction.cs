using System.Security.Cryptography;

namespace StarBridge.HostRuntime.Updates;

internal interface IInstalledUpdateOperations
{
    void ValidateOriginal();
    void CaptureRegistration(string path);
    void RestoreRegistration(string path);
    Task WaitForOwnersAsync(CancellationToken cancellation);
    Task InstallAsync(CancellationToken cancellation);
    Task<bool> ProbeAsync(string version, string nonce, CancellationToken cancellation);
    Task StopCandidateAsync(CancellationToken cancellation);
    Task RestartRestoredAsync(CancellationToken cancellation);
    void CommitRestoration() { }
    void RequireReplacementAllowed() { }
    void ArmRecovery() { }
    void RemoveRecovery() { }
    void RequireRecoveryReplacementAllowed() { }
    FlutterPayloadFile[] PreservationFiles => [];
    Task VerifyCommittedAsync(string version, CancellationToken cancellation) =>
        Task.FromException(new InvalidDataException("Committed installation has not been verified."));
    bool IsPatch => false;
    Task PreparePatchAsync(CancellationToken cancellation) => Task.CompletedTask;
    Task CopyPreviousAsync(string previous, CancellationToken cancellation) => Task.CompletedTask;
    Task VerifyPayloadAsync(CancellationToken cancellation) => Task.CompletedTask;
    void MarkPatchFailed() { }
}

/// <summary>Inno-managed upgrade, not a portable ZIP swap. The old directory,
/// uninstaller and registry snapshot remain together until healthy startup.
/// This helper runs outside both old and new installations.</summary>
internal sealed class InstalledUpdateTransaction
{
    internal sealed record State(int SchemaVersion, string Installation, string Version, string Nonce, string Phase) {
        public Guid? BootId { get; init; }
        public string? OwnedFiles { get; init; }
        public string? PreviousRuntime { get; init; }
        public string? InstalledMetadata { get; init; }
        public long? SupersededAt { get; init; }
        public RollbackAuthorization? HealthRollbackAuthorization { get; init; }
    }
    internal sealed record RollbackAuthorization(string Installation, string Workspace, string Version, string Nonce);
    internal static bool HasRollbackAuthorization(string root, State state) =>
        state.Phase is "rolling-back" or "restored" or "rolled-back" &&
        state.HealthRollbackAuthorization == new RollbackAuthorization(state.Installation, root, state.Version, state.Nonce);
    private readonly string _installation, _root;
    private readonly TimeSpan _deadline;
    private readonly bool _silent;
    private readonly Action<string, string> _move;
    private string StatePath => Path.Combine(_root, "installed-state.json");
    private string Backup => Path.Combine(_root, "previous");
    private string Failed => Path.Combine(_root, "failed");
    private string Registration => Path.Combine(_root, "registration.json");
    internal InstalledUpdateTransaction(string installation, string root, TimeSpan? deadline = null, bool silent = false,
        Action<string, string>? move = null)
    {
        _installation = InstalledUpdateFiles.Normalize(installation);
        _root = InstalledUpdateFiles.Normalize(root);
        InstalledUpdateFiles.RequireSibling(_installation, _root);
        _deadline = deadline ?? TimeSpan.FromMinutes(2);
        _silent = silent;
        _move = move ?? Directory.Move;
        if (_deadline <= TimeSpan.Zero || _deadline > TimeSpan.FromMinutes(2)) throw new ArgumentOutOfRangeException(nameof(deadline));
    }

    internal async Task<string> ApplyAsync(string version, IInstalledUpdateOperations operations,
        Func<CancellationToken, Task> prepared, CancellationToken cancellation = default,
        Action<State>? committing = null)
    {
        _ = ApplicationUpdateVersion.Parse(version);
        using var gate = Lock();
        using var entry = InstalledUpdateClientEntry.Acquire(_installation);
        if (File.Exists(StatePath) || Directory.Exists(Backup) || Directory.Exists(Failed))
            throw new InvalidOperationException("Existing update requires recovery.");
        operations.ValidateOriginal();
        operations.CaptureRegistration(Registration);
        var state = new State(1, _installation, version, Convert.ToHexString(RandomNumberGenerator.GetBytes(32)), "prepared") {
            BootId = InstalledUpdateBoot.TryRead(), OwnedFiles = InstalledUpdatePreservation.Pack([
                InstalledUpdatePreservation.Describe(_root, Registration),
                new("installed-transaction.lock", 0, Convert.ToHexString(SHA256.HashData([])).ToLowerInvariant())]) };
        Write(state);
        // Failure to stop both original owners never permits moving files,
        // restoring registration, killing them, or starting a duplicate client.
        try {
            await Bound(prepared, cancellation);
            await Bound(operations.WaitForOwnersAsync, cancellation);
        }
        catch { Write(state with { Phase = "not-started" }); return "not-started"; }
        try {
            operations.ValidateOriginal();
            await operations.PreparePatchAsync(cancellation);
        }
        catch { Write(state with { Phase = "not-started" }); operations.MarkPatchFailed(); throw; }
        try
        {
            InstalledUpdateFiles.Tree(_installation);
            InstalledUpdateFiles.Tree(_root);
            // Last independent observations, after owners exit and patch prep.
            try { cancellation.ThrowIfCancellationRequested(); operations.RequireReplacementAllowed(); }
            catch { Write(state with { Phase = "not-started" }); return "not-started"; }
            // Reserve room for the longest runner a later health rollback can
            // create in this workspace, before the first directory rename.
            InstalledUpdateRecoveryEntry.RequireForwardCommands(_root);
            operations.ArmRecovery();
            state = state with { PreviousRuntime = InstalledUpdatePreservation.RuntimeMetadata(_installation) };
            Write(state with { Phase = "moving-old" });
            try { cancellation.ThrowIfCancellationRequested(); operations.RequireReplacementAllowed(); }
            catch {
                Write(state with { Phase = "not-started" });
                operations.RemoveRecovery();
                return "not-started";
            }
            _move(_installation, Backup);
            if (operations.IsPatch) {
                Write(state with { Phase = "copying" });
                await operations.CopyPreviousAsync(Backup, cancellation);
            }
            Write(state with { Phase = "installing" });
            using (var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation)) {
                timeout.CancelAfter(TimeSpan.FromMinutes(10));
                // Cancellation may leave the installer active. StopCandidateAsync
                // must prove it exited before rollback can touch any files.
                await operations.InstallAsync(timeout.Token);
            }
            InstalledUpdateFiles.Tree(_installation);
            state = state with { OwnedFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.Unpack(state.OwnedFiles), .. operations.PreservationFiles]) };
            Write(state with { Phase = "verifying" });
            await operations.VerifyPayloadAsync(cancellation);
            state = state with { InstalledMetadata = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.PreviousMetadata(_installation, version)) };
            Write(state with { Phase = "probing" });
            using (var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation)) {
                timeout.CancelAfter(_deadline);
                if (!await operations.ProbeAsync(version, state.Nonce, timeout.Token))
                    throw new InvalidDataException("New client did not confirm startup.");
            }
            cancellation.ThrowIfCancellationRequested();
            committing?.Invoke(state with { Phase = "committed" });
            Write(state with { Phase = "committed" });
            operations.RemoveRecovery();
            entry.Dispose();
            return "committed";
        }
        catch
        {
            try { operations.MarkPatchFailed(); }
            finally { await RollbackAsync(state, operations, entry); }
            return "rolled-back";
        }
    }

    internal async Task<string> RecoverAsync(IInstalledUpdateOperations operations,
        Func<CancellationToken, Task>? prepared = null, bool healthRollback = false)
    {
        var state = Read();
        using var gate = Lock();
        using var entry = InstalledUpdateClientEntry.Acquire(_installation);
        if (state != Read()) throw new IOException("Recovery journal changed.");
        if (healthRollback && state.Phase != "committed" && !HasRollbackAuthorization(_root, state))
            throw new InvalidDataException("Health rollback has no matching durable authorization.");
        if (state.Phase is "rolled-back" or "not-started" || state.Phase == "committed" && !healthRollback) {
            operations.RemoveRecovery(); return state.Phase;
        }
        if (prepared is not null) await Bound(prepared, CancellationToken.None);
        await Bound(operations.WaitForOwnersAsync, CancellationToken.None);
        try { operations.MarkPatchFailed(); }
        finally { await RollbackAsync(state, operations, entry, healthRollback); }
        return "rolled-back";
    }

    private async Task RollbackAsync(State state, IInstalledUpdateOperations operations, IDisposable entry, bool healthRollback = false)
    {
        await Bound(operations.StopCandidateAsync, CancellationToken.None);
        InstalledUpdateFiles.Tree(_root);
        if (Directory.Exists(_installation)) InstalledUpdateFiles.Tree(_installation);
        var backupExists = Directory.Exists(Backup);
        var phase = Read().Phase;
        if (!backupExists && phase is not ("prepared" or "moving-old" or "restored"))
            throw new InvalidDataException("Previous installation is not recoverable.");
        if (backupExists)
        {
            var movedCandidate = false;
            try {
                operations.RequireRecoveryReplacementAllowed();
                // Verify and persist RunOnce before journaling replacement
                // intent. Its automatic entry defers without durable authority.
                operations.ArmRecovery();
                if (healthRollback) state = state with { HealthRollbackAuthorization =
                    new(_installation, _root, state.Version, state.Nonce) };
                Write(state with { Phase = "rolling-back" });
                if (Directory.Exists(_installation)) {
                    if (Directory.Exists(Failed)) throw new IOException("Failed installation slot occupied.");
                    _move(_installation, Failed);
                    movedCandidate = true;
                }
                // Persist restoration intent BEFORE moving: if backup disappears on
                // a crash, the destination is the original only in this phase.
                Write(state with { Phase = "restored" });
                _move(Backup, _installation);
            }
            catch {
                // If restoring previous fails, put back only the candidate THIS
                // invocation just moved. Keep previous/journal/attempt intact.
                // A recoverable rename failure must not remove the launch path.
                if (movedCandidate && !Directory.Exists(_installation) && Directory.Exists(Backup)) {
                    try {
                        InstalledUpdateFiles.RequireSibling(_installation, _root);
                        InstalledUpdateFiles.Tree(Failed);
                        _move(Failed, _installation);
                    } catch { /* A volume/access failure can also deny compensation. */ }
                }
                // Failed renames may leave the committed candidate untouched or
                // successfully compensated. Verify files AND registration first.
                if (state.Phase == "committed" && Directory.Exists(Backup) &&
                    Directory.Exists(_installation) && !Directory.Exists(Failed)) {
                    try {
                        InstalledUpdateFiles.Tree(_installation);
                        await Bound(ct => operations.VerifyCommittedAsync(state.Version, ct), CancellationToken.None);
                        Write(state with { Phase = "committed" });
                        operations.RemoveRecovery();
                    } catch { /* Keep intermediate intent when verification fails. */ }
                }
                throw;
            }
        }
        if (!File.Exists(Path.Combine(_installation, "starbridge_flutter.exe"))) throw new InvalidDataException();
        operations.RestoreRegistration(Registration);
        operations.CommitRestoration();
        // Restoration is durable before starting the old client: its startup
        // check must not mistake a successful recovery for an exhausted retry.
        Write(state with { Phase = "rolled-back" });
        operations.RemoveRecovery();
        entry.Dispose();
        if (!_silent) await Bound(operations.RestartRestoredAsync, CancellationToken.None);
    }

    internal State Read()
    {
        var state = InstalledUpdateFiles.Read<State>(StatePath, 8192);
        if (state.BootId == Guid.Empty || state.SchemaVersion != 1 || state.Installation != _installation || state.Nonce is null ||
            state.Nonce.Length != 64 || state.Nonce.Any(c => !Uri.IsHexDigit(c)) ||
            state.Phase is not ("prepared" or "not-started" or "moving-old" or "copying" or "installing" or "verifying" or "probing" or
                "committed" or "rolling-back" or "restored" or "rolled-back")) throw new InvalidDataException();
        _ = ApplicationUpdateVersion.Parse(state.Version);
        return state;
    }

    private FileStream Lock()
    {
        InstalledUpdateFiles.RequireSibling(_installation, _root);
        InstalledUpdateFiles.Tree(_root);
        return new FileStream(Path.Combine(_root, "installed-transaction.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }
    private void Write(State state) => InstalledUpdateFiles.Write(StatePath, state, replace: true);
    private async Task Bound(Func<CancellationToken, Task> operation, CancellationToken cancellation)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        timeout.CancelAfter(_deadline);
        await operation(timeout.Token);
    }
}

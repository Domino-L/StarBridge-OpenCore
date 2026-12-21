using System.Diagnostics;

namespace StarBridge.HostRuntime.Updates;

public sealed partial class FlutterInstalledUpdateInstallation
{
    private InstalledUpdateRecovery.Candidate? _recovery;
    private string? _reportedRecovery;
    private string? _failedRecovery;
    private string? _recoveryHelper, _recoveryHelperVersion;

    private Task<ApplicationUpdateCheck?> CheckRecoveryAsync(CancellationToken token)
    {
        if (!_work.Wait(0, token)) return Task.FromResult<ApplicationUpdateCheck?>(null);
        try {
            _recovery = null;
            token.ThrowIfCancellationRequested();
            using var preparation = AcquirePreparationGate(_registration.Directory);
            using var idle = AcquireGate(_registration.Directory, "");
            var registration = _readRegistration();
            registration.RequireShape();
            if (!InstalledUpdateRegistration.Same(registration.Directory, _registration.Directory)) throw new InvalidDataException();
            var candidate = InstalledUpdateRecovery.Find(_registration.Directory, _dataRoot, registration.Version);
            if (candidate is null) { _recovery = null; return Task.FromResult<ApplicationUpdateCheck?>(null); }
            if (candidate.State.Phase == "rolled-back") {
                _recovery = null;
                _ = InstalledUpdateRecovery.Attempts(candidate);
                if (_reportedRecovery == candidate.State.Nonce) return Task.FromResult<ApplicationUpdateCheck?>(null);
                _reportedRecovery = candidate.State.Nonce;
                return Task.FromResult<ApplicationUpdateCheck?>(new("recovery-completed"));
            }
            if (_failedRecovery == candidate.State.Nonce ||
                InstalledUpdateRecovery.Attempts(candidate) >= InstalledUpdateRecovery.MaximumAttempts)
                return Task.FromResult<ApplicationUpdateCheck?>(new("recovery-failed"));
            _recovery = candidate;
            return Task.FromResult<ApplicationUpdateCheck?>(new("recovery-required", candidate.Plan.CurrentVersion));
        }
        catch (Exception error) when (error is not OperationCanceledException) {
            RecoveryDiagnostic(error);
            if (error is IOException && error.Message == ActiveUpdateMessage)
                return Task.FromResult<ApplicationUpdateCheck?>(new("channel-unavailable"));
            return Task.FromResult<ApplicationUpdateCheck?>(new("recovery-failed"));
        }
        finally { _work.Release(); }
    }

    private async Task<string> StageRecoveryAsync(CancellationToken token)
    {
        var candidate = _recovery ?? throw new InvalidOperationException();
        using var preparation = AcquirePreparationGate(_registration.Directory);
        using var idle = AcquireGate(_registration.Directory, "");
        try {
            RequireRecoveryOwners(candidate);
            await InstalledUpdateRecovery.ValidateAsync(candidate, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync, token);
            if (InstalledUpdateRecovery.Attempts(candidate) >= InstalledUpdateRecovery.MaximumAttempts) throw new IOException();
            await CopyRecoveryHelperAsync(candidate, token);
            return Path.Combine(candidate.Root, InstalledUpdatePlan.FileName);
        }
        catch (Exception error) {
            if (error is not OperationCanceledException) {
                _failedRecovery = candidate.State.Nonce;
                _recovery = null;
            }
            RecoveryDiagnostic(error);
            throw;
        }
    }

    private async Task HandoffRecoveryAsync(string artifact, CancellationToken token)
    {
        var candidate = _recovery ?? throw new InvalidOperationException();
        if (_handedOff || artifact != Path.Combine(candidate.Root, InstalledUpdatePlan.FileName)) throw new InvalidOperationException();
        using var preparation = AcquirePreparationGate(_registration.Directory);
        var helper = _recoveryHelper ?? throw new InvalidOperationException("Recovery helper was not prepared.");
        using var lease = new FileStream(helper, FileMode.Open, FileAccess.Read, FileShare.Read);
        // The external helper acquires the same gate before its independent
        // validation and receipt. Never wait for a helper while holding it.
        using (AcquireGate(_registration.Directory, "")) {
            RequireRecoveryOwners(candidate);
            await InstalledUpdateRecovery.ValidateAsync(candidate, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync, token,
                helper: helper, helperVersion: _recoveryHelperVersion);
            using var host = Process.GetCurrentProcess();
            _client.Refresh();
            var plan = candidate.Plan with { ClientPid = _client.Id, ClientStartTicks = _client.StartTime.ToUniversalTime().Ticks,
                RecoveryHelper = new(Path.GetRelativePath(candidate.Root, helper).Replace('\\', '/'), _recoveryHelperVersion!, candidate.State.Nonce),
                HelperFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.Unpack(candidate.Plan.HelperFiles),
                    .. InstalledUpdatePreservation.DescribeHelper(candidate.Root, Path.GetDirectoryName(helper)!)]),
                HostPid = host.Id, HostStartTicks = host.StartTime.ToUniversalTime().Ticks };
            plan.Validate(candidate.Root);
            InstalledUpdateRecovery.Begin(candidate);
            InstalledUpdateFiles.Write(artifact, plan, replace: true);
        }
        _helper = await FlutterUpdateHandoff.StartRecoveryAsync(helper, artifact, token);
        _handedOff = true;
    }

    private async Task CopyRecoveryHelperAsync(InstalledUpdateRecovery.Candidate candidate, CancellationToken token)
    {
        var maintenance = Path.Combine(_registration.Directory, "native_host", "maintenance");
        var sourceHelper = Path.Combine(maintenance, "StarBridge.UpdateHelper.exe");
        InstalledUpdateFiles.Tree(maintenance);
        var actual = FlutterInstallerPublisherVerifier.InstalledBinaryVersion(FileVersionInfo.GetVersionInfo(sourceHelper).ProductVersion);
        var version = actual == ApplicationUpdateVersion.Parse(candidate.State.Version) ? candidate.State.Version : candidate.Plan.CurrentVersion;
        await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(sourceHelper, version, token);
        // Never replace the helper left by the interrupted transaction. A crash
        // during this copy leaves only an unused random directory, not a slot
        // which could prevent a later preparation or overwrite foreign files.
        var targetRoot = Path.Combine(candidate.Root, InstalledUpdatePlan.NewRecoveryHelperDirectory());
        Directory.CreateDirectory(targetRoot);
        var createdFiles = new List<string>();
        try {
            foreach (var source in Directory.EnumerateFiles(maintenance, "*", SearchOption.AllDirectories)) {
                token.ThrowIfCancellationRequested();
                InstalledUpdateFiles.Plain(source);
                var target = Path.Combine(targetRoot, Path.GetRelativePath(maintenance, source));
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                using var input = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read);
                using var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                createdFiles.Add(target);
                await input.CopyToAsync(output, token); output.Flush(true);
            }
            var helper = Path.Combine(targetRoot, "StarBridge.UpdateHelper.exe");
            using var lease = new FileStream(helper, FileMode.Open, FileAccess.Read, FileShare.Read);
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(helper, version, token);
            _recoveryHelper = helper; _recoveryHelperVersion = version;
        }
        catch {
            // Delete only the exact new files this attempt created. Retain the
            // random directories and any unexpected additions for diagnostics.
            foreach (var file in createdFiles) {
                try { InstalledUpdateFiles.Plain(file); File.Delete(file); }
                catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
            throw;
        }
    }

    private void RequireRecoveryOwners(InstalledUpdateRecovery.Candidate candidate)
    {
        var registration = _readRegistration();
        registration.RequireShape();
        _client.Refresh();
        if (_disposed || _client.HasExited ||
            !InstalledUpdateRegistration.Same(registration.Directory, candidate.Plan.Installation) ||
            registration.Version != candidate.Plan.CurrentVersion && registration.Version != candidate.State.Version ||
            !InstalledUpdateRegistration.Same(_client.MainModule?.FileName, Path.Combine(registration.Directory, "starbridge_flutter.exe")) ||
            !InstalledUpdateRegistration.Same(Environment.ProcessPath, Path.Combine(registration.Directory, "native_host", "StarBridge.NativeHost.exe")))
            throw new InvalidDataException("Recovery installation changed.");
    }

    private static void RecoveryDiagnostic(Exception error) => Auth.ScmAuthDiagnostics.Write(
        "installed-update", "recovery", "refused", error.GetType().Name);
}

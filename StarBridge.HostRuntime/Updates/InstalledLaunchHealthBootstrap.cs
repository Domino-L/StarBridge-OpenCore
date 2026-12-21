using System.Diagnostics;

namespace StarBridge.HostRuntime.Updates;

public static class InstalledLaunchHealthBootstrap
{
    // Invoked before splash/engine, only for repair or a rollback threshold.
    // Exit 10 is the existing helper's authenticated receipt, not just Process.Start.
    public static async Task<int> RunAsync(string root, int parentPid)
    {
        try {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(145));
            var token = timeout.Token;
            using var parent = Process.GetProcessById(parentPid);
            var executable = parent.MainModule?.FileName ?? throw new InvalidDataException();
            var installation = InstalledUpdateFiles.Normalize(Path.GetDirectoryName(executable)!);
            if (!InstalledUpdateRegistration.Same(executable, Path.Combine(installation, "starbridge_flutter.exe")) ||
                !InstalledUpdateRegistration.Same(Environment.ProcessPath, Path.Combine(installation, "native_host", "StarBridge.NativeHost.exe")))
                throw new InvalidDataException();
            var registration = InstalledUpdateRegistration.Read();
            InstalledUpdateFiles.RequireSibling(installation, root);
            registration.Require(executable, Environment.ProcessPath!,
                InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName), 131072).DataRoot);
            InstalledUpdateRecovery.Candidate candidate;
            LaunchHealth health;
            using (FlutterInstalledUpdateInstallation.AcquireGate(installation, "Prepare."))
            using (FlutterInstalledUpdateInstallation.AcquireGate(installation, "")) {
                InstalledUpdateFiles.RequireSibling(installation, root);
                var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(root, InstalledUpdatePlan.FileName), 131072);
                var state = new InstalledUpdateTransaction(installation, root).Read();
                using (InstalledLaunchHealth.Lock(Path.GetFileName(root)[InstalledUpdateFiles.Prefix.Length..])) {
                    if (File.Exists(Path.Combine(installation, InstalledLaunchHealth.FileName))) health = InstalledLaunchHealth.Read(installation);
                    else health = InstalledLaunchHealth.Create(root, plan, state,
                        new DateTimeOffset(File.GetLastWriteTimeUtc(Path.Combine(root, "installed-state.json"))));
                }
                candidate = InstalledLaunchHealth.CandidateForBootstrap(installation, root, plan, state, health);
                if (registration.Version != health.Version || InstalledUpdateRecovery.Attempts(candidate) >= MaximumHealthHandoffs ||
                    state.HealthRollbackAuthorization is not null) return 0;
                await InstalledUpdateRecovery.ValidateAsync(candidate, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync, token);
                if (!File.Exists(Path.Combine(installation, InstalledLaunchHealth.FileName))) {
                    using (InstalledLaunchHealth.Lock(health.Workspace)) {
                        if (File.Exists(Path.Combine(installation, InstalledLaunchHealth.FileName))) return 0;
                        InstalledLaunchHealth.Write(installation, health);
                    }
                    InstalledLaunchHealth.RepairReceipt(candidate, health);
                    return 0;
                }
                if (health.Failures < 2 && !health.Blocked || health.Attempts is < 1 or > MaximumHealthHandoffs) return 0;
                if (ApplicationUpdateVersion.Parse(plan.CurrentVersion) < new Version(0, 7, 2, 1)) return 0;
                await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(executable, health.Version, token);
                await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(Environment.ProcessPath!, health.Version, token);
            }

            // Copy the current helper runtime outside the installation; the helper
            // left by S2 may predate committed-journal recovery support.
            var maintenance = Path.Combine(installation, "native_host", "maintenance");
            InstalledUpdateFiles.Tree(maintenance);
            await FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync(
                Path.Combine(maintenance, "StarBridge.UpdateHelper.exe"), health.Version, token);
            var helperRoot = Path.Combine(root, InstalledUpdatePlan.NewRecoveryHelperDirectory());
            Directory.CreateDirectory(helperRoot);
            foreach (var source in Directory.EnumerateFiles(maintenance, "*", SearchOption.AllDirectories)) {
                token.ThrowIfCancellationRequested();
                InstalledUpdateFiles.Plain(source);
                var target = Path.Combine(helperRoot, Path.GetRelativePath(maintenance, source));
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                using var input = new FileStream(source, FileMode.Open, FileAccess.Read, FileShare.Read);
                using var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                await input.CopyToAsync(output, token); output.Flush(true);
            }
            var helper = Path.Combine(helperRoot, "StarBridge.UpdateHelper.exe");
            using var lease = new FileStream(helper, FileMode.Open, FileAccess.Read, FileShare.Read);
            using (FlutterInstalledUpdateInstallation.AcquireGate(installation, "Prepare."))
            using (FlutterInstalledUpdateInstallation.AcquireGate(installation, "")) {
                await InstalledUpdateRecovery.ValidateAsync(candidate, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync,
                    token, helper: helper, helperVersion: health.Version);
                using var healthGate = InstalledLaunchHealth.Lock(health.Workspace);
                var current = InstalledLaunchHealth.Read(installation);
                if (current != health || parent.HasExited) return 0;
                using var host = Process.GetCurrentProcess();
                using var runnerConfirmation = InstalledLaunchHealthHandoff.Open(parent.Id, parent.StartTime.ToUniversalTime().Ticks);
                var updated = candidate.Plan with { HealthRollback = true,
                    RecoveryHelper = new(Path.GetRelativePath(root, helper).Replace('\\', '/'), health.Version, candidate.State.Nonce),
                    HelperFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.Unpack(candidate.Plan.HelperFiles), .. InstalledUpdatePreservation.DescribeHelper(root, helperRoot)]),
                    ClientPid = parent.Id, ClientStartTicks = parent.StartTime.ToUniversalTime().Ticks,
                    HostPid = host.Id, HostStartTicks = host.StartTime.ToUniversalTime().Ticks };
                updated.Validate(root);
                await BeginHandoffAsync(candidate, updated, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync, token);
            }
            using var accepted = await FlutterUpdateHandoff.StartRecoveryAsync(helper,
                Path.Combine(root, InstalledUpdatePlan.FileName), token);
            return 10;
        } catch { return 0; } // Fail open to the current client, never a startup loop.
    }

    internal const int MaximumHealthHandoffs = 2;
    // Shared by the real bootstrap and injected offline entry regressions. A
    // second handoff is only for a failure BEFORE durable rollback authority.
    internal static async Task BeginHandoffAsync(InstalledUpdateRecovery.Candidate candidate, InstalledUpdatePlan updated,
        Func<string, string, CancellationToken, Task> verify, CancellationToken token,
        IReadOnlyDictionary<string, string>? trustedKeys = null, Func<InstalledUpdateRegistration>? readRegistration = null)
    {
        var attempts = InstalledUpdateRecovery.Attempts(candidate);
        if (candidate.State.Phase != "committed" || candidate.State.HealthRollbackAuthorization is not null ||
            attempts >= MaximumHealthHandoffs || !updated.HealthRollback || updated.Installation != candidate.Plan.Installation ||
            Directory.Exists(Path.Combine(candidate.Root, "failed")) || !Directory.Exists(candidate.Plan.Installation) ||
            !Directory.Exists(Path.Combine(candidate.Root, "previous"))) throw new IOException("Health handoff unavailable.");
        await InstalledUpdateRecovery.ValidateAsync(candidate, verify, token, trustedKeys);
        var registration = (readRegistration ?? InstalledUpdateRegistration.Read)();
        registration.RequireShape();
        if (!InstalledUpdateRegistration.Same(registration.Directory, candidate.Plan.Installation) ||
            ApplicationUpdateVersion.Parse(registration.Version) != ApplicationUpdateVersion.Parse(candidate.State.Version))
            throw new InvalidDataException("Health handoff registration changed.");
        InstalledUpdateFiles.Tree(candidate.Plan.Installation);
        await verify(Path.Combine(candidate.Plan.Installation, "starbridge_flutter.exe"), candidate.State.Version, token);
        await verify(Path.Combine(candidate.Plan.Installation, "native_host", "StarBridge.NativeHost.exe"), candidate.State.Version, token);
        var runner = InstalledUpdateRecoveryEntry.Runner(candidate.Root, updated, candidate.State);
        await verify(runner.Path, runner.Version, token);
        if (candidate.Plan != InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(candidate.Root, InstalledUpdatePlan.FileName)) ||
            candidate.State != new InstalledUpdateTransaction(candidate.Plan.Installation, candidate.Root).Read()) throw new IOException("Health handoff changed.");
        // A crash between these atomic writes consumes no rename authority. The
        // native preflight counter independently caps even pre-helper crashes.
        InstalledUpdateFiles.Write(Path.Combine(candidate.Root, InstalledUpdatePlan.FileName), updated, true);
        InstalledUpdateFiles.Write(Path.Combine(candidate.Root, InstalledUpdateRecovery.AttemptFile),
            new InstalledUpdateRecovery.Attempt(1, updated.Installation, candidate.State.Nonce, attempts + 1), true);
    }
}

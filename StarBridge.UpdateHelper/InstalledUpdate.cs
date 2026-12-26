using System.Security.Cryptography;
using System.Text;
using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdate
{
    internal static async Task<int> Run(string? path, bool recovery)
    {
        try
        {
            var helper = Environment.ProcessPath ?? throw new InvalidDataException();
            if (path is null) return await InstalledUpdateRecoveryEntry.RecoverAutomaticallyAsync(helper,
                installedPlan => Run(installedPlan, recovery: true));
            var plan = InstalledUpdatePlan.Read(path, helper, recovery);
            var root = Path.GetDirectoryName(Path.GetFullPath(path))!;
            var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(plan.Installation.ToUpperInvariant())));
            using var gate = new Semaphore(1, 1, "Local\\StarBridge.InstalledUpdate." + id);
            if (!gate.WaitOne(0)) return 4;
            var locked = true;
            try {
                using var operations = new InstalledUpdateWindowsOperations(plan, root, recovery);
                var transaction = new InstalledUpdateTransaction(plan.Installation, root, silent: plan.Silent && !plan.HealthRollback);
                if (recovery) {
                    using var validation = new CancellationTokenSource(TimeSpan.FromSeconds(140));
                    var candidate = new InstalledUpdateRecovery.Candidate(root, plan, transaction.Read());
                    var registration = InstalledUpdateRegistration.Read();
                    registration.RequireShape();
                    if (!InstalledUpdateRegistration.Same(registration.Directory, plan.Installation) ||
                        registration.Version != plan.CurrentVersion && registration.Version != candidate.State.Version)
                        throw new InvalidDataException();
                    await InstalledUpdateRecovery.ValidateAsync(candidate, FlutterInstallerPublisherVerifier.VerifyInstalledBinaryAsync, validation.Token);
                    if (plan.HealthRollback) InstalledLaunchHealth.RequireRollback(candidate);
                    var accepted = false;
                    bool restored;
                    try {
                        restored = await transaction.RecoverAsync(operations, async token => {
                            // Only a completely absent handoff context permits manual recovery.
                            // Partial, malformed or disconnected Host contexts still fail closed,
                            // and a health rollback always needs the runner's receipt.
                            await FlutterUpdateHandoff.ReportPreparedAsync(token,
                                required: plan.HealthRollback && !operations.HasDurableRollbackAuthorization());
                            accepted = true;
                        }, plan.HealthRollback) == "rolled-back";
                    } catch {
                        if (accepted && plan.HealthRollback) await operations.TryRestartSurvivorAsync();
                        throw;
                    }
                    if (restored) InstalledUpdateRecoveryNotice.AfterRestoration(
                        () => { gate.Release(); locked = false; },
                        () => {
                            if (plan.HealthRollback) RecoveryNotice.ShowHealthRollback(plan.CurrentVersion);
                            if (!plan.Silent) RecoveryNotice.ShowForLegacyClient(plan.CurrentVersion);
                        });
                    return restored ? 0 : 5;
                }
                using var preparation = new CancellationTokenSource(TimeSpan.FromSeconds(25));
                if (!plan.Silent) await operations.VerifyInstallerAsync(preparation.Token);
                // Use the verified version for v1/v2/v3, never a v1-only re-read.
                var state = await transaction.ApplyAsync(operations.Version, operations,
                    async token => {
                        await FlutterUpdateHandoff.ReportPreparedAsync(token, required: true);
                        // Leaving the application must not wait for this. It still comes before
                        // anything moves: a refusal here ends as not-started.
                        if (plan.Silent) await operations.VerifyInstallerAsync(token);
                    },
                    committing: plan.Silent ? committed => {
                        var health = InstalledLaunchHealth.Create(root, plan, committed, DateTimeOffset.UtcNow);
                        using var healthLock = InstalledLaunchHealth.Lock(health.Workspace);
                        InstalledLaunchHealth.Write(plan.Installation, health);
                        InstalledUpdateFiles.Write(Path.Combine(root, "health-retention.json"), health);
                    } : null);
                if (state == "committed" && plan.Silent)
                    new AutoUpdateStore(plan.DataRoot).UpdateState(previous => previous with {
                        LastSilentUpdate = new(plan.CurrentVersion, operations.Version, DateTimeOffset.UtcNow) });
                return state == "committed" ? 0 : state == "rolled-back" ? 5 : 6;
            } finally { if (locked) gate.Release(); }
        }
        catch (Exception error) {
            StarBridge.HostRuntime.Auth.ScmAuthDiagnostics.Write("installed-update", "helper", "refused", error.GetType().Name);
            return 7; // Recovery material is retained; never dump user paths or secrets.
        }
    }
}

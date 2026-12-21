using StarBridge.HostRuntime.Updates;

internal static class LaunchHealthReviewTests
{
    internal static async Task Verify()
    {
        var passed = 0;
        void Check(bool value, string label) { if (!value) throw new Exception("launch review: " + label); passed++; }
        foreach (var fault in new[] { "first-move", "restore", "compensate", "registration" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
            Directory.CreateDirectory(f.Installation);
            File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(f.Root, InstalledUpdatePlan.FileName));
            var candidate = new InstalledUpdateRecovery.Candidate(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read());
            InstalledUpdateRecovery.Begin(candidate);
            var moves = 0;
            var operations = new Operations(f) { RejectVerification = fault == "registration" };
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, move: (source, target) => {
                moves++;
                if (fault == "first-move" || source == Path.Combine(f.Root, "previous") ||
                    fault == "compensate" && source == Path.Combine(f.Root, "failed")) throw new IOException("injected rename denial");
                Directory.Move(source, target);
            });
            var rejected = false;
            try { await transaction.RecoverAsync(operations, healthRollback: true); } catch (IOException) { rejected = true; }
            Check(rejected, fault + " propagated");
            var consistent = fault is "first-move" or "restore";
            Check(transaction.Read().Phase == (consistent ? "committed" : "restored"), fault + " durable phase");
            Check(InstalledUpdateRecovery.Attempts(candidate) == 1 && Directory.Exists(Path.Combine(f.Root, "previous")), fault + " retains quota and previous");
            if (consistent) {
                Check(File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == "new", fault + " runnable survivor");
                FlutterInstalledUpdateInstallation.RequireNoPendingTransaction(f.Installation);
                var registration = new InstalledUpdateRegistration(f.Installation, "0.7.5", "StarBridge.Flutter", "\"" + Path.Combine(f.Installation, "unins000.exe") + "\"");
                var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => registration);
                Check(Directory.Exists(next), fault + " subsequent in-app update admitted");
            } else {
                var blocked = false;
                try { FlutterInstalledUpdateInstallation.RequireNoPendingTransaction(f.Installation); } catch (IOException) { blocked = true; }
                Check(blocked, fault + " intermediate transaction stays protected");
            }
        }
        foreach (var confirmed in new[] { false, true }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
            Directory.CreateDirectory(f.Installation);
            File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
            using var signal = new EventWaitHandle(false, EventResetMode.ManualReset);
            if (confirmed) signal.Set();
            var ops = new Operations(f) { Authorization = () => InstalledLaunchHealthHandoff.Require(signal) };
            var moves = 0;
            var tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (s, t) => { moves++; Directory.Move(s, t); });
            var rejected = false;
            try { await tx.RecoverAsync(ops, healthRollback: true); } catch (IOException) { rejected = true; }
            Check(rejected != confirmed && moves == (confirmed ? 2 : 0), "runner timeout/confirmation before first move");
            Check(tx.Read().Phase == (confirmed ? "rolled-back" : "committed"), "unauthorized handoff leaves usable committed journal");
        }
        foreach (var damage in new[] { "invalid-active", "invalid-retention", "foreign-retention", "busy" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
            Directory.CreateDirectory(f.Installation);
            var tx = new InstalledUpdateTransaction(f.Installation, f.Root);
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(f.Root, InstalledUpdatePlan.FileName));
            var health = InstalledLaunchHealth.Create(f.Root, plan, tx.Read(), DateTimeOffset.UtcNow.AddDays(-4)) with { HealthyStarts = 3 };
            InstalledLaunchHealth.Write(f.Installation, health);
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "health-retention.json"), health);
            if (damage == "invalid-active") File.WriteAllText(Path.Combine(f.Installation, InstalledLaunchHealth.FileName), "{");
            if (damage == "invalid-retention") File.WriteAllText(Path.Combine(f.Root, "health-retention.json"), "{");
            if (damage == "foreign-retention") InstalledUpdateFiles.Write(Path.Combine(f.Root, "health-retention.json"), health with { Nonce = new string('B', 64) }, true);
            using var held = new ManualResetEventSlim(); using var release = new ManualResetEventSlim();
            var owner = damage == "busy" ? Task.Run(() => { using var gate = InstalledLaunchHealth.Lock(health.Workspace); held.Set(); release.Wait(); }) : Task.CompletedTask;
            if (damage == "busy") Check(held.Wait(TimeSpan.FromSeconds(5)), "fixture owns health lock");
            try {
                var registration = new InstalledUpdateRegistration(f.Installation, "0.7.5", "StarBridge.Flutter", "\"" + Path.Combine(f.Installation, "unins000.exe") + "\"");
                var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => registration);
                Check(Directory.Exists(next) && Directory.Exists(f.Root), damage + " keeps old workspace and permits next update");
            } finally { release.Set(); await owner; }
        }
        var install = Path.Combine(Path.GetTempPath(), "starbridge-notice-review-" + Guid.NewGuid().ToString("N"));
        var gateBeforeNotice = FlutterInstalledUpdateInstallation.AcquireGate(install, "");
        InstalledUpdateRecoveryNotice.AfterRestoration(gateBeforeNotice.Dispose, () => {
            using var restoredClient = FlutterInstalledUpdateInstallation.AcquireGate(install, "");
            Check(true, "restored client acquires install gate while notice remains open");
        });
        Console.WriteLine($"SUMMARY S3REVIEW passed={passed} failed=0");
    }

    internal static Task VerifyReadSharing()
    {
        void Check(bool value, string label) { if (!value) throw new Exception(label); }
        using (var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true)) {
            Directory.CreateDirectory(f.Installation);
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(f.Root, InstalledUpdatePlan.FileName));
            var health = InstalledLaunchHealth.Create(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read(), DateTimeOffset.UtcNow);
            InstalledLaunchHealth.Write(f.Installation, health);
            var reader = new FileStream(Path.Combine(f.Installation, InstalledLaunchHealth.FileName), FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            var release = Task.Run(async () => { await Task.Delay(100); reader.Dispose(); });
            using (InstalledLaunchHealth.Lock(health.Workspace)) InstalledLaunchHealth.Write(f.Installation, InstalledLaunchHealth.Begin(health));
            release.Wait();
            Check(InstalledLaunchHealth.Read(f.Installation).Pending, "replacement succeeds once a short-lived reader closes");
        }
        return Task.CompletedTask;
    }

    private sealed class Operations(InstalledUpdateRecoveryTests.Fixture f) : IInstalledUpdateOperations
    {
        internal bool RejectVerification;
        internal Action? Authorization;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => throw new Exception("unexpected capture");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) => throw new Exception("unexpected install");
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => throw new Exception("unexpected probe");
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void RequireRecoveryReplacementAllowed() => Authorization?.Invoke();
        public Task VerifyCommittedAsync(string version, CancellationToken token) {
            if (RejectVerification || version != "0.7.5" || File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) != "new") throw new IOException("injected registration inconsistency");
            return Task.CompletedTask;
        }
    }
}
using StarBridge.HostRuntime.Updates;

internal static class InstalledLaunchHealthTests
{
    internal static async Task Verify()
    {
        var passed = 0;
        void Check(bool condition, string name) {
            if (!condition) throw new Exception("S3: " + name);
            passed++;
        }
        using (var fixture = new Fixture()) {
            var health = fixture.Health;
            Check(!InstalledLaunchHealth.ShouldRollback(health), "fresh install");
            health = InstalledLaunchHealth.Begin(health);
            Check(health.Failures == 1 && health.Pending && health.Launch == 1, "first native launch increments");
            Check(!InstalledLaunchHealth.ShouldRollback(health), "one failed launch does not roll back");
            health = InstalledLaunchHealth.Begin(health);
            Check(health.Failures == 2 && InstalledLaunchHealth.ShouldRollback(health), "two unconfirmed launches trigger next-start recovery");
            health = InstalledLaunchHealth.Confirm(health);
            Check(health.Failures == 0 && health.HealthyStarts == 1 && !health.Pending, "60 second health confirmation clears failures");
            Check(InstalledLaunchHealth.Confirm(health) == health, "duplicate first-frame callback does not count twice");
            health = InstalledLaunchHealth.Begin(health);
            health = InstalledLaunchHealth.CleanExit(health);
            Check(health.Failures == 0 && health.HealthyStarts == 1 && !health.Pending, "quick normal exit is neutral");
            health = InstalledLaunchHealth.Begin(InstalledLaunchHealth.Begin(health));
            health = InstalledLaunchHealth.CleanExit(health);
            Check(health.Failures == 1, "quick exit preserves earlier real failure");
            Check(InstalledLaunchHealth.ShouldRollback(health with { Attempts = 1, Failures = 3, Blocked = true }), "one pre-authorization retry is available");
            Check(!InstalledLaunchHealth.ShouldRollback(health with { Attempts = 2, Failures = 3, Blocked = true }), "bounded native handoffs stop loop");
            Check(InstalledLaunchHealth.ShouldRollback(health with { Failures = 0, Blocked = true }), "signed manifest blocked current triggers rollback");
            InstalledLaunchHealth.Write(fixture.Installation, health);
            Check(InstalledLaunchHealth.Read(fixture.Installation) == health, "native wire record round-trip");
            health = health with { HealthyStarts = 3, InstalledAt = DateTimeOffset.UtcNow.AddDays(-3).ToUnixTimeSeconds() };
            Check(InstalledLaunchHealth.CanPrune(health, DateTimeOffset.UtcNow), "retention releases after both conditions");
            Check(!InstalledLaunchHealth.CanPrune(health with { HealthyStarts = 2 }, DateTimeOffset.UtcNow), "age alone does not release");
            Check(!InstalledLaunchHealth.CanPrune(health with { InstalledAt = DateTimeOffset.UtcNow.AddDays(-2).ToUnixTimeSeconds() }, DateTimeOffset.UtcNow), "three healthy starts alone do not release");
        }
        using (var fixture = new Fixture()) {
            var health = InstalledLaunchHealth.Begin(fixture.Health);
            InstalledLaunchHealth.Write(fixture.Installation, health);
            var ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var delayCalls = 0;
            using var monitor = new InstalledLaunchHealthMonitor(fixture.Installation, health, () => true, (duration, token) => {
                Check(duration == TimeSpan.FromSeconds(60), "confirmation waits sixty seconds after first frame/host ready");
                delayCalls++;
                return ready.Task.WaitAsync(token);
            });
            Check(monitor.Confirmation is null && delayCalls == 0, "no timer before first-frame HostReady request");
            monitor.FirstFrameReady(); monitor.FirstFrameReady();
            Check(delayCalls == 1 && InstalledLaunchHealth.Read(fixture.Installation).Failures == 1, "no early confirmation and no duplicate timer");
            ready.SetResult();
            await monitor.Confirmation!;
            Check(InstalledLaunchHealth.Read(fixture.Installation) is { Failures: 0, HealthyStarts: 1, Pending: false }, "elapsed timer writes healthy launch");
            Check(File.Exists(Path.Combine(fixture.Root, "health-retention.json")), "healthy evidence belongs to transaction");
        }
        foreach (var exit in new[] { "parent-exit", "clean-exit", "new-launch", "cancel" }) {
            using var fixture = new Fixture();
            var health = InstalledLaunchHealth.Begin(fixture.Health);
            InstalledLaunchHealth.Write(fixture.Installation, health);
            var ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var monitor = new InstalledLaunchHealthMonitor(fixture.Installation, health, () => exit != "parent-exit",
                (_, token) => ready.Task.WaitAsync(token));
            monitor.FirstFrameReady();
            if (exit == "clean-exit") InstalledLaunchHealth.Write(fixture.Installation, InstalledLaunchHealth.CleanExit(health));
            if (exit == "new-launch") InstalledLaunchHealth.Write(fixture.Installation, InstalledLaunchHealth.Begin(health));
            if (exit == "cancel") monitor.Dispose();
            ready.SetResult();
            await monitor.Confirmation!;
            Check(InstalledLaunchHealth.Read(fixture.Installation).HealthyStarts == 0, exit + " never becomes healthy");
            if (exit != "cancel") monitor.Dispose();
        }
        using (var fixture = new Fixture()) {
            var registration = new InstalledUpdateRegistration(fixture.Installation, "0.7.5", "StarBridge.Flutter",
                "\"" + Path.Combine(fixture.Installation, "unins000.exe") + "\"");
            var store = new AutoUpdateStore(fixture.Inner.Data);
            store.MarkCurrentBlocked(["0.7.6"], () => registration);
            Check(!InstalledLaunchHealth.Read(fixture.Installation).Blocked, "unrelated manifest block leaves current alone");
            store.MarkCurrentBlocked(["0.7.5"], () => registration);
            Check(InstalledLaunchHealth.Read(fixture.Installation).Blocked, "accepted manifest blocks current for next startup");
            var candidate = InstalledLaunchHealth.Candidate(fixture.Installation, fixture.Health);
            InstalledUpdateRecovery.Begin(candidate);
            var before = fixture.Inner.Snapshot();
            var refused = false;
            try { InstalledLaunchHealth.RequireRollback(candidate with { Plan = candidate.Plan with { CurrentVersion = "0.7.2", HealthRollback = true } }); }
            catch (InvalidDataException) { refused = true; }
            Check(refused && before.SequenceEqual(fixture.Inner.Snapshot()), "floor below 0.7.2.1 is read-only refusal");
            refused = false;
            try { InstalledLaunchHealth.RequireRollback(candidate with { Plan = candidate.Plan with { HealthRollback = true } }); }
            catch (InvalidDataException) { refused = true; }
            Check(refused, "helper independently requires native durable attempt");
            InstalledLaunchHealth.Write(fixture.Installation, fixture.Health with { Blocked = true, Attempts = 1 });
            InstalledLaunchHealth.RequireRollback(candidate with { Plan = candidate.Plan with { HealthRollback = true } });
            Check(true, "helper accepts bounded signed-block rollback hint");
            InstalledLaunchHealth.Write(fixture.Installation, fixture.Health with { Failures = 2, Attempts = 1 });
            InstalledLaunchHealth.RequireRollback(candidate with { Plan = candidate.Plan with { HealthRollback = true } });
            var confirmed = InstalledLaunchHealth.Confirm(InstalledLaunchHealth.Begin(InstalledLaunchHealth.Read(fixture.Installation)));
            InstalledLaunchHealth.Write(fixture.Installation, confirmed);
            refused = false;
            try { InstalledLaunchHealth.RequireRollback(candidate with { Plan = candidate.Plan with { HealthRollback = true } }); }
            catch (InvalidDataException) { refused = true; }
            Check(refused, "late helper cannot roll back a launch confirmed while waiting for owners");
        }
        using (var fixture = new Fixture()) {
            var health = fixture.Health;
            var candidate = InstalledLaunchHealth.Candidate(fixture.Installation, health);
            await fixture.Inner.Validate(candidate);
            InstalledLaunchHealth.RepairReceipt(candidate, health);
            Check(new AutoUpdateStore(fixture.Inner.Data).ReadState().LastSilentUpdate is { FromVersion: "0.7.4", ToVersion: "0.7.5" }, "committed journal repairs S2 receipt gap");
            var newer = new SilentUpdateReceipt("0.7.5", "0.7.6", DateTimeOffset.UtcNow.AddMinutes(1));
            new AutoUpdateStore(fixture.Inner.Data).UpdateState(state => state with { LastSilentUpdate = newer });
            InstalledLaunchHealth.RepairReceipt(candidate, health);
            Check(new AutoUpdateStore(fixture.Inner.Data).ReadState().LastSilentUpdate == newer, "repair preserves newer receipt");
            var before = fixture.Inner.Snapshot();
            var rejected = false;
            try { await fixture.Inner.Validate(candidate, rejectSignature: true); }
            catch (InvalidDataException) { rejected = true; }
            Check(rejected && before.SequenceEqual(fixture.Inner.Snapshot()), "signature refusal never moves installation");
            foreach (var damaged in new[] { health with { Nonce = new string('B', 64) }, health with { Version = "0.7.6" },
                health with { Workspace = Guid.NewGuid().ToString("N") } }) {
                rejected = false;
                try { _ = InstalledLaunchHealth.Candidate(fixture.Installation, damaged); }
                catch (Exception error) when (error is InvalidDataException or IOException) { rejected = true; }
                Check(rejected && before.SequenceEqual(fixture.Inner.Snapshot()), "foreign/damaged health hint is read-only");
            }
            InstalledUpdateRecovery.Begin(candidate);
            Check(InstalledUpdateRecovery.Attempts(candidate) == 1, "recovery cap is persisted before handoff");
            rejected = false;
            try { InstalledUpdateRecovery.Begin(candidate); } catch (IOException) { rejected = true; }
            Check(rejected, "helper attempts cannot loop");
            var operations = new Operations(fixture);
            Check(await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations) == "committed" &&
                operations.Restores == 0, "ordinary S1 recovery cannot roll back a committed journal");
            Check(await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations,
                healthRollback: true) == "rolled-back", "health recovery reuses transaction moves");
            Check(operations.Restores == 1 && operations.Restarts == 1 && operations.BlacklistedBeforeRestart &&
                File.ReadAllText(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) == "old", "restores previous and blacklists before restart");
            Check(new AutoUpdateStore(fixture.Inner.Data).ReadState().BlockedVersions.Contains("0.7.5"), "bad version persisted locally");
            await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations, healthRollback: true);
            Check(operations.Restarts == 1, "completed rollback never starts another client");
        }
        using (var fixture = new Fixture()) {
            var registration = new InstalledUpdateRegistration(fixture.Installation, "0.7.5", "StarBridge.Flutter",
                "\"" + Path.Combine(fixture.Installation, "unins000.exe") + "\"");
            FlutterInstalledUpdateInstallation.PruneCompleted(fixture.Installation, () => registration);
            Check(Directory.Exists(Path.Combine(fixture.Root, "previous")), "next update retains unconfirmed previous");
            FlutterInstalledUpdateInstallation.PruneCompleted(fixture.Installation, () => registration with { Version = "0.7.6" });
            Check(Directory.Exists(Path.Combine(fixture.Root, "previous")), "superseding version preserves protected rollback workspace");
            var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(fixture.Installation, () => registration);
            Check(Directory.Exists(next) && Directory.Exists(Path.Combine(fixture.Root, "previous")), "protected previous never blocks a subsequent update");
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "health-retention.json"), fixture.Health with { HealthyStarts = 3 });
            FlutterInstalledUpdateInstallation.PruneCompleted(fixture.Installation, () => registration);
            Check(Directory.Exists(Path.Combine(fixture.Root, "previous")), "recent healthy previous retained");
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "health-retention.json"), fixture.Health with {
                HealthyStarts = 3, InstalledAt = DateTimeOffset.UtcNow.AddDays(-4).ToUnixTimeSeconds() }, replace: true);
            FlutterInstalledUpdateInstallation.PruneCompleted(fixture.Installation, () => registration);
            Check(!Directory.Exists(fixture.Root), "eligible previous pruned using existing owned workspace cleanup");
            Check(InstalledLaunchHealth.Read(fixture.Installation).Retired, "pruned transaction stops native health counting");
        }
        foreach (var fault in new[] { "wait", "stop", "registration", "blacklist", "restart" }) {
            using var fixture = new Fixture();
            var health = fixture.Health with { Failures = 2, Attempts = 1 };
            InstalledLaunchHealth.Write(fixture.Installation, health);
            var candidate = InstalledLaunchHealth.Candidate(fixture.Installation, health);
            InstalledUpdateRecovery.Begin(candidate);
            var before = fixture.Inner.Snapshot();
            var failed = false;
            try { await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(
                new Operations(fixture, fault), healthRollback: true); }
            catch (IOException) { failed = true; }
            Check(failed && File.Exists(Path.Combine(fixture.Installation, "starbridge_flutter.exe")), fault + " preserves a runnable installation");
            if (fault is "wait" or "stop") Check(before.SequenceEqual(fixture.Inner.Snapshot()), fault + " changes no installation files");
            Check(InstalledUpdateRecovery.Attempts(candidate) == 1 && !InstalledLaunchHealth.ShouldRollback(health with { Attempts = 2 }), fault + " cannot loop beyond retry cap");
        }
        using (var fixture = new Fixture()) {
            var health = fixture.Health with { Failures = 2, Attempts = 1 };
            InstalledLaunchHealth.Write(fixture.Installation, health);
            var moves = 0;
            var refused = false;
            try {
                await new InstalledUpdateTransaction(fixture.Installation, fixture.Root, move: (source, target) => {
                    moves++;
                    if (source == Path.Combine(fixture.Root, "previous")) throw new IOException("fixture previous rename denied");
                    Directory.Move(source, target);
                }).RecoverAsync(new Operations(fixture), healthRollback: true);
            } catch (IOException) { refused = true; }
            Check(refused && moves == 3 && File.ReadAllText(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) == "new",
                "failed previous rename compensates candidate move and preserves launch path");
            Check(Directory.Exists(Path.Combine(fixture.Root, "previous")) &&
                !Directory.Exists(Path.Combine(fixture.Root, "failed")), "compensation never discards rollback backup");
        }
        Check(InstalledUpdateRecoveryNotice.HealthMessage("zh-CN", "0.7.4").Contains("已回到 0.7.4") &&
            InstalledUpdateRecoveryNotice.HealthMessage("zh-TW", "0.7.4").Contains("未能正常啟動") &&
            InstalledUpdateRecoveryNotice.HealthMessage("en", "0.7.4").Contains("Restored 0.7.4"), "three language notice");
        Console.WriteLine($"SUMMARY AUTOROLLBACK passed={passed} failed=0");
    }

    private sealed class Fixture : IDisposable
    {
        internal InstalledUpdateRecoveryTests.Fixture Inner { get; } = new("committed", silent: true);
        internal string Installation => Inner.Installation;
        internal string Root => Inner.Root;
        internal LaunchHealth Health { get; }
        internal Fixture()
        {
            // A real committed transaction already created both persistent locks.
            using (InstalledUpdateClientEntry.Acquire(Installation)) { }
            File.WriteAllText(Path.Combine(Root, "installed-transaction.lock"), "");
            Directory.CreateDirectory(Path.Combine(Installation, "native_host"));
            File.WriteAllText(Path.Combine(Installation, "starbridge_flutter.exe"), "new");
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(Root, InstalledUpdatePlan.FileName));
            Health = InstalledLaunchHealth.Create(Root, plan,
                new InstalledUpdateTransaction(Installation, Root).Read(), DateTimeOffset.UtcNow);
            InstalledLaunchHealth.Write(Installation, Health);
        }
        public void Dispose() => Inner.Dispose();
    }
    private sealed class Operations(Fixture fixture, string fault = "") : IInstalledUpdateOperations
    {
        internal int Restores, Restarts;
        internal bool BlacklistedBeforeRestart;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => throw new Exception("unexpected capture");
        public void RestoreRegistration(string path) { Restores++; if (fault == "registration") throw new IOException("fixture registration failure"); }
        public Task WaitForOwnersAsync(CancellationToken cancellation) => fault == "wait" ? Task.FromException(new IOException("fixture owners busy")) : Task.CompletedTask;
        public Task InstallAsync(CancellationToken cancellation) => throw new Exception("unexpected installer");
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken cancellation) => throw new Exception("unexpected probe");
        public Task StopCandidateAsync(CancellationToken cancellation) => fault == "stop" ? Task.FromException(new IOException("fixture stop refusal")) : Task.CompletedTask;
        public void CommitRestoration() {
            if (fault == "blacklist") throw new IOException("fixture storage failure");
            new AutoUpdateStore(fixture.Inner.Data).AddBlockedVersion("0.7.5");
        }
        public Task RestartRestoredAsync(CancellationToken cancellation) {
            Restarts++;
            if (fault == "restart") throw new IOException("fixture launch failure");
            BlacklistedBeforeRestart = new AutoUpdateStore(fixture.Inner.Data).ReadState().BlockedVersions.Contains("0.7.5");
            return Task.CompletedTask;
        }
    }
}

using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateJzTests
{
    private static void Check(bool value, string message)
    {
        if (!value) throw new Exception("JZ: " + message);
    }

    internal static async Task Verify()
    {
        var tests = new (string Name, Func<Task> Run)[] {
            ("short RunOnce command", ShortCommand),
            ("realistic long path and limit", LongCommand),
            ("overlong forward refusal", () => OverlongRefusal(healthRollback: false)),
            ("overlong health rollback refusal", () => OverlongRefusal(healthRollback: true)),
            ("forward recovery armed before rename", ForwardOrdering),
            ("power loss after registration", () => HealthInterruption(afterJournal: false)),
            ("power loss after journal", () => HealthInterruption(afterJournal: true)) };
        var failed = 0;
        foreach (var (name, run) in tests) {
            try { await run(); Console.WriteLine("PASS JZ " + name); }
            catch (Exception error) { failed++; Console.WriteLine("FAIL JZ " + name + ": " + error.Message); }
        }
        Console.WriteLine($"SUMMARY JZ passed={tests.Length - failed} failed={failed}");
        if (failed != 0) throw new Exception("JZ regression failures: " + failed);
    }

    private static async Task ShortCommand()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("moving-old");
        string? command = null;
        var entry = new InstalledUpdateRecoveryEntry((_, value, _) => command = value, _ => { }, (_, _) => { });
        entry.Arm(f.Root);
        var helper = Path.Combine(f.Root, "helper", "StarBridge.UpdateHelper.exe");
        Check(command == "\"" + helper + "\" --installed-recover", "RunOnce must contain only the executable and short argument");
        Check(command!.Length <= 260, "RunOnce must fit the Windows limit");
        Check(InstalledUpdatePlan.Read(Path.Combine(f.Root, InstalledUpdatePlan.FileName), helper, recovery: true).Installation == f.Installation,
            "explicit --installed-recover <plan> remains valid");
        var calls = 0;
        Check(await InstalledUpdateRecoveryEntry.RecoverAutomaticallyAsync(helper, path => {
            calls++;
            Check(path == Path.Combine(f.Root, InstalledUpdatePlan.FileName), "automatic forward entry derives its plan");
            return Task.FromResult(0);
        }) == 0 && calls == 1, "automatic forward entry still dispatches recovery");
    }

    private static Task LongCommand()
    {
        // The actual Inno default is {localappdata}\Programs\StarBridge Flutter.
        // Workspaces are siblings of that installation. No real profile is read.
        var root = Path.Combine(@"C:\Users", "Example.Long.WindowsUser01", @"AppData\Local\Programs",
            InstalledUpdateFiles.Prefix + new string('a', 32));
        foreach (var directory in new[] { "helper", InstalledUpdatePlan.NewRecoveryHelperDirectory(), "recovery-helper-" + new string('b', 32) }) {
            var helper = Path.Combine(root, directory, "StarBridge.UpdateHelper.exe");
            var command = InstalledUpdateRecoveryEntry.Command(helper);
            var oldCommand = "\"" + helper + "\" --installed-recover \"" + Path.Combine(root, InstalledUpdatePlan.FileName) + "\"";
            Check(command.Length == (directory == "helper" ? 177 : directory.StartsWith("rh-") ? 182 : 219) && oldCommand.Length > 260,
                "long realistic username fits with either recovery runner");
        }
        const string suffix = "\" --installed-recover";
        var boundary = "C:\\" + new string('x', 260 - 1 - suffix.Length - 3);
        Check(InstalledUpdateRecoveryEntry.Command(boundary).Length == 260, "exactly 260 characters accepted");
        try { InstalledUpdateRecoveryEntry.Command(boundary + "x"); throw new Exception("overlong command accepted"); }
        catch (InvalidDataException) { }
        return Task.CompletedTask;
    }

    private static async Task OverlongRefusal(bool healthRollback)
    {
        var parent = Path.Combine(Path.GetTempPath(), "jz-" + Guid.NewGuid().ToString("N"));
        try {
            var directory = healthRollback ? "recovery-helper-" + Guid.NewGuid().ToString("N") : "helper";
            var relativeHelper = Path.Combine(directory, "StarBridge.UpdateHelper.exe");
            var name = InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N");
            var rootLength = 261 - ("\"\" --installed-recover".Length + 1 + relativeHelper.Length);
            var padding = rootLength - parent.Length - name.Length - 2;
            Check(padding > 0, "test temp directory must leave room for the 261-character boundary");
            var container = Path.Combine(parent, new string('p', padding));
            var root = Path.Combine(container, name);
            var installation = Path.Combine(container, "client");
            Directory.CreateDirectory(installation);
            File.WriteAllText(Path.Combine(installation, "starbridge_flutter.exe"), "committed");
            var helper = Path.Combine(root, relativeHelper);
            Directory.CreateDirectory(Path.GetDirectoryName(helper)!);
            File.WriteAllText(helper, "fixture helper");
            var plan = new InstalledUpdatePlan(1, installation, "0.7.4", Path.Combine(container, "data"), 1, 1, 2, 2,
                "installer-" + Guid.NewGuid().ToString("N") + ".exe") { Silent = healthRollback, HealthRollback = healthRollback };
            if (healthRollback) {
                plan = plan with {
                    RecoveryHelper = new(relativeHelper.Replace('\\', '/'), "0.7.5", new string('A', 64)),
                    HelperFiles = InstalledUpdatePreservation.Pack([InstalledUpdatePreservation.Describe(root, helper)]) };
                Directory.CreateDirectory(Path.Combine(root, "previous"));
                File.WriteAllText(Path.Combine(root, "previous", "starbridge_flutter.exe"), "previous");
                InstalledUpdateFiles.Write(Path.Combine(root, "installed-state.json"),
                    new InstalledUpdateTransaction.State(1, installation, "0.7.5", new string('A', 64), "committed"));
            }
            InstalledUpdateFiles.Write(Path.Combine(root, InstalledUpdatePlan.FileName), plan);
            var registrations = 0;
            var entry = new InstalledUpdateRecoveryEntry((_, _, _) => registrations++, _ => { }, (_, _) => { });
            var operations = new Operations { Arm = () => entry.Arm(root) };
            var moves = 0;
            var tx = new InstalledUpdateTransaction(installation, root, move: (_, _) => { moves++; throw new Exception("unexpected rename"); });
            if (healthRollback) {
                try { await tx.RecoverAsync(operations, healthRollback: true); throw new Exception("overlong rollback accepted"); }
                catch (InvalidDataException error) { Check(error.Message.Contains("RunOnce"), "refusal is the final command length check"); }
                Check(tx.Read().Phase == "committed" && tx.Read().HealthRollbackAuthorization is null, "refusal preserves committed journal");
            } else {
                Check(await tx.ApplyAsync("0.7.5", operations, _ => Task.CompletedTask) == "rolled-back", "forward refusal is handled safely");
            }
            Check(moves == 0 && registrations == 0 && File.ReadAllText(Path.Combine(installation, "starbridge_flutter.exe")) == "committed",
                "overlong recovery entry cannot register or permit a rename");
        } finally { if (Directory.Exists(parent)) Directory.Delete(parent, true); }
    }

    private static async Task ForwardOrdering()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("moving-old");
        File.Delete(Path.Combine(f.Root, "installed-state.json"));
        var armed = false;
        var entry = new InstalledUpdateRecoveryEntry((_, command, _) => { Check(command.Length <= 260, "forward entry length"); armed = true; },
            _ => { }, (_, _) => { });
        var tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (_, _) => {
            Check(armed && new InstalledUpdateTransaction(f.Installation, f.Root).Read().Phase == "moving-old",
                "forward registration and durable intent precede rename");
            throw new PowerLoss();
        });
        var operations = new Operations { Arm = () => {
            Check(tx.Read().Phase == "prepared", "forward registration precedes moving-old journal"); entry.Arm(f.Root);
        } };
        Check(await tx.ApplyAsync("0.7.5", operations, _ => Task.CompletedTask) == "rolled-back" && armed,
            "forward failure before rename retains original");
    }

    private sealed class PowerLoss : Exception { }

    private static async Task HealthInterruption(bool afterJournal)
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        Directory.CreateDirectory(f.Installation);
        File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
        var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        var plan = InstalledUpdateJyTests.BindRunner(f,
            InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with { HealthRollback = true });
        InstalledUpdateFiles.Write(path, plan, true);
        InstalledUpdateRecovery.Begin(new(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read()));
        var registry = new Dictionary<string, string>();
        var entry = new InstalledUpdateRecoveryEntry((name, value, _) => registry[name] = value,
            name => registry.Remove(name), (_, _) => { });
        var tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (_, _) => {
            Check(afterJournal, "registration interruption must precede any rename");
            Check(registry.Count == 1 && InstalledUpdateTransaction.HasRollbackAuthorization(f.Root,
                new InstalledUpdateTransaction(f.Installation, f.Root).Read()), "durable entry and authority must precede first rename");
            throw new PowerLoss();
        });
        var operations = new Operations {
            Arm = () => {
                Check(tx.Read().Phase == "committed" && tx.Read().HealthRollbackAuthorization is null,
                    "register recovery before persisting rolling-back authorization");
                entry.Arm(f.Root);
                if (!afterJournal) throw new PowerLoss();
            },
            Remove = () => entry.Remove(f.Root)
        };
        try { await tx.RecoverAsync(operations, healthRollback: true); throw new Exception("missing interruption"); }
        catch (PowerLoss) { }
        Check(registry.Count == 1, "interrupted rollback retains recovery entry");
        Check(tx.Read().Phase == (afterJournal ? "rolling-back" : "committed"), "exact durable journal boundary");
        Check(File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == "new" &&
            File.ReadAllText(f.OriginalExe) == "old", "interruption before rename leaves both installations untouched");
        var helper = registry.Single().Value.Split('"')[1];
        var before = f.Snapshot();
        var calls = 0;
        Check(await InstalledUpdateRecoveryEntry.RecoverAutomaticallyAsync(helper, async recoveredPath => {
            calls++;
            Check(recoveredPath == path, "automatic entry derives the bound plan from its own location");
            return await new InstalledUpdateTransaction(f.Installation, f.Root, silent: true).RecoverAsync(
                new Operations { Arm = () => entry.Arm(f.Root), Remove = () => entry.Remove(f.Root) }, healthRollback: true) == "rolled-back" ? 0 : 5;
        }) == 0, "automatic recovery exits successfully");
        if (afterJournal) {
            Check(calls == 1 && tx.Read().Phase == "rolled-back" && registry.Count == 0 &&
                File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == "old", "authorized automatic entry completes rollback");
        } else {
            Check(calls == 0 && before.SequenceEqual(f.Snapshot()) && registry.Count == 1,
                "unauthorized automatic entry changes no files, operations, registration or retry budget");
            var health = InstalledLaunchHealth.Create(f.Root, plan, tx.Read(), DateTimeOffset.UtcNow) with { Failures = 2, Attempts = 1 };
            Check(InstalledLaunchHealth.CandidateForBootstrap(f.Installation, f.Root, plan, tx.Read(), health).State.Phase == "committed",
                "unchanged committed journal remains eligible for launch preflight retry");
            Check(await new InstalledUpdateTransaction(f.Installation, f.Root, silent: true).RecoverAsync(
                new Operations { Arm = () => entry.Arm(f.Root), Remove = () => entry.Remove(f.Root) }, healthRollback: true) == "rolled-back",
                "explicit recovery can retry after the deferred automatic entry");
        }
    }

    private sealed class Operations : IInstalledUpdateOperations
    {
        internal Action? Arm, Remove;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fixture registration");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) => Task.CompletedTask;
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => Task.FromResult(true);
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void ArmRecovery() => Arm?.Invoke();
        public void RemoveRecovery() => Remove?.Invoke();
    }
}

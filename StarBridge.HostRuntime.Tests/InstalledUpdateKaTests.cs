using Microsoft.Win32.SafeHandles;
using System.ComponentModel;
using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateKaTests
{
    private static void Check(bool value, string message)
    {
        if (!value) throw new Exception("KA: " + message);
    }

    internal static async Task Verify()
    {
        var tests = new (string Name, Func<Task> Run)[] {
            ("forward flush failure keeps install", () => FlushBoundary(healthRollback: false, fail: true)),
            ("health rollback flush failure keeps install", () => FlushBoundary(healthRollback: true, fail: true)),
            ("forward flush precedes rename", () => FlushBoundary(healthRollback: false, fail: false)),
            ("health rollback flush precedes rename", () => FlushBoundary(healthRollback: true, fail: false)),
            ("forward fits but rollback 261 refused", () => ForwardLengthBoundary(261)),
            ("rollback 260 permits forward rename", () => ForwardLengthBoundary(260)),
            ("short helper plan and preservation", () => HelperCompatibility(legacy: false)),
            ("legacy helper plan and preservation", () => HelperCompatibility(legacy: true)) };
        var failed = 0;
        foreach (var (name, run) in tests) {
            try { await run(); Console.WriteLine("PASS KA " + name); }
            catch (Exception error) { failed++; Console.WriteLine("FAIL KA " + name + ": " + error); }
        }
        Console.WriteLine($"SUMMARY KA passed={tests.Length - failed} failed={failed}");
        if (failed != 0) throw new Exception("KA regression failures: " + failed);
    }

    private static async Task FlushBoundary(bool healthRollback, bool fail)
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture(healthRollback ? "committed" : "moving-old", silent: true);
        var planPath = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        if (healthRollback) {
            Directory.CreateDirectory(f.Installation);
            File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
            InstalledUpdateFiles.Write(planPath, InstalledUpdateJyTests.BindRunner(f,
                InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath) with { HealthRollback = true }), true);
        } else File.Delete(Path.Combine(f.Root, "installed-state.json"));
        var events = new List<string>();
        var flushed = false;
        // A non-owning dummy handle and injected status never call the registry.
        using var handle = new SafeRegistryHandle(IntPtr.Zero, ownsHandle: false);
        var entry = new InstalledUpdateRecoveryEntry((_, _, flush) => {
            events.Add("write"); flush(handle);
        }, _ => { }, (_, _) => events.Add("verify"), flush: actual => {
            Check(ReferenceEquals(actual, handle), "flush uses the writer's live key handle");
            events.Add("flush"); flushed = !fail; return fail ? 5 : 0;
        });
        var moves = 0;
        var durableAtRename = false;
        var tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (_, _) => {
            moves++;
            durableAtRename = flushed && events.SequenceEqual(new[] { "verify", "write", "flush" }) &&
                new InstalledUpdateTransaction(f.Installation, f.Root).Read().Phase == (healthRollback ? "rolling-back" : "moving-old");
            throw new RenameBoundary();
        });
        var operations = new Operations { Arm = () => entry.Arm(f.Root) };
        if (healthRollback) {
            try { await tx.RecoverAsync(operations, healthRollback: true); throw new Exception("expected injected interruption"); }
            catch (Win32Exception error) when (fail) { Check(error.NativeErrorCode == 5, "flush failure retains native error code"); }
            catch (RenameBoundary) when (!fail) { }
            Check(tx.Read().Phase == (fail ? "committed" : "rolling-back"), "failed flush cannot write rollback intent");
            Check((tx.Read().HealthRollbackAuthorization is null) == fail, "failed flush grants no rename authority");
            Check(File.ReadAllText(f.OriginalExe) == "old", "previous install is unchanged");
        } else {
            Check(await tx.ApplyAsync("0.7.5", operations, _ => Task.CompletedTask) == "rolled-back", "forward failure handled safely");
            Check(!Directory.Exists(Path.Combine(f.Root, "previous")), "forward install was not moved");
        }
        Check(events.SequenceEqual(new[] { "verify", "write", "flush" }) && moves == (fail ? 0 : 1), "flush return code gates rename");
        Check(fail || durableAtRename, "successful flush and durable intent precede rename");
        Check(operations.Installs == 0 && !Directory.Exists(Path.Combine(f.Root, "failed")) &&
            File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == (healthRollback ? "new" : "old"),
            "current launch path remains intact");
    }

    private static async Task ForwardLengthBoundary(int rollbackLength)
    {
        var parent = Path.Combine(Path.GetTempPath(), "ka-" + Guid.NewGuid().ToString("N")[..8]);
        try {
            var workspace = InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N");
            var directory = InstalledUpdatePlan.NewRecoveryHelperDirectory();
            Check(directory.Length == InstalledUpdatePlan.RecoveryHelperDirectoryTemplate.Length && directory.Length - "helper".Length == 5,
                "generated rollback helper has fixed short length");
            var relativeHelper = Path.Combine(directory, "StarBridge.UpdateHelper.exe");
            var rootLength = rollbackLength - ("\"\" --installed-recover".Length + 1 + relativeHelper.Length);
            var padding = rootLength - parent.Length - workspace.Length - 2;
            Check(padding > 0, "temp path leaves room for boundary fixture");
            var container = Path.Combine(parent, new string('p', padding));
            var root = Path.Combine(container, workspace);
            var installation = Path.Combine(container, "client");
            Directory.CreateDirectory(installation);
            var executable = Path.Combine(installation, "starbridge_flutter.exe");
            File.WriteAllText(executable, "old");
            var helper = Path.Combine(root, "helper", "StarBridge.UpdateHelper.exe");
            Directory.CreateDirectory(Path.GetDirectoryName(helper)!);
            File.WriteAllText(helper, "fixture helper");
            InstalledUpdateFiles.Write(Path.Combine(root, InstalledUpdatePlan.FileName),
                new InstalledUpdatePlan(1, installation, "0.7.4", Path.Combine(container, "data"), 1, 1, 2, 2,
                    "installer-" + Guid.NewGuid().ToString("N") + ".exe") { Silent = true });
            Check(InstalledUpdateRecoveryEntry.Command(helper).Length == rollbackLength - 5, "forward command fits at both boundaries");
            Check(("\"" + Path.Combine(root, relativeHelper) + "\" --installed-recover").Length == rollbackLength,
                "actual generated rollback command hits exact boundary");
            var writes = 0;
            using var handle = new SafeRegistryHandle(IntPtr.Zero, ownsHandle: false);
            var entry = new InstalledUpdateRecoveryEntry((_, _, flush) => { writes++; flush(handle); }, _ => { }, (_, _) => { }, _ => 0);
            var operations = new Operations { Arm = () => entry.Arm(root) };
            var moves = 0;
            var tx = new InstalledUpdateTransaction(installation, root, move: (_, _) => { moves++; throw new RenameBoundary(); });
            Check(await tx.ApplyAsync("0.7.5", operations, _ => Task.CompletedTask) == "rolled-back", "injected refusal handled safely");
            Check(moves == (rollbackLength > 260 ? 0 : 1) && writes == moves,
                "overlong future rollback is refused before registration or any rename; 260 is accepted");
            Check(operations.Installs == 0 && File.ReadAllText(executable) == "old" &&
                !Directory.Exists(Path.Combine(root, "previous")) && !Directory.Exists(Path.Combine(root, "failed")),
                "boundary refusal keeps original install in place");
        } finally { if (Directory.Exists(parent)) Directory.Delete(parent, true); }
    }

    private static Task HelperCompatibility(bool legacy)
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        var directory = legacy ? "recovery-helper-" + Guid.NewGuid().ToString("N") : InstalledUpdatePlan.NewRecoveryHelperDirectory();
        var helperRoot = Path.Combine(f.Root, directory);
        Directory.CreateDirectory(helperRoot);
        var helper = Path.Combine(helperRoot, "StarBridge.UpdateHelper.exe");
        File.WriteAllText(helper, "owned helper");
        var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with {
            HealthRollback = true, RecoveryHelper = new(directory + "/StarBridge.UpdateHelper.exe", "0.7.5", new string('A', 64)),
            HelperFiles = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.DescribeHelper(f.Root, helperRoot)) };
        InstalledUpdateFiles.Write(path, plan, true);
        Check(InstalledUpdatePlan.Read(path, helper, recovery: true) == plan, "bound short and legacy plans remain readable");
        Check(InstalledUpdateRecoveryEntry.Runner(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read()).Path == helper,
            "both helper layouts retain content and nonce validation");
        foreach (var invalid in new[] { "rh-0000000", "rh-000000000", "rh-0000000g", "recovery-helper-foreign" }) {
            try { (plan with { RecoveryHelper = plan.RecoveryHelper! with { Path = invalid + "/StarBridge.UpdateHelper.exe" } }).Validate(f.Root);
                throw new Exception("invalid helper name accepted"); }
            catch (InvalidDataException) { }
        }
        File.WriteAllText(Path.Combine(helperRoot, "foreign.txt"), "keep");
        InstalledUpdatePreservation.KeepWorkspace(f.Installation, f.Root, f.Data);
        var archive = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
        Check(!File.Exists(Path.Combine(archive, directory, "StarBridge.UpdateHelper.exe")) &&
            File.ReadAllText(Path.Combine(archive, directory, "foreign.txt")) == "keep", "cleanup recognizes both layouts and preserves foreign files");
        return Task.CompletedTask;
    }

    private sealed class RenameBoundary : Exception { }
    private sealed class Operations : IInstalledUpdateOperations
    {
        internal Action? Arm;
        internal int Installs;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fixture registration");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) { Installs++; throw new Exception("unexpected install"); }
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => throw new Exception("unexpected probe");
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void ArmRecovery() => Arm?.Invoke();
    }
}

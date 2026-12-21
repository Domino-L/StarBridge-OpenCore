using System.Diagnostics;
using System.Security.Cryptography;
using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateJwTests
{
    private static int _passed;
    private static void Check(bool value, string label) {
        if (!value) throw new Exception("JW: " + label);
        _passed++;
    }

    internal static async Task Verify()
    {
        Archive();
        CaseSemantics();
        StreamEvidence();
        await Resume();
        RetentionDecision();
        await Inventory();
        Evidence();
        Retry();
        await ManualArchiveRegressions();
        Console.WriteLine($"SUMMARY JW passed={_passed} failed=0");
    }

    internal static async Task VerifyCore()
    {
        Archive(); CaseSemantics(); StreamEvidence(); await Resume(); RetentionDecision(); Evidence(native: false); Retry();
        await ManualArchiveRegressions();
        Console.WriteLine($"SUMMARY JWCORE passed={_passed} failed=0");
    }

    private static void StreamEvidence()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
        var file = Path.Combine(f.Root, "owned.txt"); File.WriteAllText(file, "value");
        using (var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.None))
            Check(InstalledUpdatePathLease.DefaultStreamOnly(input.SafeFileHandle), "P2-1 ordinary default NTFS stream admitted");
        File.WriteAllText(file + ":personal", "keep");
        using (var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.None))
            Check(!InstalledUpdatePathLease.DefaultStreamOnly(input.SafeFileHandle), "P2-1 actual alternate NTFS stream refuses deletion");
        var bytes = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new {
            schemaVersion = 1, files = new[] { Proof("owned.txt", "value") } }, InstalledUpdateFiles.Json);
        var expected = new FlutterPayloadFile("_starbridge/payload-files-v1.json", bytes.Length,
            Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant());
        using (var input = new MemoryStream(bytes))
            Check(InstalledUpdatePreservation.ReadInventory(input, out var actual, expected).Length == 1 && actual == expected,
                "P2-1 version-bound inventory bytes verify on the same stream");
        var rejected = false;
        using (var input = new MemoryStream([.. bytes, (byte)' '])) {
            try { InstalledUpdatePreservation.ReadInventory(input, out _, expected); } catch (InvalidDataException) { rejected = true; }
        }
        Check(rejected, "P2-1 modified but parseable inventory cannot authorize deletion");
        rejected = false;
        using (var input = new MemoryStream(System.Text.Encoding.UTF8.GetBytes("{\"schemaVersion\":99,\"files\":[]}"))) {
            try { InstalledUpdatePreservation.ReadInventory(input, out _); } catch (InvalidDataException) { rejected = true; }
        }
        Check(rejected, "P2-6 parseable invalid inventory produces the optional validation failure");
        rejected = false;
        var duplicate = System.Text.Encoding.UTF8.GetString(bytes).Replace("\"schemaVersion\":1", "\"schemaVersion\":99,\"schemaVersion\":1", StringComparison.Ordinal);
        using (var input = new MemoryStream(System.Text.Encoding.UTF8.GetBytes(duplicate))) {
            try { InstalledUpdatePreservation.ReadInventory(input, out _); } catch (InvalidDataException) { rejected = true; }
        }
        Check(rejected, "P2-6 same-stream parsing retains duplicate-field rejection");
    }

    private static async Task ManualArchiveRegressions()
    {
        await InstalledUpdateTransactionTests.VerifyOriginalVersionReinstall();
        Check(true, "existing manual reinstall archive remains intact");
        await InstalledUpdateTransactionTests.VerifyReinstallRecoveryGuards();
        Check(true, "existing damaged journal and concurrent replacement guards remain intact");
    }

    private static void CaseSemantics()
    {
        foreach (var mode in new[] { "case-sensitive", "case-collision" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
            var before = f.Snapshot();
            InstalledUpdatePreservation.KeepWorkspace(f.Installation, f.Root, f.Data, pathsFactory: () =>
                new InstalledUpdatePathLease(_ => {
                    if (mode == "case-sensitive") InstalledUpdatePathLease.RequireInsensitiveFlags(1);
                    else InstalledUpdatePathLease.RequireUniqueNames(["asset", "ASSET"]);
                }));
            Check(before.SequenceEqual(f.Snapshot()), "P2-2 " + mode + " refuses all cleanup including empty directories");
        }
        InstalledUpdatePathLease.RequireInsensitiveFlags(0);
        InstalledUpdatePathLease.RequireUniqueNames(["asset", "other"]);
        Check(true, "P2-2 ordinary names admitted");
    }

    private static void Archive()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
        var user = Path.Combine(f.Root, "mine.txt"); File.WriteAllText(user, "keep");
        string? destination = null;
        InstalledUpdatePreservation.Archive(f.Installation, f.Root, (source, target) => {
            destination = target;
            Check(Path.GetDirectoryName(source) == Path.GetDirectoryName(target), "P1-1 archive uses installation volume");
            Directory.Move(source, target);
        });
        Check(destination is not null && File.ReadAllText(Path.Combine(destination, "mine.txt")) == "keep", "P1-1 kept file archived");
        Check(!Path.GetFileName(destination)!.StartsWith(InstalledUpdateFiles.Prefix), "P1-1 archive excluded from scanning");
        Directory.CreateDirectory(f.Root);
        File.WriteAllText(Path.Combine(f.Root, "mine.txt"), "keep again");
        Check(InstalledUpdatePreservation.Archive(f.Installation, f.Root, (_, _) => throw new IOException("injected")) is null,
            "P1-1 archive failure is nonfatal");
        var registration = Registration(f, "0.7.5");
        Check(Directory.Exists(FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => registration)),
            "P1-1 next update admitted after archive failure");
    }

    private static async Task Resume()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        Directory.CreateDirectory(f.Installation);
        File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
        Directory.CreateDirectory(Path.Combine(f.Installation, "native_host"));
        File.WriteAllText(Path.Combine(f.Installation, "native_host", "StarBridge.NativeHost.exe"), "new");
        var planPath = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        var plan = InstalledUpdateJyTests.BindRunner(f, InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath) with { HealthRollback = true });
        InstalledUpdateFiles.Write(planPath, plan, true);
        var tx = new InstalledUpdateTransaction(f.Installation, f.Root);
        var candidate = new InstalledUpdateRecovery.Candidate(f.Root, plan, tx.Read());
        InstalledUpdateRecovery.Begin(candidate);
        var armed = false;
        var authorized = false;
        var ops = new Operations {
            Authorize = () => authorized = true,
            Arm = () => { Check(authorized && tx.Read().Phase == "committed" && tx.Read().HealthRollbackAuthorization is null,
                "P1-2 runner verified and RunOnce registered before durable authorization"); armed = true; }
        };
        tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (source, target) => {
            Check(armed, "P1-2 recovery armed before moving");
            if (source != f.Installation) throw new IOException("crash including compensation");
            Directory.Move(source, target);
        });
        try { await tx.RecoverAsync(ops, healthRollback: true); throw new Exception("fault not injected"); }
        catch (IOException) { }
        Check(!Directory.Exists(f.Installation) && Directory.Exists(Path.Combine(f.Root, "failed")), "P1-2 interrupted two-rename layout");
        var state = tx.Read();
        Check(InstalledUpdateTransaction.HasRollbackAuthorization(f.Root, state), "P1-2 resume bound to journal");
        Check(!InstalledUpdateTransaction.HasRollbackAuthorization(f.Root, state with { Nonce = new string('B', 64) }) &&
            !InstalledUpdateTransaction.HasRollbackAuthorization(f.Root, state with { Phase = "committed" }), "P1-2 foreign nonce/phase refused");
        InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"), state with { Nonce = new string('B', 64) }, true);
        var rejected = false;
        try { await tx.RecoverAsync(new Operations(), healthRollback: true); }
        catch (InvalidDataException) { rejected = true; }
        Check(rejected && !Directory.Exists(f.Installation), "P1-2 actual resume rejects foreign authorization before moving");
        InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"), state, true);
        candidate = new(f.Root, plan, state);
        await f.Validate(candidate); // Re-check signed manifest, snapshot, old and failed trees.
        var verified = 0;
        await InstalledUpdateRecovery.ValidateAsync(candidate, (_, _, _) => { verified++; return Task.CompletedTask; }, default,
            trustedKeys: f.KeysForJw);
        Check(verified == 5, "P1-2 both versions and helper revalidated");
        Directory.CreateDirectory(f.Installation);
        rejected = false;
        try { await f.Validate(candidate); } catch (InvalidDataException) { rejected = true; }
        Check(rejected, "P1-2 ambiguous disk layout rejected on resume");
        Directory.Delete(f.Installation, false);
        tx = new InstalledUpdateTransaction(f.Installation, f.Root);
        var resumed = new Operations { Authorize = () => Check(InstalledUpdateTransaction.HasRollbackAuthorization(f.Root, tx.Read()),
            "P1-2 no old runner event needed on resume") };
        Check(await tx.RecoverAsync(resumed, healthRollback: true) == "rolled-back" &&
            File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == "old", "P1-2 manual/RunOnce resume restores launch path");
    }

    private static void RetentionDecision()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        Directory.CreateDirectory(f.Installation);
        var registration = Registration(f, "0.7.6");
        FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => registration);
        var state = new InstalledUpdateTransaction(f.Installation, f.Root).Read();
        Check(state.SupersededAt is > 0 && Directory.Exists(Path.Combine(f.Root, "previous")),
            "P2-4 superseded transaction without receipt gets durable independent retention");
        FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => registration);
        Check(new InstalledUpdateTransaction(f.Installation, f.Root).Read().SupersededAt == state.SupersededAt,
            "P2-4 subsequent updates do not restart superseded retention");
        using var unavailable = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        Directory.CreateDirectory(unavailable.Installation);
        var journal = Path.Combine(unavailable.Root, "installed-state.json");
        File.SetAttributes(journal, FileAttributes.ReadOnly);
        try {
            Check(Directory.Exists(FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(unavailable.Installation,
                () => Registration(unavailable, "0.7.6"))), "P2-4 unavailable optional retention write never blocks next update");
            Check(new InstalledUpdateTransaction(unavailable.Installation, unavailable.Root).Read().SupersededAt is null,
                "P2-4 unavailable evidence keeps the old transaction");
        } finally { File.SetAttributes(journal, FileAttributes.Normal); }
    }

    private static async Task Inventory()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
        var old = Path.Combine(f.Root, "previous");
        var shipped = Path.Combine(old, "shipped.txt"); File.WriteAllText(shipped, "owned");
        var root = FindRoot();
        var generator = Path.Combine(root, "scripts", "Test StarBridge Payload Inventory JW.ps1");
        // Exercise the SAME generator called by full and delta packaging. The
        // fixture never pre-writes inventory JSON.
        var start = new ProcessStartInfo("powershell.exe") { UseShellExecute = false, CreateNoWindow = true };
        foreach (var arg in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", generator, "-PayloadRoot", old }) start.ArgumentList.Add(arg);
        // Started from PowerShell 7, Windows PowerShell would inherit its module
        // path and lose Get-FileHash.
        start.Environment.Remove("PSModulePath");
        using var process = Process.Start(start)!;
        Console.WriteLine($"STARTED_JW_INVENTORY_PID={process.Id}");
        await process.WaitForExitAsync();
        Check(process.ExitCode == 0, "P2-4 full/delta shared generator succeeds");
        var planPath = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        InstalledUpdateJyTests.PackageReceipt(old, "0.7.4");
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath) with {
            Silent = true, PreviousMetadata = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.PreviousMetadata(old, "0.7.4")) };
        InstalledUpdateFiles.Write(planPath, plan, true);
        Directory.CreateDirectory(f.Installation);
        File.WriteAllText(Path.Combine(old, "user-matches-new.txt"), "new asset");
        Directory.CreateDirectory(Path.Combine(f.Installation, "_starbridge"));
        InstalledUpdateFiles.Write(Path.Combine(f.Installation, "_starbridge", "payload-files-v1.json"), new {
            schemaVersion = 1, files = new[] { Proof("user-matches-new.txt", "new asset") } });
        File.WriteAllText(shipped + ":personal", "stream kept");
        var health = InstalledLaunchHealth.Create(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read(),
            DateTimeOffset.UtcNow.AddDays(-4)); // zero healthy starts: superseded before threshold
        InstalledUpdateFiles.Write(Path.Combine(f.Root, "health-retention.json"), health);
        FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => Registration(f, "0.7.6"));
        var kept = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
        Check(File.ReadAllText(Path.Combine(kept, "previous", "shipped.txt") + ":personal") == "stream kept", "P2-1 ADS retained");
        Check(File.Exists(Path.Combine(kept, "previous", "user-matches-new.txt")), "P2-1 current inventory never vouches for old user file");
        Check(!File.Exists(Path.Combine(kept, "previous", "starbridge_flutter.exe")), "P2-4 superseded owned payload cleaned after own retention");
        Check(!Directory.Exists(f.Root), "P2-4 superseded transaction retired");
        using var tampered = new InstalledUpdateRecoveryTests.Fixture("committed");
        var tree = Path.Combine(tampered.Root, "previous");
        Directory.CreateDirectory(Path.Combine(tree, "_starbridge"));
        InstalledUpdateFiles.Write(Path.Combine(tree, "_starbridge", "payload-files-v1.json"), new {
            schemaVersion = 1, files = new[] { Proof("starbridge_flutter.exe", "old") } });
        InstalledUpdatePreservation.KeepWorkspace(tampered.Installation, tampered.Root, tampered.Data);
        Check(Directory.GetFiles(tampered.Parent, "starbridge_flutter.exe", SearchOption.AllDirectories).Length == 1,
            "P2-1 unbound modifiable inventory proves nothing");
        using var changed = new InstalledUpdateRecoveryTests.Fixture("committed");
        tree = Path.Combine(changed.Root, "previous");
        var inventory = Path.Combine(tree, "_starbridge", "payload-files-v1.json");
        Directory.CreateDirectory(Path.GetDirectoryName(inventory)!);
        InstalledUpdateFiles.Write(inventory, new { schemaVersion = 1, files = new[] { Proof("starbridge_flutter.exe", "old") } });
        var bound = InstalledUpdatePreservation.Describe(tree, inventory);
        planPath = Path.Combine(changed.Root, InstalledUpdatePlan.FileName);
        plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(planPath) with { PreviousMetadata = InstalledUpdatePreservation.Pack([bound]) };
        InstalledUpdateFiles.Write(planPath, plan, true);
        File.WriteAllText(inventory, " " + File.ReadAllText(inventory));
        InstalledUpdatePreservation.KeepWorkspace(changed.Installation, changed.Root, changed.Data);
        Check(Directory.GetFiles(changed.Parent, "starbridge_flutter.exe", SearchOption.AllDirectories).Length == 1,
            "P2-1 modified tree inventory no longer matches the plan digest");
    }

    private static void Evidence(bool native = true)
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        Directory.CreateDirectory(f.Installation);
        var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(f.Root, InstalledUpdatePlan.FileName));
        var health = InstalledLaunchHealth.Create(f.Root, plan, new InstalledUpdateTransaction(f.Installation, f.Root).Read(), DateTimeOffset.UtcNow);
        InstalledUpdateFiles.Write(Path.Combine(f.Installation, InstalledLaunchHealth.FileName), health with { Failures = 99 });
        Check(InstalledUpdatePreservation.RuntimeMetadata(f.Installation) == InstalledUpdatePreservation.Pack([]), "P2-6 invalid health is optional");
        FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => Registration(f, "0.7.5"));
        Check(Directory.Exists(f.Root), "P2-6 invalid health skips cleanup");
        File.Delete(Path.Combine(f.Installation, InstalledLaunchHealth.FileName));
        InstalledUpdateFiles.Write(Path.Combine(f.Root, "health-retention.json"), health with { HealthyStarts = 99 });
        FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => Registration(f, "0.7.5"));
        Check(Directory.Exists(f.Root), "P2-6 invalid retention skips cleanup");
        using var cache = new InstalledUpdateRecoveryTests.Fixture("committed");
        File.Delete(Path.Combine(cache.Root, InstalledUpdatePlan.FileName));
        File.Delete(Path.Combine(cache.Root, "installed-state.json"));
        var mine = Path.Combine(cache.Root, "installer-" + Guid.NewGuid().ToString("N") + ".exe"); File.WriteAllText(mine, "mine");
        var snapshot = cache.Snapshot();
        FlutterInstalledUpdateInstallation.DeleteOwnedWorkspace(cache.Installation, cache.Root);
        var archive = Directory.GetDirectories(cache.Parent, ".starbridge-kept-update-*").Single();
        Check(!Directory.Exists(cache.Root) && File.ReadAllText(Path.Combine(archive, Path.GetFileName(mine))) == "mine",
            "P2-3 no-plan cache only archives");
        Check(Directory.GetFiles(archive, "*", SearchOption.AllDirectories).Length == snapshot.Length,
            "P2-3 no-plan archive loses no unknown files");
        using var live = new InstalledUpdateRecoveryTests.Fixture("moving-old");
        var staged = Path.Combine(live.Root, InstalledUpdateFiles.Read<InstalledUpdatePlan>(Path.Combine(live.Root, InstalledUpdatePlan.FileName)).InstallerName);
        File.Delete(Path.Combine(live.Root, InstalledUpdatePlan.FileName));
        File.Delete(Path.Combine(live.Root, "installed-state.json"));
        File.WriteAllText(staged, "staged");
        Directory.SetCreationTimeUtc(live.Root, DateTime.UtcNow.AddHours(-2));
        using (var reader = new FileStream(staged, FileMode.Open, FileAccess.Read, FileShare.Read)) {
            FlutterInstalledUpdateInstallation.PruneCompleted(live.Installation, () => throw new Exception("cache read registration"));
            Check(File.Exists(staged) && Directory.Exists(live.Root), "P2-3 live installer lease preserves its original path");
        }
        FlutterInstalledUpdateInstallation.PruneCompleted(live.Installation, () => throw new Exception("cache read registration"));
        Check(!Directory.Exists(live.Root) && Directory.GetFiles(live.Parent, Path.GetFileName(staged), SearchOption.AllDirectories).Length == 1,
            "P2-3 released no-plan cache archives instead of deleting");
        if (!native) return;
        Directory.CreateDirectory(Path.Combine(f.Installation, "_starbridge"));
        InstalledUpdateFiles.Write(Path.Combine(f.Installation, "_starbridge", "payload-files-v1.json"), new { schemaVersion = 99, files = Array.Empty<object>() });
        Check(InstalledUpdatePreservation.PreviousMetadata(f.Installation, "0.7.5").Length == 0, "P2-6 invalid inventory is optional");
        var file = Path.Combine(f.Installation, "same.txt"); File.WriteAllText(file, "checked");
        var proof = InstalledUpdatePreservation.Describe(f.Installation, file);
        File.WriteAllText(file, "changed");
        using (var paths = new InstalledUpdatePathLease()) paths.DeleteMatching(file, proof);
        Check(File.ReadAllText(file) == "changed", "P2-3 content changes retained by same-handle delete");
    }

    private static void Retry()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
        var path = Path.Combine(f.Root, "record.json"); File.WriteAllText(path, "old");
        File.SetAttributes(path, FileAttributes.ReadOnly);
        try {
            Check(!InstalledUpdateFiles.RecoverableReplacement(new UnauthorizedAccessException(), path), "P2-7 readonly is permanent");
            Check(!InstalledUpdateFiles.RecoverableReplacement(new IOException("sharing", unchecked((int)0x80070020)), path),
                "P2-7 a known readonly attribute remains permanent even when a competing lock exists");
            var failed = false;
            try { InstalledUpdateFiles.Write(path, new { value = 1 }, true); } catch (UnauthorizedAccessException) { failed = true; }
            Check(failed && !Directory.GetFiles(f.Root, "*.tmp").Any(), "P2-7 failed write removes its temporary file");
        } finally { File.SetAttributes(path, FileAttributes.Normal); }
        Check(!InstalledUpdateFiles.RecoverableReplacement(new IOException("permanent", unchecked((int)0x80070070)), path), "P2-7 disk-full never retried");
        Check(!InstalledUpdateFiles.RecoverableReplacement(new UnauthorizedAccessException(), path), "P2-7 unexplained access denied without a competing handle is permanent");
        using var held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        Check(InstalledUpdateFiles.RecoverableReplacement(new IOException("sharing", unchecked((int)0x80070020)), path), "P2-7 sharing violation retried");
        Check(InstalledUpdateFiles.RecoverableReplacement(new UnauthorizedAccessException(), path), "P2-7 open-file access denied retried");
        try { InstalledUpdateFiles.Write(path, new { value = 2 }, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        Check(!Directory.GetFiles(f.Root, "*.tmp").Any(), "P2-7 exhausted sharing retry leaves no temp");
    }

    private static FlutterPayloadFile Proof(string name, string value) => new(name, System.Text.Encoding.UTF8.GetByteCount(value),
        Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(value))).ToLowerInvariant());
    private static InstalledUpdateRegistration Registration(InstalledUpdateRecoveryTests.Fixture f, string version) =>
        new(f.Installation, version, "StarBridge.Flutter", "\"" + Path.Combine(f.Installation, "unins000.exe") + "\"");
    private static string FindRoot() {
        var current = new DirectoryInfo(AppContext.BaseDirectory);
        while (current is not null && !File.Exists(Path.Combine(current.FullName, "StarBridge.sln"))) current = current.Parent;
        return current?.FullName ?? throw new Exception("test repository root missing");
    }
    private sealed class Operations : IInstalledUpdateOperations {
        internal Action? Authorize, Arm;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) { }
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) => Task.CompletedTask;
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => Task.FromResult(true);
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void RequireRecoveryReplacementAllowed() => Authorize?.Invoke();
        public void ArmRecovery() => Arm?.Invoke();
    }
}

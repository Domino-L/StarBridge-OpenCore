using StarBridge.HostRuntime.Updates;

internal static class InstalledUpdateJyTests
{
    private static int _passed;
    private static void Check(bool value, string label) {
        if (!value) throw new Exception("JY: " + label);
        _passed++;
    }

    internal static async Task Verify()
    {
        StateWithoutPlan();
        AtomicRetirement();
        ArchivePrechecks();
        VersionOwnership();
        DirectoryStreams();
        await RegisteredRunner();
        await HandoffRetry();
        Console.WriteLine($"SUMMARY JY passed={_passed} failed=0");
    }

    private static InstalledUpdateRegistration Registration(InstalledUpdateRecoveryTests.Fixture f, string version = "0.7.5") =>
        new(f.Installation, version, "StarBridge.Flutter", "\"" + Path.Combine(f.Installation, "unins000.exe") + "\"");

    private static void StateWithoutPlan()
    {
        foreach (var phase in new[] { "committed", "rolled-back", "prepared", "not-started" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture(phase);
            Directory.CreateDirectory(f.Installation);
            if (phase is "prepared" or "not-started") Directory.Delete(Path.Combine(f.Root, "previous"), true);
            File.Delete(Path.Combine(f.Root, InstalledUpdatePlan.FileName));
            var before = Directory.GetFiles(f.Root, "*", SearchOption.AllDirectories)
                .Select(p => (Path.GetRelativePath(f.Root, p), File.ReadAllBytes(p))).ToArray();
            var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f));
            var archive = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
            Check(Directory.Exists(next) && !Directory.Exists(f.Root), "P1-2 inactive state without plan permits next preparation: " + phase);
            Check(before.Length == Directory.GetFiles(archive, "*", SearchOption.AllDirectories).Length &&
                before.All(item => item.Item2.SequenceEqual(File.ReadAllBytes(Path.Combine(archive, item.Item1)))),
                "P1-2 orphan archive retains every file including state: " + phase);
        }
    }

    internal static InstalledUpdatePlan BindRunner(InstalledUpdateRecoveryTests.Fixture f, InstalledUpdatePlan plan)
    {
        var helperRoot = Path.Combine(f.Root, InstalledUpdatePlan.NewRecoveryHelperDirectory());
        Directory.CreateDirectory(helperRoot);
        var helper = Path.Combine(helperRoot, "StarBridge.UpdateHelper.exe");
        File.WriteAllText(helper, "new recovery helper fixture");
        return plan with {
            RecoveryHelper = new(Path.GetRelativePath(f.Root, helper).Replace('\\', '/'), "0.7.5", new string('A', 64)),
            HelperFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.Unpack(plan.HelperFiles),
                .. InstalledUpdatePreservation.DescribeHelper(f.Root, helperRoot)]) };
    }

    internal static void PackageReceipt(string tree, string version)
    {
        var proof = InstalledUpdatePreservation.Describe(tree, Path.Combine(tree, "_starbridge", "payload-files-v1.json"));
        InstalledUpdateFiles.Write(Path.Combine(tree, InstalledUpdatePreservation.PackageOwnership),
            new InstalledUpdatePreservation.PackageReceipt(1, version, proof.Sha256), true);
    }

    private static void CandidateTree(InstalledUpdateRecoveryTests.Fixture f)
    {
        Directory.CreateDirectory(Path.Combine(f.Installation, "native_host"));
        File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "new");
        File.WriteAllText(Path.Combine(f.Installation, "native_host", "StarBridge.NativeHost.exe"), "new");
    }

    private static async Task RegisteredRunner()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
        CandidateTree(f);
        var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        var plan = BindRunner(f, InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with { HealthRollback = true });
        InstalledUpdateFiles.Write(path, plan, true);
        var registry = new Dictionary<string, string>();
        var verifications = new List<(string Path, string Version)>();
        var entry = new InstalledUpdateRecoveryEntry((n, c, _) => registry[n] = c, n => registry.Remove(n),
            (p, v) => verifications.Add((p, v)));
        var operations = new Operations { Arm = () => entry.Arm(f.Root), Remove = () => entry.Remove(f.Root) };
        var tx = new InstalledUpdateTransaction(f.Installation, f.Root, move: (s, t) => {
            if (s != f.Installation) throw new IOException("power loss including compensation");
            Check(registry.Single().Value.StartsWith("\"" + Path.GetFullPath(Path.Combine(f.Root, plan.RecoveryHelper!.Path)) + "\" ", StringComparison.Ordinal),
                "P1-1 actual RunOnce executable is the new recovery helper before first rename");
            Directory.Move(s, t);
        });
        try { await tx.RecoverAsync(operations, healthRollback: true); throw new Exception("missing interruption"); }
        catch (IOException) { }
        Check(!Directory.Exists(f.Installation) && verifications.Single().Version == "0.7.5", "P1-1 interrupted layout and new helper version");
        var executable = registry.Single().Value.Split('"')[1];
        var resumedPlan = InstalledUpdatePlan.Read(path, executable, recovery: true);
        var candidate = new InstalledUpdateRecovery.Candidate(f.Root, resumedPlan, tx.Read());
        var checkedRunner = false;
        await InstalledUpdateRecovery.ValidateAsync(candidate, (p, v, _) => {
            if (p == executable) { checkedRunner = true; Check(v == "0.7.5", "P1-1 resume verifies target helper version"); }
            return Task.CompletedTask;
        }, default, f.KeysForJw);
        Check(checkedRunner, "P1-1 real resume validator reaches registered executable");
        foreach (var damage in new[] { "nonce", "version", "content", "path" }) {
            var damaged = damage switch {
                "nonce" => plan with { RecoveryHelper = plan.RecoveryHelper! with { Nonce = new string('B', 64) } },
                "version" => plan with { RecoveryHelper = plan.RecoveryHelper! with { Version = "0.7.4" } },
                "path" => plan with { RecoveryHelper = plan.RecoveryHelper! with { Path = "../helper/StarBridge.UpdateHelper.exe" } },
                _ => plan
            };
            if (damage == "content") File.WriteAllText(executable, "changed");
            InstalledUpdateFiles.Write(path, damaged, true);
            var rejected = false;
            try { entry.Arm(f.Root); } catch (InvalidDataException) { rejected = true; }
            Check(rejected, "P1-1 actual registration rejects changed " + damage);
            if (damage == "content") File.WriteAllText(executable, "new recovery helper fixture");
        }
        InstalledUpdateFiles.Write(path, plan, true);
        Check(await new InstalledUpdateTransaction(f.Installation, f.Root).RecoverAsync(operations, healthRollback: true) == "rolled-back" &&
            File.ReadAllText(Path.Combine(f.Installation, "starbridge_flutter.exe")) == "old", "P1-1 registered recovery restores launch path");
    }

    private sealed class PowerLoss : Exception { }
    private static void AtomicRetirement()
    {
        foreach (var fault in new[] { "denied", "before-move", "after-move", "between-record-deletes" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
            CandidateTree(f);
            var statePath = Path.Combine(f.Root, "installed-state.json");
            var before = f.Snapshot();
            string? archive = null;
            var interrupted = false;
            try {
                var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f),
                    archiveMove: (source, target) => {
                        archive = target;
                        Check(before.SequenceEqual(f.Snapshot()), "P1-2 no deletion before workspace move: " + fault);
                        Check(File.Exists(Path.Combine(source, InstalledUpdatePlan.FileName)) && File.Exists(Path.Combine(source, "installed-state.json")),
                            "P1-2 both journals accompany move: " + fault);
                        if (fault == "denied") throw new IOException("injected move denial");
                        if (fault == "before-move") throw new PowerLoss();
                        Directory.Move(source, target);
                        if (fault == "after-move") throw new PowerLoss();
                        File.SetAttributes(Path.Combine(target, "installed-state.json"), FileAttributes.ReadOnly);
                    });
                Check(Directory.Exists(next), "P1-2 archive denial/partial archive cleanup admits new preparation");
            } catch (PowerLoss) { interrupted = true; }
            if (fault is "denied" or "before-move") {
                Check(File.Exists(statePath) && File.Exists(Path.Combine(f.Root, InstalledUpdatePlan.FileName)), "P1-2 failed move retains both records");
                Check(before.All(p => f.Snapshot().Contains(p)), "P1-2 failed move retains every user and recovery file");
            } else {
                Check(!Directory.Exists(f.Root) && File.Exists(Path.Combine(archive!, "installed-state.json")), "P1-2 records only cleaned inside excluded archive");
                if (fault == "after-move") Check(File.Exists(Path.Combine(archive!, InstalledUpdatePlan.FileName)), "P1-2 crash after rename keeps both archive records");
                else Check(!File.Exists(Path.Combine(archive!, InstalledUpdatePlan.FileName)), "P1-2 interrupted record deletion cannot strand active workspace");
                File.SetAttributes(Path.Combine(archive!, "installed-state.json"), FileAttributes.Normal);
            }
            Check(interrupted == (fault is "before-move" or "after-move"), "P1-2 simulated power failure reached: " + fault);
            Check(Directory.Exists(FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f))),
                "P1-2 next preparation after restart: " + fault);
        }
        using var active = new InstalledUpdateRecoveryTests.Fixture("rolling-back");
        File.Delete(Path.Combine(active.Root, InstalledUpdatePlan.FileName));
        var refused = false;
        try { FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(active.Installation, () => Registration(active)); }
        catch (IOException) { refused = true; }
        Check(refused && Directory.Exists(active.Root), "P1-2 active orphan journal remains protected");
    }

    private static void ArchivePrechecks()
    {
        foreach (var phase in new[] { "committed", "installing" })
        foreach (var metadata in new[] { false, true })
        foreach (var reason in new[] { "over 8 GiB", "junction inside previous" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture(phase);
            CandidateTree(f);
            if (metadata) {
                var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
                InstalledUpdateFiles.Write(path, InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with { PreviousMetadata = "[]" }, true);
            }
            var before = f.Snapshot();
            var checks = 0;
            var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f, "0.7.6"),
                archiveCheck: _ => { checks++; throw new IOException(reason); });
            Check(Directory.Exists(next) && checks == 1 && before.All(p => f.Snapshot().Contains(p)), "P2-1 superseded precheck keeps and continues: " + reason);
        }
        using var active = new InstalledUpdateRecoveryTests.Fixture("rolling-back");
        var reachedCleanup = false;
        var refused = false;
        try { FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(active.Installation, () => Registration(active),
            archiveCheck: _ => reachedCleanup = true); }
        catch (IOException) { refused = true; }
        Check(refused && !reachedCleanup, "P2-1 active transaction refuses before optional cleanup");
        using var final = new InstalledUpdateRecoveryTests.Fixture("committed");
        CandidateTree(final);
        Check(Directory.Exists(FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(final.Installation, () => Registration(final),
            archiveCheck: _ => throw new IOException("junction"))) && Directory.Exists(final.Root), "P2-1 finished target also keeps and continues");
    }

    private static void VersionOwnership()
    {
        foreach (var mode in new[] { "trusted", "missing", "wrong-version", "wrong-digest", "legacy-unbound", "cleanup-wrong-version" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
            CandidateTree(f);
            var tree = Path.Combine(f.Root, "previous");
            Directory.CreateDirectory(Path.Combine(tree, "_starbridge"));
            var inventory = Path.Combine(tree, "_starbridge", "payload-files-v1.json");
            var owned = InstalledUpdatePreservation.Describe(tree, Path.Combine(tree, "starbridge_flutter.exe"));
            InstalledUpdateFiles.Write(inventory, new { schemaVersion = 1, files = new[] { owned } });
            if (mode != "missing") PackageReceipt(tree, mode == "wrong-version" ? "0.7.6" : "0.7.4");
            if (mode == "wrong-digest") InstalledUpdateFiles.Write(Path.Combine(tree, InstalledUpdatePreservation.PackageOwnership),
                new InstalledUpdatePreservation.PackageReceipt(1, "0.7.4", new string('b', 64)), true);
            var metadata = InstalledUpdatePreservation.PreviousMetadata(tree, "0.7.4");
            Check(metadata.Length > 0 == (mode is "trusted" or "legacy-unbound" or "cleanup-wrong-version"), "P2-2 capture requires version and digest: " + mode);
            if (mode == "legacy-unbound") metadata = [InstalledUpdatePreservation.Describe(tree, inventory)];
            var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
            var plan = InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with {
                CurrentVersion = mode == "cleanup-wrong-version" ? "0.7.3" : "0.7.4",
                PreviousMetadata = InstalledUpdatePreservation.Pack(metadata) };
            InstalledUpdateFiles.Write(path, plan, true);
            var next = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f));
            var archive = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
            Check(Directory.Exists(next) && File.Exists(Path.Combine(archive, "previous", "starbridge_flutter.exe")) == (mode != "trusted"),
                "P2-2 cleanup requires source version binding: " + mode);
        }
        foreach (var wrongVersion in new[] { false, true }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("rolled-back");
            CandidateTree(f);
            var tree = Path.Combine(f.Root, "failed");
            Directory.CreateDirectory(Path.Combine(tree, "_starbridge"));
            var file = Path.Combine(tree, "starbridge_flutter.exe"); File.WriteAllText(file, "failed target");
            InstalledUpdateFiles.Write(Path.Combine(tree, "_starbridge", "payload-files-v1.json"), new {
                schemaVersion = 1, files = new[] { InstalledUpdatePreservation.Describe(tree, file) } });
            PackageReceipt(tree, "0.7.5");
            var metadata = InstalledUpdatePreservation.PreviousMetadata(tree, "0.7.5");
            var statePath = Path.Combine(f.Root, "installed-state.json");
            var state = new InstalledUpdateTransaction(f.Installation, f.Root).Read() with {
                Version = wrongVersion ? "0.7.6" : "0.7.5", InstalledMetadata = InstalledUpdatePreservation.Pack(metadata) };
            InstalledUpdateFiles.Write(statePath, state, true);
            FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f, "0.7.4"));
            var archive = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
            Check(File.Exists(Path.Combine(archive, "failed", "starbridge_flutter.exe")) == wrongVersion,
                "P2-2 failed tree cleanup binds target version as well as digest");
        }
    }

    private static void DirectoryStreams()
    {
        using var f = new InstalledUpdateRecoveryTests.Fixture("committed");
        CandidateTree(f);
        var helper = Path.Combine(f.Root, "helper");
        File.WriteAllText(helper + ":personal", "directory stream 中文");
        var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
        InstalledUpdateFiles.Write(path, InstalledUpdateFiles.Read<InstalledUpdatePlan>(path) with {
            HelperFiles = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.DescribeHelper(f.Root, helper)) }, true);
        FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(f.Installation, () => Registration(f));
        var archive = Directory.GetDirectories(f.Parent, ".starbridge-kept-update-*").Single();
        Check(File.ReadAllText(Path.Combine(archive, "helper") + ":personal") == "directory stream 中文", "P2-3 emptied owned directory keeps named stream through cleanup");
        Check(!Directory.GetFiles(Path.Combine(archive, "helper")).Any(), "P2-3 default files removed without deleting directory stream");
    }

    private static async Task HandoffRetry()
    {
        foreach (var fault in new[] { "none", "authorization", "moved", "changed-old", "changed-new", "registration" }) {
            using var f = new InstalledUpdateRecoveryTests.Fixture("committed", silent: true);
            CandidateTree(f);
            var path = Path.Combine(f.Root, InstalledUpdatePlan.FileName);
            var candidate = new InstalledUpdateRecovery.Candidate(f.Root, InstalledUpdateFiles.Read<InstalledUpdatePlan>(path),
                new InstalledUpdateTransaction(f.Installation, f.Root).Read());
            Task Verify(string p, string v, CancellationToken _) {
                if (p.EndsWith("starbridge_flutter.exe", StringComparison.Ordinal) && File.ReadAllText(p) != (v == "0.7.4" ? "old" : "new"))
                    throw new InvalidDataException("injected version verification");
                return Task.CompletedTask;
            }
            var updated = BindRunner(f, candidate.Plan with { HealthRollback = true });
            await InstalledLaunchHealthBootstrap.BeginHandoffAsync(candidate, updated, Verify, default, f.KeysForJw, () => Registration(f));
            candidate = candidate with { Plan = updated };
            Check(InstalledUpdateRecovery.Attempts(candidate) == 1, "P2-4 first real bootstrap handoff is durable");
            if (fault == "authorization") {
                var authorized = candidate.State with { HealthRollbackAuthorization = new(f.Installation, f.Root, "0.7.5", candidate.State.Nonce) };
                InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"), authorized, true);
                candidate = candidate with { State = authorized };
            }
            if (fault == "moved") Directory.Move(f.Installation, Path.Combine(f.Root, "failed"));
            if (fault == "changed-old") File.WriteAllText(f.OriginalExe, "changed");
            if (fault == "changed-new") File.WriteAllText(Path.Combine(f.Installation, "starbridge_flutter.exe"), "changed");
            if (fault == "registration") File.WriteAllText(Path.Combine(f.Root, "registration.json"), "{}");
            var rejected = false;
            try { await InstalledLaunchHealthBootstrap.BeginHandoffAsync(candidate, updated, Verify, default, f.KeysForJw, () => Registration(f)); }
            catch (Exception e) when (e is IOException or InvalidDataException or System.Text.Json.JsonException) { rejected = true; }
            Check(rejected == (fault != "none"), "P2-4 retry only for verified unmoved unauthorized trees: " + fault);
            if (fault == "none") {
                Check(InstalledUpdateRecovery.Attempts(candidate) == 2, "P2-4 one retry persists second attempt");
                rejected = false;
                try { await InstalledLaunchHealthBootstrap.BeginHandoffAsync(candidate, updated, Verify, default, f.KeysForJw, () => Registration(f)); }
                catch (IOException) { rejected = true; }
                Check(rejected, "P2-4 third handoff is refused");
            }
        }
    }

    private sealed class Operations : IInstalledUpdateOperations
    {
        internal Action? Arm, Remove;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => throw new Exception("unexpected capture");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) => throw new Exception("unexpected install");
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => throw new Exception("unexpected probe");
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void ArmRecovery() => Arm?.Invoke();
        public void RemoveRecovery() => Remove?.Invoke();
    }
}

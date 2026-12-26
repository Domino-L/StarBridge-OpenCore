using System.Diagnostics;
using StarBridge.HostRuntime.Updates;

internal static class SilentUpdateReviewTests
{
    internal static async Task Verify()
    {
        await SilentUpdateStagingTests.Verify();
        var passed = 0;
        void Check(bool value, string label) { if (!value) throw new Exception(label); passed++; }
        foreach (var silent in new[] { false, true }) {
            using var f = new Fixture();
            var notes = Path.Combine(f.Installation, "notes", "personal.txt");
            Directory.CreateDirectory(Path.GetDirectoryName(notes)!);
            File.WriteAllText(notes, "user original");
            for (var update = 0; update < 2; update++) {
                Directory.CreateDirectory(f.Root); f.WritePlan();
                File.WriteAllText(Path.Combine(f.Root, "user-added-to-transaction.txt"), "also keep");
                var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, silent: silent);
                Check(await transaction.ApplyAsync("0.7.4.3", new Operations(f), _ => Task.CompletedTask) == "committed", "update commits");
                FlutterInstalledUpdateInstallation.DeleteOwnedWorkspace(f.Installation, f.Root);
                // Kept copies sit beside the installation, on the same volume.
                string[] Kept(string name) => Directory
                    .GetDirectories(Path.GetDirectoryName(f.Installation)!, ".starbridge-kept-update-*")
                    .SelectMany(kept => Directory.GetFiles(kept, name, SearchOption.AllDirectories)).ToArray();
                Check(Kept("user-added-to-transaction.txt").Length == update + 1,
                    "unknown transaction additions are retained too");
                Check(Kept("personal.txt").Any(p => File.ReadAllText(p) == "user original"),
                    "two updates retain unknown user files");
            }
        }
        using (var f = new Fixture()) {
            var previous = Path.Combine(f.Root, "previous"); Directory.CreateDirectory(previous);
            File.WriteAllText(Path.Combine(previous, "mine.txt"), "keep");
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"),
                new InstalledUpdateTransaction.State(1, f.Installation, "0.7.4.3", new string('A', 64), "committed"));
            // A failed archive must not block the next update, and keeps everything.
            InstalledUpdatePreservation.KeepWorkspace(f.Installation, f.Root, f.Data, (_, _) => throw new IOException("fixture move denied"));
            Check(File.ReadAllText(Path.Combine(previous, "mine.txt")) == "keep", "failed move keeps old tree");
            Check(File.Exists(Path.Combine(f.Root, InstalledUpdatePlan.FileName)), "failed preservation move retains ownership plan");
            Check(File.Exists(Path.Combine(f.Root, "installed-state.json")), "failed preservation move retains transaction journal");
        }
        foreach (var reason in new[] { "shutdown", "logoff", "game", "power", "paused", "blocked", "expired", "revoked" }) {
            using var f = new Fixture(); var operations = new Operations(f) { DenyAfterWait = reason };
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, silent: true);
            Check(await transaction.ApplyAsync("0.7.4.3", operations, _ => Task.CompletedTask) == "not-started", reason + " final guard");
            Check(File.ReadAllText(f.Executable) == "original" && !Directory.Exists(Path.Combine(f.Root, "previous")) &&
                operations.Recovery.Arms == 0, reason + " untouched");
        }
        foreach (var probe in new[] { true, false }) {
            using var f = new Fixture(); var operations = new Operations(f) { Probe = probe };
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, silent: true);
            Check(await transaction.ApplyAsync("0.7.4.3", operations, _ => Task.CompletedTask) == (probe ? "committed" : "rolled-back"), "probe result");
            // A rollback registers the entry again before its own renames.
            Check(operations.Recovery.Arms == (probe ? 1 : 2) && operations.Recovery.Removes == 1 && operations.ArmedBeforeInstall && operations.QuickStartDeferred,
                "injected independent recovery entry surrounds replacement");
        }
        using (var f = new Fixture()) {
            using (InstalledUpdateClientEntry.Acquire(f.Installation)) {
                try { using var denied = InstalledUpdateClientEntry.Acquire(f.Installation); throw new Exception("normal launch entered replace window"); }
                catch (IOException) { passed++; }
            }
            using var allowed = InstalledUpdateClientEntry.Acquire(f.Installation);
            Check(allowed.CanWrite, "stale lock file does not block startup");
        }
        using (var f = new Fixture()) {
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, silent: true);
            Check(await transaction.ApplyAsync("0.7.4.3", new Operations(f), _ => throw new OperationCanceledException()) == "not-started", "receipt timeout terminalizes prepared");
            Check(transaction.Read().Phase == "not-started" && File.ReadAllText(f.Executable) == "original", "receipt timeout untouched");
        }
        using (var f = new Fixture()) {
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root);
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"),
                new InstalledUpdateTransaction.State(1, f.Installation, "0.7.4.3", new string('a', 64), "prepared"));
            using (FlutterInstalledUpdateInstallation.AcquireGate(f.Installation, ""))
                FlutterInstalledUpdateInstallation.RequireNoPendingTransaction(f.Installation,
                    readRegistration: () => new(f.Installation, "0.7.4.2", "fixture", "fixture"));
            Check(transaction.Read().Phase == "not-started" && File.ReadAllText(f.Executable) == "original", "dead helper prepared journal becomes reusable");
            FlutterInstalledUpdateInstallation.DeleteOwnedWorkspace(f.Installation, f.Root);
            Check(!Directory.Exists(f.Root), "reconciled preparation uses existing cleanup");
        }
        using (var f = new Fixture()) {
            Directory.CreateDirectory(Path.Combine(f.Root, "helper"));
            File.WriteAllText(Path.Combine(f.Root, "helper", "StarBridge.UpdateHelper.exe"), "fixture, never run");
            var registry = new Dictionary<string, string>();
            InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"),
                new InstalledUpdateTransaction.State(1, f.Installation, "0.7.5", new string('A', 64), "moving-old"));
            var entry = new InstalledUpdateRecoveryEntry((name, command, _) => registry.Add(name, command), name => registry.Remove(name), (_, _) => { });
            entry.Arm(f.Root);
            Check(registry.Single().Key.StartsWith("!StarBridge.Update.") &&
                registry.Single().Value == "\"" + Path.Combine(f.Root, "helper", "StarBridge.UpdateHelper.exe") +
                    "\" --installed-recover",
                "RunOnce command is outside installation and registry is injected");
            entry.Remove(f.Root);
            Check(registry.Count == 0, "recovery entry removed on completion");
        }
        var observations = 0; var waits = 0;
        await InstalledUpdateWindowsOperations.WaitForQuiescenceAsync(() => {
            if (++observations <= 3) throw new IOException("reopening runner still exiting");
        }, _ => { waits++; return Task.CompletedTask; }, default);
        Check(observations == 4 && waits == 3, "rollback waits for deferred quick reopen without killing it");
        using (var f = new Fixture()) {
            var transaction = new InstalledUpdateTransaction(f.Installation, f.Root, silent: true);
            var operations = new Operations(f) { DenyAfterArm = true };
            Check(await transaction.ApplyAsync("0.7.4.3", operations, _ => Task.CompletedTask) == "not-started",
                "guard changes while recovery entry is being armed");
            Check(File.ReadAllText(f.Executable) == "original" && operations.Recovery.Arms == 1 && operations.Recovery.Removes == 1,
                "last possible revocation leaves installation untouched and removes recovery entry");
        }
        long now = 0; var launches = 0;
        using (var permission = new UpdateStartPermission(default, TimeSpan.FromSeconds(1), () => now)) {
            now = Stopwatch.Frequency; // Setup stalls; no timer callback or real process.
            try { permission.Start(default, () => ++launches); throw new Exception("expired start accepted"); }
            catch (OperationCanceledException) { passed++; }
            Check(launches == 0, "monotonic deadline prevents stalled start");
        }
        now = 0;
        using (var permission = new UpdateStartPermission(default, TimeSpan.FromSeconds(1), () => now)) {
            permission.Start(default, () => { now = Stopwatch.Frequency; return true; });
            try { permission.RequireCurrent(default); throw new Exception("late receipt accepted"); }
            catch (OperationCanceledException) { passed++; }
        }
        using (var cancellationDuringStart = new CancellationTokenSource())
        using (var permission = new UpdateStartPermission(cancellationDuringStart.Token, TimeSpan.FromSeconds(5))) {
            permission.Start(default, () => {
                Task.Run(cancellationDuringStart.Cancel).WaitAsync(TimeSpan.FromSeconds(1)).GetAwaiter().GetResult();
                return true;
            });
            Check(cancellationDuringStart.IsCancellationRequested, "cancellation never waits on a stalled process start gate");
        }
        using (var cancellation = new CancellationTokenSource())
        using (var permission = new UpdateStartPermission(cancellation.Token, TimeSpan.FromSeconds(1))) {
            cancellation.Cancel();
            try { permission.Start(default, () => ++launches); throw new Exception("revoked start accepted"); }
            catch (OperationCanceledException) { passed++; }
        }
        using (var f = new Fixture()) {
            InstalledUpdateExitPermit.Grant(f.Root); InstalledUpdateExitPermit.Require(f.Root); InstalledUpdateExitPermit.Revoke(f.Root);
            try { InstalledUpdateExitPermit.Require(f.Root); throw new Exception("revoked permit accepted"); }
            catch (FileNotFoundException) { passed++; }
        }
        Console.WriteLine($"Silent install review: {passed} passed, 0 failed.");
    }
    internal static void VerifyStorage() {
        using (var f = new Fixture()) {
            void Check(bool value, string label) { if (!value) throw new Exception(label); }
            var store = new AutoUpdateStore(f.Data); var hash = new string('a', 64);
            store.MarkSilentInstallFailed("0.7.4.3", hash);
            Check(store.ReadStateForCheck().SilentInstallFailures.Contains(AutoUpdateStore.PackageKey("0.7.4.3", hash.ToUpperInvariant())), "failure persisted by package identity");
            Check(!store.ReadStateForCheck().SilentInstallFailures.Contains(AutoUpdateStore.PackageKey("0.7.4.3", new string('b', 64))), "new hash eligible");
        }

    }
    private sealed class Recovery : IInstalledUpdateRecoveryEntry {
        internal int Arms, Removes;
        public void Arm(string root) => Arms++;
        public void Remove(string root) => Removes++;
    }
    private sealed class Operations(Fixture f) : IInstalledUpdateOperations {
        internal readonly Recovery Recovery = new();
        internal bool Probe = true, ArmedBeforeInstall, QuickStartDeferred, DenyAfterArm;
        internal string? DenyAfterWait;
        private bool _waited;
        public void ValidateOriginal() { if (!File.Exists(f.Executable)) throw new IOException(); }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fixture registration");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) { _waited = true; return Task.CompletedTask; }
        public void RequireReplacementAllowed() { if (_waited && (DenyAfterWait is not null || DenyAfterArm && Recovery.Arms != 0)) throw new IOException(DenyAfterWait ?? "late revocation"); }
        public void ArmRecovery() => Recovery.Arm(f.Root);
        public void RemoveRecovery() => Recovery.Remove(f.Root);
        public Task InstallAsync(CancellationToken token) {
            ArmedBeforeInstall = Recovery.Arms == 1;
            Directory.CreateDirectory(f.Installation); File.WriteAllText(f.Executable, "candidate"); return Task.CompletedTask;
        }
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) {
            try { using var normalStart = InstalledUpdateClientEntry.Acquire(f.Installation); }
            catch (IOException) { QuickStartDeferred = true; }
            return Task.FromResult(Probe);
        }
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
    }
    private sealed class Fixture : IDisposable {
        private readonly string _parent = Path.Combine(Path.GetTempPath(), "starbridge-s2-review-" + Guid.NewGuid().ToString("N"));
        internal string Installation => Path.Combine(_parent, "client");
        internal string Root { get; }
        internal string Data => Path.Combine(_parent, "data");
        internal string Executable => Path.Combine(Installation, "starbridge_flutter.exe");
        internal Fixture() {
            Root = Path.Combine(_parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Installation); Directory.CreateDirectory(Root); Directory.CreateDirectory(Data);
            File.WriteAllText(Executable, "original"); WritePlan();
        }
        internal void WritePlan() => InstalledUpdateFiles.Write(Path.Combine(Root, InstalledUpdatePlan.FileName),
            new InstalledUpdatePlan(1, Installation, "0.7.4.2", Data, 10, 1, 11, 1, "installer-" + new string('a', 32) + ".exe"), replace: true);
        public void Dispose() => Directory.Delete(_parent, true);
    }
}

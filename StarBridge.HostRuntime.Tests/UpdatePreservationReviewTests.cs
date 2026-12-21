using StarBridge.HostRuntime.Updates;
using System.Security.Cryptography;

internal static class UpdatePreservationReviewTests
{
    internal static async Task Verify()
    {
        var passed = 0;
        void Check(bool value, string label) { if (!value) throw new Exception("preservation: " + label); passed++; }
        foreach (var mode in new[] { "untouched", "user-files", "no-inventory", "modified-package", "modified-helper", "modified-inventory" }) {
            using var f = new Fixture();
            f.Install("old", mode != "no-inventory");
            if (mode == "modified-inventory") {
                var inventory = Path.Combine(f.Installation, "_starbridge", "payload-files-v1.json");
                File.WriteAllText(inventory, " " + File.ReadAllText(inventory));
            }
            if (mode == "user-files") {
                File.WriteAllText(Path.Combine(f.Installation, "user.txt"), "personal");
                File.WriteAllText(Path.Combine(f.Installation, "shipped.txt"), "usr");
                File.WriteAllText(Path.Combine(f.Installation, "unins000.dat"), "modified uninstall data");
                Directory.CreateDirectory(Path.Combine(f.Installation, "user-empty-folder"));
            }
            for (var round = 0; round < 2; round++) {
                var targetVersion = round == 0 ? "0.7.5" : "0.7.6";
                var root = Path.Combine(f.Parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(root);
                var packageName = "installer-" + Guid.NewGuid().ToString("N") + ".exe";
                var package = Path.Combine(root, packageName); File.WriteAllText(package, "package");
                var helper = Path.Combine(root, "helper"); Directory.CreateDirectory(helper);
                var helperFile = Path.Combine(helper, "helper.dll"); File.WriteAllText(helperFile, "runtime");
                var plan = new InstalledUpdatePlan(1, f.Installation, f.Version, f.Data, 10, 1, 11, 1, packageName) {
                    Silent = true, TargetVersion = targetVersion, PackageSha256 = Hash("package"),
                    HelperFiles = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.DescribeHelper(root, helper)),
                    PreviousMetadata = InstalledUpdatePreservation.Pack(InstalledUpdatePreservation.PreviousMetadata(f.Installation, f.Version)) };
                InstalledUpdateFiles.Write(Path.Combine(root, InstalledUpdatePlan.FileName), plan);
                var tx = new InstalledUpdateTransaction(f.Installation, root, silent: true);
                var result = await tx.ApplyAsync(targetVersion, new Operations(f, mode != "no-inventory", targetVersion), _ => Task.CompletedTask,
                    committing: mode == "untouched" ? committed => {
                        var health = InstalledLaunchHealth.Create(root, plan, committed, DateTimeOffset.UtcNow.AddDays(-4)) with { HealthyStarts = 3 };
                        InstalledLaunchHealth.Write(f.Installation, health);
                        InstalledUpdateFiles.Write(Path.Combine(root, "health-retention.json"), health);
                    } : null);
                Check(result == "committed", mode + " update commits");
                if (mode == "modified-package") File.WriteAllText(package, "changed");
                if (mode == "modified-helper") File.WriteAllText(helperFile, "changed");
                if (mode == "untouched") {
                    var registration = new InstalledUpdateRegistration(f.Installation, targetVersion, "StarBridge.Flutter", "\"" + Path.Combine(f.Installation, "unins000.exe") + "\"");
                    FlutterInstalledUpdateInstallation.PruneCompleted(f.Installation, () => registration);
                } else InstalledUpdatePreservation.KeepWorkspace(f.Installation, root, f.Data);
                Check(!Directory.Exists(root), "workspace retired");
                var kept = f.Parent;
                if (mode == "untouched") Check(KeptFiles(kept, "*").Length == 0,
                    "untouched updates leave no owned files; unconfirmed directory stream queries may retain empty directories: " +
                    string.Join(",", KeptFiles(kept, "*").Select(p => Path.GetRelativePath(kept, p))));
                if (mode == "user-files") {
                    Check(KeptFiles(kept, "user.txt").Any(p => p.EndsWith(Path.Combine("previous", "user.txt")) && File.ReadAllText(p) == "personal"), "relative user-added path survives");
                    Check(KeptFiles(kept, "shipped.txt").Any(p => File.ReadAllText(p) == "usr"), "modified shipped file survives");
                    Check(KeptFiles(kept, "unins000.dat").Any(p => File.ReadAllText(p) == "modified uninstall data"), "modified installer-owned metadata survives");
                    Check(Directory.GetDirectories(kept, "user-empty-folder", SearchOption.AllDirectories).Length == 1, "unknown empty folder survives");
                }
                if (mode == "no-inventory") Check(KeptFiles(kept, "shipped.txt").Length == round + 1, "no inventory keeps old installation");
                if (mode == "modified-package") Check(KeptFiles(kept, packageName).Length == 1, "modified package survives");
                if (mode == "modified-helper") Check(KeptFiles(kept, "helper.dll").Length == round + 1, "modified helper survives");
                if (mode == "modified-inventory") Check(KeptFiles(kept, "payload-files-v1.json")
                    .Any(p => File.ReadAllText(p).StartsWith(' ')), "modified inventory itself survives");
            }
        }
        Console.WriteLine($"SUMMARY PRESERVATIONREVIEW passed={passed} failed=0");
    }
    private static string[] KeptFiles(string parent, string name) => Directory.GetDirectories(parent, ".starbridge-kept-update-*")
        .SelectMany(root => Directory.GetFiles(root, name, SearchOption.AllDirectories)).ToArray();
    private static string Hash(string text) => Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(text))).ToLowerInvariant();
    private sealed class Fixture : IDisposable {
        internal string Parent { get; } = Path.Combine(Path.GetTempPath(), "starbridge-preservation-" + Guid.NewGuid().ToString("N"));
        internal string Installation => Path.Combine(Parent, "client");
        internal string Data => Path.Combine(Parent, "data");
        internal string Version { get; private set; } = "0.7.4";
        internal void Install(string value, bool inventory, string version = "0.7.4") {
            Version = version;
            Directory.CreateDirectory(Installation);
            File.WriteAllText(Path.Combine(Installation, "starbridge_flutter.exe"), value);
            File.WriteAllText(Path.Combine(Installation, "shipped.txt"), value);
            File.WriteAllText(Path.Combine(Installation, "unins000.exe"), "uninstaller " + value);
            File.WriteAllText(Path.Combine(Installation, "unins000.dat"), "uninstall data " + value);
            if (inventory) {
                Directory.CreateDirectory(Path.Combine(Installation, "_starbridge"));
                InstalledUpdateFiles.Write(Path.Combine(Installation, "_starbridge", "payload-files-v1.json"), new {
                    schemaVersion = 1, files = new[] { "shipped.txt", "starbridge_flutter.exe" }.Select(p => new FlutterPayloadFile(p, new FileInfo(Path.Combine(Installation, p)).Length, Hash(value))).ToArray() });
                var proof = InstalledUpdatePreservation.Describe(Installation, Path.Combine(Installation, "_starbridge", "payload-files-v1.json"));
                InstalledUpdateFiles.Write(Path.Combine(Installation, InstalledUpdatePreservation.PackageOwnership),
                    new InstalledUpdatePreservation.PackageReceipt(1, version, proof.Sha256), true);
                InstalledUpdatePreservation.RecordInstalledMetadata(Installation, version);
            }
        }
        public void Dispose() => Directory.Delete(Parent, true);
    }
    private sealed class Operations(Fixture f, bool inventory, string targetVersion) : IInstalledUpdateOperations {
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "synthetic registration");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token) { f.Install("new", inventory, targetVersion); return Task.CompletedTask; }
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => Task.FromResult(true);
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
    }
}

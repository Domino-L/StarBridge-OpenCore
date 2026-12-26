using System.Security.Cryptography;
using StarBridge.HostRuntime.Updates;

internal static class SilentUpdateStagingTests
{
    internal static async Task Verify()
    {
        void Check(bool value, string label) { if (!value) throw new Exception("Silent staging: " + label); }

        var ready = new AutoUpdateReady("0.7.5.1", new string('a', 64), 10, "package.exe", "bWFuaWZlc3Q=", DateTimeOffset.UnixEpoch,
            ReadyGeneration: Guid.NewGuid());
        Check(FlutterInstalledUpdateInstallation.SamePackage(ready, ready with { PreparedAt = DateTimeOffset.UtcNow, ReadyGeneration = Guid.NewGuid() }),
            "a repeated check keeps the staged package");
        foreach (var other in new[] { ready with { Version = "0.7.5.2" }, ready with { Sha256 = new string('b', 64) }, ready with { Bytes = 11 },
            ready with { FileName = "other.exe" }, ready with { ManifestBase64 = "b3RoZXI=" },
            ready with { Patch = new DeltaReady("0.7.5", "f", "p", "d") } })
            Check(!FlutterInstalledUpdateInstallation.SamePackage(ready, other), "a different package is staged again");

        foreach (var change in new[] { "none", "content", "added", "removed", "manifest", "plan" }) {
            using var f = new Fixture();
            var plan = f.Stage();
            var library = Path.Combine(f.Root, "helper", "sub", "library.dll");
            if (change == "content") File.WriteAllText(library, "LIBRARY");
            if (change == "added") File.WriteAllText(Path.Combine(f.Root, "helper", "version.dll"), "planted");
            if (change == "removed") File.Delete(library);
            if (change == "manifest") File.WriteAllText(Path.Combine(f.Root, "installer-manifest.json"), "{ }");
            if (change == "plan") InstalledUpdateFiles.Write(Path.Combine(f.Root, InstalledUpdatePlan.FileName), plan with { TestChannel = true }, replace: true);
            var accepted = true;
            try { FlutterInstalledUpdateInstallation.RequireStagedUnchanged(f.Root, plan); } catch (InvalidDataException) { accepted = false; }
            Check(accepted == (change == "none"), "exit check for " + change);
        }

        // An attempt that never started its helper used to stay beside the installation
        // forever, with the whole package inside. Only proven files may go.
        foreach (var change in new[] { "none", "partial", "replaced-partial", "partial-library", "missing", "foreign", "changed", "directory-stream", "in-use", "cancelled" }) {
            using var f = new Fixture();
            f.Stage();
            var package = Path.Combine(f.Root, f.Package);
            var library = Path.Combine(f.Root, "helper", "sub", "library.dll");
            var own = f.Own();
            if (change.EndsWith("partial")) {
                File.WriteAllText(package, "pac");
                using (var file = File.OpenRead(package)) own = f.Own(InstalledUpdatePathLease.Identify(file.SafeFileHandle));
                if (change == "replaced-partial") { File.WriteAllText(package + ".new", "own"); File.Delete(package); File.Move(package + ".new", package); }
            }
            if (change == "partial-library") File.WriteAllText(library, "lib");
            if (change == "missing") Directory.Delete(Path.Combine(f.Root, "helper"), true);
            if (change == "foreign") File.WriteAllText(Path.Combine(f.Root, "helper", "mine.txt"), "mine");
            if (change == "changed") File.WriteAllText(library, "LIBRARY");
            if (change == "directory-stream") File.WriteAllText(Path.GetDirectoryName(library) + ":personal", "mine");
            var before = f.Left();
            bool? deleted = null;
            using (var token = new CancellationTokenSource())
            using (change == "in-use" ? new FileStream(package, FileMode.Open, FileAccess.Read, FileShare.Read) : null) {
                if (change == "cancelled") token.Cancel();
                try { deleted = own.Delete(f.Root, token.Token); } catch (OperationCanceledException) { }
            }
            Check(deleted == (change switch { "cancelled" => null, "in-use" => false, _ => true }), "result for " + change);
            string?[] expected = change switch {
                "replaced-partial" => [f.Package], "partial-library" or "changed" => ["library.dll"], "foreign" => ["mine.txt"],
                "in-use" or "cancelled" => before, _ => [] };
            Check(f.Left().SequenceEqual(expected) && Directory.Exists(f.Root) == (expected.Length > 0 || change == "directory-stream"), "clean up " + change + ": " + string.Join(", ", f.Left()));
            if (change == "directory-stream") Check(File.ReadAllText(Path.GetDirectoryName(library) + ":personal") == "mine", "a directory with its own stream stays");
        }

        // A second package that becomes ready while the first is being copied is not lost,
        // and the user's own update is never disturbed.
        using (var gate = new SemaphoreSlim(1, 1)) {
            var work = new CoalescedWork(gate);
            var first = new TaskCompletionSource();
            var rounds = 0;
            Task Round() => ++rounds == 1 ? first.Task : Task.CompletedTask;
            var running = work.RequestAsync(Round, CancellationToken.None);
            await work.RequestAsync(Round, CancellationToken.None);
            await work.RequestAsync(Round, CancellationToken.None);
            Check(rounds == 1, "one round at a time");
            first.SetResult();
            await running.WaitAsync(TimeSpan.FromSeconds(10));
            Check(rounds == 2, "requests during a round are answered by one more");
            await gate.WaitAsync();
            await work.RequestAsync(Round, CancellationToken.None);
            Check(rounds == 2, "nothing runs beside the user's own update");
            gate.Release();
            await work.RequestAsync(Round, CancellationToken.None);
            Check(rounds == 3 && gate.CurrentCount == 1, "it resumes afterwards");
        }

        FlutterInstalledUpdateInstallation.RequireStagingSpace(100 + AutoUpdateDownloader.DiskReserve, 100);
        var refused = false;
        try { FlutterInstalledUpdateInstallation.RequireStagingSpace(99 + AutoUpdateDownloader.DiskReserve, 100); } catch (IOException) { refused = true; }
        Check(refused, "a nearly full disk is left alone");
    }

    private sealed class Fixture : IDisposable
    {
        internal string Parent { get; } = Path.Combine(Path.GetTempPath(), "starbridge-staging-" + Guid.NewGuid().ToString("N"));
        internal string Installation => Path.Combine(Parent, "client");
        internal string Root { get; }
        internal string Package => "installer-" + new string('a', 32) + ".exe";

        internal Fixture()
        {
            Root = Path.Combine(Parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Installation);
            Directory.CreateDirectory(Path.Combine(Root, "helper", "sub"));
            File.WriteAllText(Path.Combine(Root, Package), "package");
            File.WriteAllText(Path.Combine(Root, "helper", "StarBridge.UpdateHelper.exe"), "helper");
            File.WriteAllText(Path.Combine(Root, "helper", "sub", "library.dll"), "library");
            File.WriteAllText(Path.Combine(Root, "installer-manifest.json"), "{}");
        }

        internal InstalledUpdateStaging Own(AutoUpdateFileId? unfinished = null) {
            var own = new InstalledUpdateStaging();
            own.Add(new(Package, 7, Convert.ToHexString(SHA256.HashData("package"u8))), unfinished);
            foreach (var path in new[] { "helper/StarBridge.UpdateHelper.exe", "helper/sub/library.dll", "installer-manifest.json", InstalledUpdatePlan.FileName })
                own.Add(InstalledUpdatePreservation.Describe(Root, Path.Combine(Root, path)));
            return own;
        }

        internal string?[] Left() => Directory.GetDirectories(Parent).Where(path => path != Installation)
            .SelectMany(path => Directory.GetFiles(path, "*", SearchOption.AllDirectories)).Select(Path.GetFileName).Order(StringComparer.Ordinal).ToArray();

        internal InstalledUpdatePlan Stage()
        {
            var plan = new InstalledUpdatePlan(1, Installation, "0.7.5", Path.Combine(Parent, "data"), 10, 1, 11, 1, Package) {
                Silent = true, TargetVersion = "0.7.5.1",
                PackageSha256 = Convert.ToHexString(SHA256.HashData("package"u8)).ToLowerInvariant(),
                HelperFiles = InstalledUpdatePreservation.Pack([.. InstalledUpdatePreservation.DescribeHelper(Root, Path.Combine(Root, "helper")),
                    InstalledUpdatePreservation.Describe(Root, Path.Combine(Root, "installer-manifest.json"))]) };
            InstalledUpdateFiles.Write(Path.Combine(Root, InstalledUpdatePlan.FileName), plan);
            return plan;
        }

        public void Dispose() => Directory.Delete(Parent, true);
    }
}

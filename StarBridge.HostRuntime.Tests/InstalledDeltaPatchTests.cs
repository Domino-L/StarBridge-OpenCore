using System.Security.Cryptography;
using System.Text;
using StarBridge.HostRuntime.Updates;

internal static class InstalledDeltaPatchTests
{
    private static int _passed;
    private static void Check(bool condition, string name)
    {
        if (!condition) throw new Exception(name);
        _passed++; Console.WriteLine("PASS DELTAINSTALL " + name);
    }
    private static string Hash(string text) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text))).ToLowerInvariant();
    private static FlutterPayloadFile Entry(string name, string text) => new(name, Encoding.UTF8.GetByteCount(text), Hash(text));
    private sealed class Fixture : IDisposable
    {
        internal readonly string Parent = Path.Combine(Path.GetTempPath(), "delta-install-" + Guid.NewGuid().ToString("N"));
        internal string Install => Path.Combine(Parent, "client");
        internal string Root { get; }
        internal string Previous => Path.Combine(Root, "previous");
        internal string Data => Path.Combine(Parent, "data");
        internal readonly DeltaReady Patch = new("0.7.4.2", FlutterDeltaInventory.Digest([
            Entry("gone.txt", "removed"), Entry("same.txt", "unchanged"), Entry("starbridge_flutter.exe", "old")]), new string('a', 64), "");
        internal Fixture()
        {
            Directory.CreateDirectory(Install);
            Directory.CreateDirectory(Data);
            Root = Path.Combine(Parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Root);
            File.WriteAllText(Path.Combine(Install, "starbridge_flutter.exe"), "old");
            File.WriteAllText(Path.Combine(Install, "gone.txt"), "removed");
            File.WriteAllText(Path.Combine(Install, "same.txt"), "unchanged");
            File.WriteAllText(Path.Combine(Install, "unins000.exe"), "Inno");
            File.WriteAllText(Path.Combine(Install, InstalledLaunchHealth.FileName), "runtime health state");
            File.WriteAllText(Path.Combine(Install, "launch-health.json.123.tmp"), "interrupted runner write");
        }
        internal static string[] Snapshot(string path) => Directory.GetFiles(path, "*", SearchOption.AllDirectories)
            .Order(StringComparer.Ordinal).Select(p => Path.GetRelativePath(path, p) + ":" + Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(p)))).ToArray();
        public void Dispose() => Directory.Delete(Parent, true);
    }
    private sealed class Operations(Fixture f, string fail = "") : IInstalledUpdateOperations
    {
        internal bool Waited, Installed;
        internal string[]? BackupSnapshot;
        public bool IsPatch => true;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fake");
        public void RestoreRegistration(string path) { }
        public Task WaitForOwnersAsync(CancellationToken token) { Waited = true; return Task.CompletedTask; }
        public Task PreparePatchAsync(CancellationToken token)
        {
            Check(Waited && Directory.Exists(f.Install) && !Directory.Exists(f.Previous), "baseline after owners before move");
            return InstalledDeltaPatch.PrepareAsync(f.Install, f.Patch, token, () => fail == "disk" ? 0 : long.MaxValue);
        }
        public async Task CopyPreviousAsync(string previous, CancellationToken token)
        {
            BackupSnapshot = Fixture.Snapshot(previous);
            var count = 0;
            await InstalledDeltaPatch.CopyAsync(previous, f.Install, token, (source, target, _) => {
                if (fail == "copy" && count++ == 1) throw new IOException("copy injected");
                File.Copy(source, target); return Task.CompletedTask;
            });
        }
        public Task InstallAsync(CancellationToken token)
        {
            Installed = true;
            if (fail == "installer") throw new IOException("fake installer exit 9");
            File.WriteAllText(Path.Combine(f.Install, "starbridge_flutter.exe"), "new");
            File.Delete(Path.Combine(f.Install, "gone.txt"));
            File.WriteAllText(Path.Combine(f.Install, "中文.txt"), "新版");
            Directory.CreateDirectory(Path.Combine(f.Install, "_starbridge"));
            InstalledUpdateFiles.Write(Path.Combine(f.Install, "_starbridge", "payload-files-v1.json"), new {
                schemaVersion = 1, files = new[] { Entry("same.txt", "unchanged"), Entry("starbridge_flutter.exe", "new"), Entry("中文.txt", "新版") } });
            if (fail == "verify") File.WriteAllText(Path.Combine(f.Install, "same.txt"), "damaged");
            if (fail == "extra") File.WriteAllText(Path.Combine(f.Install, "extra.txt"), "unexpected");
            return Task.CompletedTask;
        }
        public Task VerifyPayloadAsync(CancellationToken token) => InstalledDeltaPatch.VerifyPayloadAsync(f.Install, token);
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => Task.FromResult(fail != "probe");
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) => Task.CompletedTask;
        public void MarkPatchFailed() => new AutoUpdateStore(f.Data, _ => { }).MarkPatchFailed("0.7.4.3");
    }
    private static async Task ReparseAndOwnership()
    {
        using var f = new Fixture();
        var unrelated = Path.Combine(f.Parent, "unrelated");
        Directory.CreateDirectory(unrelated);
        File.WriteAllText(Path.Combine(unrelated, "untouched.txt"), "leave alone");
        try {
            await InstalledDeltaPatch.CopyAsync(unrelated, f.Install, default);
            throw new Exception("foreign source accepted");
        } catch (InvalidDataException) { Check(true, "foreign source rejected"); }
        Check(File.ReadAllText(Path.Combine(unrelated, "untouched.txt")) == "leave alone", "unrelated directory unchanged");
        Directory.Move(f.Install, f.Previous);
        var link = Path.Combine(f.Previous, "redirect");
        var start = new System.Diagnostics.ProcessStartInfo("cmd.exe") {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
        foreach (var arg in new[] { "/d", "/c", "mklink", "/J", link, unrelated }) start.ArgumentList.Add(arg);
        using var process = System.Diagnostics.Process.Start(start)!;
        Console.WriteLine("STARTED_DELTA_JUNCTION_PID=" + process.Id);
        await process.WaitForExitAsync();
        if (process.ExitCode != 0) throw new IOException("temporary junction creation failed");
        try {
            try { await InstalledDeltaPatch.CopyAsync(f.Previous, f.Install, default); throw new Exception("link accepted"); }
            catch (IOException) { Check(!Directory.Exists(f.Install), "reparse refused before copying"); }
            Check(File.ReadAllText(Path.Combine(unrelated, "untouched.txt")) == "leave alone", "link target untouched");
        } finally { Directory.Delete(link); }
    }
    internal static async Task Verify()
    {
        _passed = 0;
        try {
            foreach (var silent in new[] { false, true })
            foreach (var failure in new[] { "", "baseline", "disk", "copy", "installer", "verify", "extra", "probe" }) {
                using var f = new Fixture();
                if (failure == "baseline") File.WriteAllText(Path.Combine(f.Install, "same.txt"), "modified");
                var original = Fixture.Snapshot(f.Install);
                var operations = new Operations(f, failure);
                var tx = new InstalledUpdateTransaction(f.Install, f.Root, silent: silent);
                string result;
                try { result = await tx.ApplyAsync("0.7.4.3", operations, _ => Task.CompletedTask); }
                catch (Exception e) when ((failure is "baseline" or "disk") && e is IOException or InvalidDataException) { result = "not-started"; }
                if (failure == "") {
                    Check(result == "committed", "successful patch commits " + silent);
                    Check(original.SequenceEqual(Fixture.Snapshot(f.Previous)), "committed previous unchanged");
                    Check(File.ReadAllText(Path.Combine(f.Install, "starbridge_flutter.exe")) == "new" &&
                        File.ReadAllText(Path.Combine(f.Install, "中文.txt")) == "新版" && !File.Exists(Path.Combine(f.Install, "gone.txt")), "new payload exact content");
                    await InstalledDeltaPatch.VerifyPayloadAsync(f.Install, default);
                    Check(File.ReadAllText(Path.Combine(f.Install, "launch-health.json.123.tmp")) == "interrupted runner write",
                        "runner temporary excluded by real baseline and post-install verification " + silent);
                } else {
                    Check(result == (failure is "baseline" or "disk" ? "not-started" : "rolled-back"), failure + " outcome " + silent);
                    Check(original.SequenceEqual(Fixture.Snapshot(f.Install)), failure + " original intact");
                    if (operations.BackupSnapshot is not null)
                        Check(original.SequenceEqual(operations.BackupSnapshot), failure + " previous unchanged before restoration");
                    Check(new AutoUpdateStore(f.Data, _ => { }).ReadState().PatchFailedVersions.Contains("0.7.4.3"), failure + " durable full fallback memory");
                    if (failure is "baseline" or "disk") Check(!operations.Installed && !Directory.Exists(f.Previous), "preflight never moves or installs");
                }
            }
            await ReparseAndOwnership();
            foreach (var phase in new[] { "prepared", "moving-old", "copying", "installing", "verifying", "probing", "rolling-back", "restored", "committed" }) {
                using var f = new Fixture();
                var original = Fixture.Snapshot(f.Install);
                if (phase is not ("prepared" or "moving-old" or "restored")) {
                    Directory.Move(f.Install, f.Previous);
                    if (phase is not "rolling-back") {
                        Directory.CreateDirectory(f.Install);
                        File.WriteAllText(Path.Combine(f.Install, "partial.txt"), "partial copy or candidate");
                    }
                }
                InstalledUpdateFiles.Write(Path.Combine(f.Root, "installed-state.json"),
                    new InstalledUpdateTransaction.State(1, f.Install, "0.7.4.3", new string('a', 64), phase));
                var tx = new InstalledUpdateTransaction(f.Install, f.Root, silent: true);
                Check(tx.Read().Phase == phase, phase + " journal recognized");
                var op = new Operations(f);
                Check(await tx.RecoverAsync(op, healthRollback: phase == "committed") == "rolled-back", phase + " interruption recovered");
                Check(original.SequenceEqual(Fixture.Snapshot(f.Install)), phase + " exact old payload restored");
                Check(await tx.RecoverAsync(op) == "rolled-back", phase + " recovery idempotent");
            }
            Console.WriteLine($"SUMMARY DELTAINSTALL passed={_passed} failed=0");
        } catch { Console.WriteLine($"SUMMARY DELTAINSTALL passed={_passed} failed=1"); throw; }
    }
}

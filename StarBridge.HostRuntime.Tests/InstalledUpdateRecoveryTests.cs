using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Updates;

internal static partial class InstalledUpdateRecoveryTests
{
    internal static async Task<int> VerifyAffected()
    {
        var groups = new (string Name, Func<Task> Run)[] {
            ("recovery", Verify), ("recovery-fixes", VerifyFixes), ("manual-recovery-owners", VerifyManualRecoveryOwners),
            ("automatic-disabled", AutoUpdateBackgroundTests.DisabledStartupCheckAsync),
            ("manifest-budget", VerifyCheckBudget), ("prepare-cancellation", UpdatePrepareCancellationTests.Verify),
            ("bridge", FlutterUpdateBridgeTests.Verify), ("terms", UpdateTermsAdmissionTests.Run) };
        var failed = 0;
        foreach (var (name, run) in groups) {
            try { await run(); Console.WriteLine("PASS S1 " + name); }
            catch (Exception error) { failed++; Console.WriteLine("FAIL S1 " + name + ": " + error); }
        }
        Console.WriteLine($"SUMMARY S1 groupsPassed={groups.Length - failed} groupsFailed={failed}");
        return failed == 0 ? 0 : 1;
    }

    internal static async Task VerifyCheckBudget()
    {
        var calls = 0;
        var cancelled = false;
        using var source = new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/v1"),
            [new("jp", "https://offline.invalid/v2-jp"), new("hk", "https://offline.invalid/v2-hk")],
            "windows-x64", "0.7.4", new Dictionary<string, string>(), new Handler(async (_, token) => {
                if (++calls == 1) {
                    try { await Task.Delay(Timeout.InfiniteTimeSpan, token); }
                    catch (OperationCanceledException) { cancelled = true; throw; }
                }
                return new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.NotFound);
            }), diagnostic: _ => { });
        var result = await source.CheckForUpdateAsync().WaitAsync(TimeSpan.FromSeconds(30));
        Require(cancelled && calls == 3 && result.Status == "channel-unavailable", "stalled mirror did not release fallback budget");
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => send(request, token);
    }

    internal static async Task Verify()
    {
        var passed = 0;
        foreach (var phase in new[] { "moving-old", "installing", "probing", "rolling-back", "restored" }) {
            using var fixture = new Fixture(phase);
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            await fixture.Validate(candidate);
            InstalledUpdateRecovery.Begin(candidate);
            Require(InstalledUpdateRecovery.Attempts(candidate) == 1, "attempt was not durable");
            try { InstalledUpdateRecovery.Begin(candidate); throw new Exception("retry limit bypassed"); }
            catch (IOException) { }
            var operations = new Operations(fixture);
            var receipt = false;
            Require(await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations,
                _ => { receipt = true; Require(File.Exists(fixture.OriginalExe), "files moved before receipt"); return Task.CompletedTask; }) == "rolled-back",
                phase + " recovery failed");
            Require(receipt && operations.Restores == 1 && operations.Restarts == 1 &&
                File.ReadAllText(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) == "old", phase + " lost original");
            Require(await new InstalledUpdateTransaction(fixture.Installation, fixture.Root).RecoverAsync(operations) == "rolled-back" &&
                operations.Restarts == 1, "completed recovery replayed");
            passed++;
        }
        foreach (var damage in new[] { "manifest", "snapshot", "signature", "state", "plan", "attempt", "installer", "missing-installer-evidence", "backup", "development-root" }) {
            using var fixture = new Fixture(damage == "missing-installer-evidence" ? "installing" : "probing");
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            if (damage == "manifest") File.WriteAllText(Path.Combine(fixture.Root, "installer-manifest.json"), "{}");
            if (damage == "snapshot") File.WriteAllText(Path.Combine(fixture.Root, "registration.json"), "[]");
            if (damage == "missing-installer-evidence") {
                File.Delete(Path.Combine(fixture.Root, "installer-process.json"));
                InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "installed-state.json"), candidate.State with { BootId = null }, true);
            }
            if (damage == "backup") File.Delete(Path.Combine(fixture.Root, "previous", "unins000.dat"));
            if (damage == "development-root") File.WriteAllText(Path.Combine(fixture.Root, "previous", "StarBridge.sln"), "do-not-move");
            if (damage == "state") InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "installed-state.json"), candidate.State with { Nonce = "bad" }, true);
            if (damage == "plan") InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdatePlan.FileName), candidate.Plan with { DataRoot = fixture.Installation }, true);
            if (damage == "attempt") InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdateRecovery.AttemptFile),
                new InstalledUpdateRecovery.Attempt(1, fixture.Installation, "foreign", 1));
            if (damage == "installer") {
                using var process = System.Diagnostics.Process.GetCurrentProcess();
                InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "installer-process.json"), new {
                    pid = process.Id, startTicks = process.StartTime.ToUniversalTime().Ticks, path = Path.Combine(fixture.Root, candidate.Plan.InstallerName) }, true);
            }
            var before = fixture.Snapshot();
            var rejected = false;
            try {
                candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
                _ = InstalledUpdateRecovery.Attempts(candidate);
                await fixture.Validate(candidate, damage == "signature");
            }
            catch (Exception error) when (error is InvalidDataException or IOException or JsonException or InvalidOperationException) { rejected = true; }
            Require(rejected && before.SequenceEqual(fixture.Snapshot()), damage + " validation touched files");
            passed++;
        }
        using (var fixture = new Fixture("probing")) {
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            var foreign = candidate.Plan with { Installation = Path.Combine(fixture.Parent, "another-client") };
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdatePlan.FileName), foreign, true);
            var before = fixture.Snapshot();
            Require(InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4") is null && before.SequenceEqual(fixture.Snapshot()),
                "foreign installation touched");
            passed++;
        }
        using (var fixture = new Fixture("probing")) {
            var before = fixture.Snapshot();
            using var liveHelper = FlutterInstalledUpdateInstallation.AcquireGate(fixture.Installation, "");
            try { using var idle = FlutterInstalledUpdateInstallation.AcquireGate(fixture.Installation, ""); throw new Exception("live helper ignored"); }
            catch (IOException) { }
            Require(before.SequenceEqual(fixture.Snapshot()), "live helper changed files");
            passed++;
        }
        using (var fixture = new Fixture("probing")) {
            var path = Path.Combine(fixture.Root, InstalledUpdatePlan.FileName);
            var helper = Path.Combine(fixture.Root, "recovery-helper-" + Guid.NewGuid().ToString("N"), "StarBridge.UpdateHelper.exe");
            Require(InstalledUpdatePlan.Read(path, helper, recovery: true).Installation == fixture.Installation,
                "current signed recovery helper layout rejected");
            foreach (var invalid in new[] { helper, Path.Combine(fixture.Root, "recovery-helper-foreign", "StarBridge.UpdateHelper.exe"),
                Path.Combine(fixture.Parent, "recovery-helper-" + Guid.NewGuid().ToString("N"), "StarBridge.UpdateHelper.exe") }) {
                try { InstalledUpdatePlan.Read(path, invalid, recovery: invalid != helper); throw new Exception("recovery helper path escaped its mode/root"); }
                catch (InvalidDataException) { }
            }
            passed++;
        }
        Require(UpdateTimeBudget.ManifestAttempt * 9 <= UpdateTimeBudget.Check && UpdateTimeBudget.Check < TimeSpan.FromSeconds(150),
            "full v3/v2/v1 budget exceeds frontend deadline");
        foreach (var mirrors in new[] { 1, 2, 4 })
            Require(UpdateTimeBudget.DownloadAttempt >= TimeSpan.FromMinutes(10) &&
                UpdateTimeBudget.DownloadAttempt * mirrors < UpdateTimeBudget.Preparation &&
                UpdateTimeBudget.Preparation < TimeSpan.FromMinutes(42), "download mirrors exceed frontend deadline");
        passed++;
        Require(InstalledUpdateRecoveryNotice.NeedsLegacyNotice("0.7.4.1") &&
            !InstalledUpdateRecoveryNotice.NeedsLegacyNotice("0.7.4.2"), "legacy recovery result duplicated or lost");
        Require(InstalledUpdateRecoveryNotice.Message("zh-CN").Contains("已恢复") &&
            InstalledUpdateRecoveryNotice.Message("zh-TW").Contains("已恢復") &&
            InstalledUpdateRecoveryNotice.Message("en").StartsWith("The previous version"), "legacy result is not localized");
        passed++;
        Console.WriteLine($"SUMMARY S1RECOVERY passed={passed} failed=0");
    }

    private static void Require(bool value, string message) { if (!value) throw new Exception(message); }

    internal sealed class Fixture : IDisposable
    {
        internal string Parent { get; } = Path.Combine(Path.GetTempPath(), "s1-recovery-" + Guid.NewGuid().ToString("N"));
        internal string Installation => Path.Combine(Parent, "client");
        internal string Data => Path.Combine(Parent, "data");
        internal string Root { get; }
        internal string OriginalExe { get; }
        private readonly RSA _rsa = RSA.Create(2048);
        private readonly Dictionary<string, string> _keys;
        internal Fixture(string phase, bool silent = false)
        {
            Root = Path.Combine(Parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            var original = phase is "moving-old" or "restored" ? Installation : Path.Combine(Root, "previous");
            OriginalExe = Path.Combine(original, "starbridge_flutter.exe");
            Directory.CreateDirectory(Path.Combine(original, "native_host"));
            Directory.CreateDirectory(Root);
            Directory.CreateDirectory(Data);
            Directory.CreateDirectory(Path.Combine(Root, "helper"));
            foreach (var name in new[] { "starbridge_flutter.exe", "native_host/StarBridge.NativeHost.exe", "unins000.exe", "unins000.dat" })
                File.WriteAllText(Path.Combine(original, name), "old");
            File.WriteAllText(Path.Combine(Root, "helper", "StarBridge.UpdateHelper.exe"), "test-helper");
            var plan = new InstalledUpdatePlan(1, Installation, "0.7.4", Data, 1, 1, 2, 2,
                "installer-" + Guid.NewGuid().ToString("N") + ".exe") { Silent = silent };
            InstalledUpdateFiles.Write(Path.Combine(Root, InstalledUpdatePlan.FileName), plan);
            InstalledUpdateFiles.Write(Path.Combine(Root, "installed-state.json"),
                new InstalledUpdateTransaction.State(1, Installation, "0.7.5", new string('A', 64), phase) {
                    BootId = phase == "installing" ? Guid.NewGuid() : null });
            InstalledUpdateFiles.Write(Path.Combine(Root, "registration.json"), new[] {
                new InstalledUpdateRegistrySnapshot.Entry("InstallLocation", 1, [Installation]),
                new InstalledUpdateRegistrySnapshot.Entry("DisplayVersion", 1, ["0.7.4"]),
                new InstalledUpdateRegistrySnapshot.Entry("StarBridgeProduct", 1, ["StarBridge.Flutter"]),
                new InstalledUpdateRegistrySnapshot.Entry("UninstallString", 1, ["\"" + Path.Combine(Installation, "unins000.exe") + "\""]) });
            // Non-installing phases completed their installer wait. Installing
            // fixtures above model a previous boot; a dead loader alone is insufficient.
            InstalledUpdateFiles.Write(Path.Combine(Root, "installer-process.json"), new { pid = int.MaxValue, startTicks = 1,
                path = Path.Combine(Root, plan.InstallerName) });
            _keys = new() { ["fixture"] = _rsa.ToXmlString(false) };
            var manifest = new FlutterInstallerUpdateSource.Manifest("flutter", "windows-x64", "inno-setup", "0.7.5",
                "https://offline.invalid/setup.exe", new string('a', 64), "", "fixture", "");
            manifest = manifest with { Signature = Convert.ToBase64String(_rsa.SignData(
                Encoding.UTF8.GetBytes(FlutterInstallerUpdateSource.BuildPayload(manifest)), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };
            InstalledUpdateFiles.Write(Path.Combine(Root, "installer-manifest.json"), manifest);
        }
        internal Task Validate(InstalledUpdateRecovery.Candidate candidate, bool rejectSignature = false) =>
            InstalledUpdateRecovery.ValidateAsync(candidate, (_, _, _) => rejectSignature ?
                Task.FromException(new InvalidDataException("fixture signature rejected")) : Task.CompletedTask, default, _keys);
        internal IReadOnlyDictionary<string, string> KeysForJw => _keys;
        internal string[] Snapshot() => Directory.GetFiles(Parent, "*", SearchOption.AllDirectories).Order()
            .Select(file => Path.GetRelativePath(Parent, file) + ":" + Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(file)))).ToArray();
        public void Dispose() { _rsa.Dispose(); Directory.Delete(Parent, true); }
    }

    private sealed class Operations(Fixture fixture) : IInstalledUpdateOperations
    {
        internal int Restores, Restarts, OwnerWaits; internal bool BlockOwners;
        internal Func<CancellationToken, Task>? WaitOwners;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => throw new Exception("unexpected capture");
        public void RestoreRegistration(string path) { Restores++; }
        public Task WaitForOwnersAsync(CancellationToken token) { OwnerWaits++; return BlockOwners ? Task.FromException(new IOException("fixture owners still alive")) : WaitOwners?.Invoke(token) ?? Task.CompletedTask; }
        public Task InstallAsync(CancellationToken token) => throw new Exception("unexpected install");
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token) => throw new Exception("unexpected probe");
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) {
            Restarts++;
            Require(File.Exists(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) &&
                new InstalledUpdateTransaction(fixture.Installation, fixture.Root).Read().Phase == "rolled-back", "restart before durable restoration");
            return Task.CompletedTask;
        }
    }
}

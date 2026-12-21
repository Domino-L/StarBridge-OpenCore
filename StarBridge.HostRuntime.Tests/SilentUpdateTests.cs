using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Updates;

internal static class SilentUpdateTests
{
    internal static Task Verify() => Verify(includeStorage: true);
    internal static async Task Verify(bool includeStorage)
    {
        var passed = 0;
        void Check(bool value, string name) { if (!value) throw new Exception(name); passed++; }
        var guards = new[] {
            new SilentUpdateGuards(GameRunning: true), new SilentUpdateGuards(OverlayOpen: true),
            new SilentUpdateGuards(UnsavedDraft: true), new SilentUpdateGuards(TradeSubmitting: true),
            new SilentUpdateGuards(LowBattery: true), new SilentUpdateGuards(UnfinishedTransaction: true),
            new SilentUpdateGuards(SessionEnding: true) };
        var handoffs = 0;
        foreach (var guard in guards.Append(new SilentUpdateGuards()))
        {
            var before = handoffs;
            await SilentUpdatePolicy.HandoffIfAllowedAsync(_ => Task.FromResult(guard.AllowsInstall),
                _ => { handoffs++; return Task.CompletedTask; }, default);
            Check(handoffs - before == (guard.AllowsInstall ? 1 : 0), "guard handoff");
        }
        Check(new SilentUpdateGuards().AllowsInstall, "all guards allow");
        var held = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        CancellationToken timedToken = default;
        var bounded = SilentUpdatePolicy.RunBoundedAsync(token => { timedToken = token; started.SetResult(); return held.Task; }, default,
            TimeSpan.FromMilliseconds(10), TimeSpan.FromMilliseconds(30));
        await started.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await bounded;
        Check(timedToken.IsCancellationRequested, "bounded noncooperative exit");
        held.SetResult();
        Check(SilentUpdateEnvironment.IsLowBattery(true, 19) && !SilentUpdateEnvironment.IsLowBattery(true, 20) &&
            !SilentUpdateEnvironment.IsLowBattery(false, 19) && SilentUpdateEnvironment.IsLowBattery(true, 255), "battery boundary");

        using var rsa = RSA.Create(2048); // Ephemeral test signing material, never persisted.
        var keys = new Dictionary<string, string> { ["fixture"] = rsa.ToXmlString(false) };
        var now = new DateTimeOffset(2026, 12, 9, 0, 0, 0, TimeSpan.Zero);
        var bytes = Encoding.UTF8.GetBytes("fixture installer, never executed");
        var sha = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        var release = new FlutterUpdateChannelRelease("0.7.4.3", [new("jp", "https://example.invalid/installer.exe")],
            sha, bytes.Length, "fixture", 100, "0.7.4.2", false);
        FlutterInstallerManifestV3 Sign(FlutterInstallerManifestV3 value) => value with {
            Signature = Convert.ToBase64String(rsa.SignData(Encoding.UTF8.GetBytes(value.BuildPayload()), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };
        var manifest = Sign(new(3, "flutter", "windows-x64", "inno-setup", "2026-12-09T00:00:00Z",
            new(release, null), [], "fixture", ""));
        AutoUpdateReady Ready(FlutterInstallerManifestV3 value) => new(release.Version, sha, bytes.Length, sha + ".exe",
            Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(value, new JsonSerializerOptions(JsonSerializerDefaults.Web) { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull })), now);
        AutoUpdatePreferences State(FlutterInstallerManifestV3 value) => new(LastSeenIssuedAt: value.ReadIssuedAt(), LastSeenPayloadSha256: value.PayloadSha256());
        using var signedRecord = JsonDocument.Parse(Convert.FromBase64String(Ready(manifest).ManifestBase64));
        Check(InstalledUpdateWindowsOperations.VerifySignedManifest(signedRecord.RootElement, keys, testChannel: true).Manifest.Version == release.Version,
            "helper uses the same stable fallback as S1 and Host");
        var ready = Ready(manifest);
        var state = State(manifest);
        Check(SilentUpdatePolicy.RequireReady(ready, state, "0.7.4.2", keys, now).Version == release.Version, "ready accepted");
        void Refuse(AutoUpdateReady candidate, AutoUpdatePreferences preferences, string label)
        {
            try { SilentUpdatePolicy.RequireReady(candidate, preferences, "0.7.4.2", keys, now); }
            catch (InvalidDataException) { passed++; return; }
            throw new Exception(label);
        }
        Refuse(ready, state with { Enabled = false }, "disabled");
        Check(SilentUpdatePolicy.RequireReady(ready, state with { TestChannel = true }, "0.7.4.2", keys, now).Version == release.Version, "test preference selects stable fallback");
        Refuse(ready, state with { SilentInstallFailures = [AutoUpdateStore.PackageKey(ready.Version, ready.Sha256)] }, "failed package retry");
        Refuse(ready with { PreparedAt = now.AddDays(-8) }, state, "expired");
        Refuse(ready with { PreparedAt = now.AddSeconds(1) }, state, "future ready");
        Refuse(ready, state with { ReadyGeneration = Guid.NewGuid() }, "generation");
        Refuse(ready, state with { LastSeenIssuedAt = now.AddSeconds(1) }, "newer manifest");
        Refuse(ready, state with { BlockedVersions = [release.Version] }, "local block");
        Refuse(ready with { Bytes = bytes.Length + 1 }, state, "ready length");
        foreach (var altered in new[] {
            manifest with { Channels = new(release with { Paused = true }, null) },
            manifest with { BlockedVersions = [release.Version] },
            manifest with { Channels = new(release with { RolloutPercent = 0 }, null) } })
        {
            var signed = Sign(altered);
            Refuse(Ready(signed), State(signed), "signed policy");
        }
        Refuse(Ready(manifest with { Signature = Convert.ToBase64String(new byte[256]) }), state, "bad signature");
        var wire = JsonSerializer.SerializeToElement(manifest, new JsonSerializerOptions(JsonSerializerDefaults.Web) { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull });
        Check(InstalledUpdateWindowsOperations.VerifySignedManifest(wire, keys).Bytes == bytes.Length, "helper verifies v3");
        using (var stream = new MemoryStream(bytes))
        {
            var publishers = 0;
            await SilentUpdatePolicy.VerifyPackageAsync(stream, ready, _ => { publishers++; return Task.CompletedTask; }, default);
            Check(publishers == 1, "publisher required");
        }
        foreach (var failure in new[] { "length", "sha", "publisher" })
        {
            using var stream = new MemoryStream(bytes);
            var bad = failure == "length" ? ready with { Bytes = bytes.Length + 1 } :
                failure == "sha" ? ready with { Sha256 = new string('0', 64) } : ready;
            try
            {
                await SilentUpdatePolicy.VerifyPackageAsync(stream, bad,
                    _ => throw new InvalidDataException("fake publisher"), default);
                throw new Exception("verification accepted " + failure);
            }
            catch (InvalidDataException) { passed++; }
        }
        foreach (var silent in new[] { true, false })
        foreach (var probePasses in new[] { true, false })
        {
            using var fixture = new Fixture();
            var operations = new Operations(fixture, probePasses, silent);
            var transaction = new InstalledUpdateTransaction(fixture.Installation, fixture.Root, silent: silent);
            var result = await transaction.ApplyAsync(release.Version, operations, _ => Task.CompletedTask);
            Check(result == (probePasses ? "committed" : "rolled-back"), "probe outcome");
            Check(operations.Probes == 1, "probe invoked");
            Check(operations.ClientStarts == (silent ? 0 : 1), "manual client startup retained");
            Check(operations.Restarts == (!probePasses && !silent ? 1 : 0), "rollback restart mode");
            Check(File.ReadAllText(fixture.Executable) == (probePasses ? "new" : "old"), "files restored");
            Check(operations.Restores == (probePasses ? 0 : 1), "registration restored");
        }
        var start = InstalledUpdateWindowsOperations.CreateSilentProbeStart(Path.Combine(Path.GetTempPath(), "NativeHost.exe"));
        Check(start.CreateNoWindow && !start.UseShellExecute && start.ArgumentList.SequenceEqual(["--update-probe"]), "silent start shape");
        foreach (var phase in new[] { "prepared", "moving-old", "installing", "probing", "rolling-back", "restored" })
        {
            using var fixture = new Fixture();
            var plan = new InstalledUpdatePlan(1, fixture.Installation, "0.7.4.2", Path.Combine(fixture.Root, "data"),
                1, 1, 2, 2, "installer-" + Guid.NewGuid().ToString("N") + ".exe");
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdatePlan.FileName), plan);
            InstalledUpdateFiles.Write(Path.Combine(fixture.Root, "installed-state.json"),
                new InstalledUpdateTransaction.State(1, fixture.Installation, release.Version, new string('A', 64), phase));
            try { FlutterInstalledUpdateInstallation.RequireNoPendingTransaction(fixture.Installation, readRegistration: () =>
                new(fixture.Installation, "0.7.4.4", "StarBridge.Flutter", "fixture-uninstall")); throw new Exception("pending accepted"); }
            catch (IOException) { passed++; }
        }
        if (includeStorage) using (var fixture = new Fixture())
        {
            var store = new AutoUpdateStore(Path.Combine(fixture.Root, "data"));
            store.UpdateState(previous => previous with { LastSilentUpdate = new("0.7.4.2", release.Version, now) });
            Check(store.ReadState().LastSilentUpdate == new SilentUpdateReceipt("0.7.4.2", release.Version, now), "receipt persistence");
        }
        Console.WriteLine($"SUMMARY S2SILENT passed={passed} failed=0");
    }

    private sealed class Fixture : IDisposable
    {
        private readonly string _parent = Path.Combine(Path.GetTempPath(), "sb-s2-" + Guid.NewGuid().ToString("N"));
        internal string Installation => Path.Combine(_parent, "client");
        internal string Root { get; }
        internal string Executable => Path.Combine(Installation, "starbridge_flutter.exe");
        internal Fixture()
        {
            Root = Path.Combine(_parent, InstalledUpdateFiles.Prefix + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Installation); Directory.CreateDirectory(Root);
            File.WriteAllText(Executable, "old");
        }
        public void Dispose() => Directory.Delete(_parent, true);
    }

    private sealed class Operations(Fixture fixture, bool probePasses, bool silent) : IInstalledUpdateOperations
    {
        internal int Probes, Restarts, Restores, ClientStarts;
        public void ValidateOriginal() { }
        public void CaptureRegistration(string path) => File.WriteAllText(path, "fake-registry");
        public void RestoreRegistration(string path) { if (File.ReadAllText(path) != "fake-registry") throw new Exception(); Restores++; }
        public Task WaitForOwnersAsync(CancellationToken token) => Task.CompletedTask;
        public Task InstallAsync(CancellationToken token)
        { Directory.CreateDirectory(fixture.Installation); File.WriteAllText(fixture.Executable, "new"); return Task.CompletedTask; }
        public Task<bool> ProbeAsync(string version, string nonce, CancellationToken token)
        {
            Probes++;
            return InstalledUpdateWindowsOperations.ProbeByModeAsync(silent, () => Task.FromResult(probePasses),
                () => { ClientStarts++; return Task.FromResult(probePasses); });
        }
        public Task StopCandidateAsync(CancellationToken token) => Task.CompletedTask;
        public Task RestartRestoredAsync(CancellationToken token) { Restarts++; return Task.CompletedTask; }
    }
}

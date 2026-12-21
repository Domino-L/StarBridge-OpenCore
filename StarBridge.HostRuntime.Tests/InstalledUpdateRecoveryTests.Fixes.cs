using System.Diagnostics;
using System.IO.Pipes;
using StarBridge.HostRuntime.Updates;
using StarBridge.NativeBridge;

internal static partial class InstalledUpdateRecoveryTests
{
    internal static async Task VerifyFixes()
    {
        var passed = 0;
        // Exercise the exact receipt policy used by --installed-recover, without
        // reading or mutating the test process's inherited handoff environment.
        foreach (var mode in new[] { "manual", "host", "missing-required", "partial-pipe", "partial-nonce", "malformed", "disconnected", "owners-live" }) {
            using var fixture = new Fixture("installing");
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            await fixture.Validate(candidate);
            var operations = new Operations(fixture) { BlockOwners = mode == "owners-live" };
            var transaction = new InstalledUpdateTransaction(fixture.Installation, fixture.Root);
            File.WriteAllText(Path.Combine(fixture.Root, "installed-transaction.lock"), "");
            var before = RecoverySnapshot(fixture);
            var name = "starbridge-update-handoff-" + Guid.NewGuid().ToString("N");
            var nonce = new string('A', 64); // Synthetic fixture receipt, never an account credential.
            using var server = mode == "host" ? new NamedPipeServerStream(name, PipeDirection.In, 1,
                PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly) : null;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
            async Task Receipt(CancellationToken token) {
                Require(before.SequenceEqual(RecoverySnapshot(fixture)), "files changed before receipt");
                if (mode == "disconnected") {
                    using var disconnected = new CancellationTokenSource(TimeSpan.FromMilliseconds(100));
                    await FlutterUpdateHandoff.ReportPreparedAsync(disconnected.Token, false, name, nonce);
                } else {
                    await FlutterUpdateHandoff.ReportPreparedAsync(token, mode == "missing-required",
                        mode is "host" or "partial-pipe" ? name : mode == "malformed" ? "invalid" : null,
                        mode is "host" or "partial-nonce" or "malformed" ? nonce : null);
                }
            }
            var receive = server is null ? Task.CompletedTask : ReceiveReceipt(server, timeout.Token);
            var rejected = false;
            try { Require(await transaction.RecoverAsync(operations, Receipt) == "rolled-back", "recovery did not finish"); }
            catch (Exception error) when (error is InvalidDataException or IOException or OperationCanceledException) { rejected = true; }
            await receive;
            var succeeds = mode is "manual" or "host";
            Require(rejected != succeeds, mode + " wrong handoff result");
            Require(operations.OwnerWaits == (succeeds || mode == "owners-live" ? 1 : 0), mode + " owner barrier bypassed");
            if (succeeds) {
                Require(operations.Restores == 1 && operations.Restarts == 1 &&
                    File.ReadAllText(Path.Combine(fixture.Installation, "starbridge_flutter.exe")) == "old", mode + " did not restore");
            } else {
                Require(before.SequenceEqual(RecoverySnapshot(fixture)) && operations.Restores == 0 && operations.Restarts == 0,
                    mode + " refusal changed the installation/journal");
            }
            passed++;
        }
        foreach (var phase in new[] { "moving-old", "installing", "probing", "rolling-back", "restored", "rolled-back" }) {
            using var fixture = new Fixture(phase);
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            // A completed rollback is only surfaced if the Host had initiated recovery.
            if (phase == "rolled-back") {
                InstalledUpdateFiles.Write(Path.Combine(fixture.Root, InstalledUpdateRecovery.AttemptFile),
                    new InstalledUpdateRecovery.Attempt(1, fixture.Installation, new string('A', 64), 1));
            }
            Require(InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4.0") is not null &&
                InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.5.0") is not null,
                phase + " original/target equivalent spelling excluded");
            foreach (var current in new[] { "0.7.3", "0.7.6" }) {
                var before = RecoverySnapshot(fixture);
                Require(InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, current) is null &&
                    before.SequenceEqual(RecoverySnapshot(fixture)), phase + " third version still offered recovery or discovery wrote files");
            }
            // The actual host check must reach normal checks, then the existing
            // pruning path must archive all evidence before a new preparation.
            using var process = Process.GetCurrentProcess();
            var registration = Register(fixture, "0.7.6");
            using var source = OfflineSource();
            using var installed = new FlutterInstalledUpdateInstallation(source, registration, process, fixture.Data, () => registration);
            var normal = new NormalSource();
            using var bridge = new FlutterUpdateBridgeDispatcher(normal, () => registration.Version, () => 1, installation: installed.Installation);
            await RequireNormalCheck(bridge, normal);
            var snapshot = Directory.GetFiles(fixture.Root, "*", SearchOption.AllDirectories)
                .Select(path => (Path.GetRelativePath(fixture.Root, path), File.ReadAllBytes(path))).ToArray();
            var workspace = FlutterInstalledUpdateInstallation.CreatePreparationWorkspace(fixture.Installation, () => registration);
            var archive = Directory.GetDirectories(fixture.Parent, ".starbridge-retired-update-*").Single();
            Require(!Directory.Exists(fixture.Root) && Directory.Exists(workspace) &&
                snapshot.All(item => item.Item2.SequenceEqual(File.ReadAllBytes(Path.Combine(archive, item.Item1)))),
                phase + " could not archive and prepare after third-version check");
            passed++;
        }
        foreach (var failure in new[] { "exhausted", "validation", "malformed" }) {
            using var fixture = new Fixture("probing");
            var candidate = InstalledUpdateRecovery.Find(fixture.Installation, fixture.Data, "0.7.4")!;
            if (failure == "exhausted") InstalledUpdateRecovery.Begin(candidate);
            if (failure == "malformed") File.WriteAllText(Path.Combine(fixture.Root, "installed-state.json"), "{");
            using var process = Process.GetCurrentProcess();
            var registration = Register(fixture, "0.7.4");
            using var source = OfflineSource();
            using var installed = new FlutterInstalledUpdateInstallation(source, registration, process, fixture.Data, () => registration);
            var normal = new NormalSource();
            using var bridge = new FlutterUpdateBridgeDispatcher(normal, () => registration.Version, () => 1, installation: installed.Installation);
            var before = RecoverySnapshot(fixture);
            if (failure == "validation") {
                var reply = (await bridge.DispatchAsync(CheckRequest())).Response;
                Require(reply.Payload.GetProperty("state").GetString() == "recovery-required" && normal.Calls == 0,
                    "valid candidate did not take priority");
                // Fake client/host paths fail the real ownership validation, before
                // registry or binary access; the injected registration is in memory.
                var prepare = BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.PrepareRequestName, Guid.NewGuid().ToString("N"), 1,
                    new { schemaVersion = 1, version = "0.7.4" });
                Require((await bridge.DispatchAsync(prepare)).Response.Status == "error", "fake owners accepted");
            }
            await RequireNormalCheck(bridge, normal);
            await RequireNormalCheck(bridge, normal);
            Require(before.SequenceEqual(RecoverySnapshot(fixture)), failure + " fallback modified recovery evidence");
            passed++;
        }
        Console.WriteLine($"SUMMARY S1RECOVERYFIXES passed={passed} failed=0");
    }

    private static string[] RecoverySnapshot(Fixture fixture) => Directory.GetFiles(fixture.Parent, "*", SearchOption.AllDirectories)
        .Where(path => Path.GetFileName(path) != "installed-transaction.lock" &&
            !path.EndsWith(".starbridge-update.lock", StringComparison.Ordinal)).Order()
        .Select(path => Path.GetRelativePath(fixture.Parent, path) + ":" +
            Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(path)))).ToArray();

    private static InstalledUpdateRegistration Register(Fixture fixture, string version) =>
        new(fixture.Installation, version, "StarBridge.Flutter", "\"" + Path.Combine(fixture.Installation, "unins000.exe") + "\"");
    private static FlutterInstallerUpdateSource OfflineSource() => new(new Uri("https://offline.invalid/v1"),
        [new("jp", "https://offline.invalid/v2")], "windows-x64", "0.7.4", new Dictionary<string, string>(),
        new Handler((_, _) => Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.NotFound))), diagnostic: _ => { });
    private static BridgeEnvelope CheckRequest() => BridgeEnvelope.Request(FlutterUpdateBridgeDispatcher.RequestName,
        Guid.NewGuid().ToString("N"), 1, new { schemaVersion = 1 });
    private static async Task RequireNormalCheck(FlutterUpdateBridgeDispatcher bridge, NormalSource normal)
    {
        var before = normal.Calls;
        var response = (await bridge.DispatchAsync(CheckRequest())).Response;
        Require(response.Status == "ok" && response.Payload.GetProperty("state").GetString() == "available" &&
            normal.Calls == before + 1, "recovery failure/supersession hid normal update checks");
    }
    private static async Task ReceiveReceipt(NamedPipeServerStream server, CancellationToken token)
    {
        await server.WaitForConnectionAsync(token);
        using var body = new MemoryStream();
        await server.CopyToAsync(body, token);
        using var json = System.Text.Json.JsonDocument.Parse(body.ToArray());
        Require(json.RootElement.GetProperty("SchemaVersion").GetInt32() == 1 &&
            json.RootElement.GetProperty("HelperPid").GetInt32() == Environment.ProcessId, "Host receipt missing");
    }
    private sealed class NormalSource : IApplicationUpdateSource
    {
        internal int Calls;
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellation = default) {
            cancellation.ThrowIfCancellationRequested(); Calls++;
            return Task.FromResult(new ApplicationUpdateCheck("available", "0.7.7", "fixture release"));
        }
        public void Dispose() { }
    }
}

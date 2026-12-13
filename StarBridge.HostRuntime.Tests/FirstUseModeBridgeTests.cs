using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

internal static partial class FirstUseModeTests
{
    internal static async Task RunModeBridge()
    {
        await Case("mode bridge observes ordinary readiness without credentials or retirement", ModeBridgeRead);
        await Case("mode bridge rejects the retired manual offline request", ModeBridgeOffline);
        await Case("mode bridge borrowed disposal cannot close account or device ownership", ModeBridgeDispose);
        await Case("real connection orders mixed owner events without changing generation or account identity", ModeConnectionSequence);
        await Case("device payload serialization cannot relabel a callback after mode closure", ModeDeviceEpochChange);
    }

    private static BridgeEnvelope ModeRequest(FirstUseModeRuntime mode, string name, object payload) =>
        BridgeEnvelope.Request(name, Op(), mode.ControlGeneration, payload);
    private static BridgeEnvelope OfflineRequest(FirstUseModeRuntime mode, long revision = 0) =>
        ModeRequest(mode, FirstUseModeBridgeDispatcher.OfflineRequest, new { schemaVersion = 1, revision });
    private static async Task ModeBridgeRead()
    {
        using var f = new LocalAccountStopTests.Fixture(sampling: true); var mode = await RootMode(f);
        await using var native = new NativeAccountRuntimeBinding(f.Runtime);
        using var bridge = native.CreateModeDispatcher()!;
        var batch = await bridge.DispatchAsync(ModeRequest(mode, FirstUseModeBridgeDispatcher.ReadRequest, new { schemaVersion = 1 }));
        var body = batch.Response.Payload;
        Require(batch.Response.Status == "ok" && body.EnumerateObject().Count() == 6 &&
            body.GetProperty("state").GetString() == "online" && !body.GetProperty("canEnterOffline").GetBoolean() &&
            body.GetProperty("activeMode").GetString() == "online" && !body.GetProperty("publicationSuspended").GetBoolean(),
            "Fixed mode projection reports the real original owner");
        Require(batch.Response.AccountContext is null && batch.Events.Count == 0 &&
            f.Vault.Loads == 0 && f.Vault.Deletions == 0 && new FirstUseModeStore(f.Root).Read().Revision == 0,
            "Read never authenticates, reads credentials or writes a choice");
    }

    private static async Task ModeBridgeOffline()
    {
        using var f = new LocalAccountStopTests.Fixture(sampling: true);
        var mode = await RootMode(f);
        await using var native = new NativeAccountRuntimeBinding(f.Runtime);
        using var bridge = native.CreateModeDispatcher()!;
        var request = OfflineRequest(mode);
        var rejected = await bridge.DispatchAsync(request);
        Require(!FirstUseModeBridgeDispatcher.Handles(request.Name) &&
            rejected.Response.Error?.Code == "firstUse.invalid_request" &&
            mode.Current.State == "online" && new FirstUseModeStore(f.Root).Read().Revision == 0,
            "Manual offline cannot retire the account or persist intent");
    }
    private static async Task ModeBridgeDispose()
    {
        using var f = new LocalAccountStopTests.Fixture(sampling: true); var mode = await RootMode(f);
        await using var native = new NativeAccountRuntimeBinding(f.Runtime);
        var bridge = native.CreateModeDispatcher()!; bridge.Dispose();
        Require((await bridge.DispatchAsync(OfflineRequest(mode))).Response.Error?.Code == "firstUse.context_changed" &&
            mode.Current.State == "online" && native.Generation == f.Host.Generation && f.Vault.Deletions == 0,
            "Borrowed dispatcher disposal only revokes that route");
    }

    private static async Task ModeDeviceEpochChange()
    {
        using var f = new LocalAccountStopTests.Fixture(sampling: true); var mode = await RootMode(f);
        await using var native = new NativeAccountRuntimeBinding(f.Runtime);
        var generation = native.Generation;
        var payload = new ModeClosingPayload(mode.Close);
        try
        {
            native.DeviceUpdateProgress(generation, payload);
            throw new InvalidOperationException("Closed mode callback escaped serialization.");
        }
        catch (OperationCanceledException) { }
        Require(payload.Reads == 1 && mode.ControlGeneration == -1 && f.Vault.Deletions == 0,
            "Actual mode closure during payload serialization rejects, never retags or signs out");
    }

    private sealed class ModeClosingPayload(Action close)
    {
        [System.Text.Json.Serialization.JsonIgnore] public int Reads { get; private set; }
        public int SchemaVersion { get { Reads++; close(); return 1; } }
    }

    private sealed class ModeProbe : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default) =>
            throw new InvalidOperationException("Mode control incorrectly reached an unrelated route.");
        public void Dispose() { }
    }

    private static async Task ModeConnectionSequence()
    {
        var pair = InMemoryBridgeConnection.CreatePair();
        using var dispatcher = new ModeEventProbe();
        using var lifetime = new CancellationTokenSource(FirstUseTestWait.Bound);
        var server = NativeHostPipeServer.ServeConnectionAsync(pair.Right, dispatcher, lifetime.Token);
        try
        {
            await pair.Left.SendAsync(BridgeEnvelope.Request("synthetic.sequence", Op(), 7), lifetime.Token);
            var messages = new List<BridgeEnvelope>();
            await foreach (var envelope in pair.Left.ReadAllAsync(lifetime.Token))
            {
                messages.Add(envelope);
                if (messages.Count == 4) break;
            }
            Require(messages[0].MessageType == BridgeMessageTypes.Response &&
                messages.Skip(1).Select(item => item.Sequence).SequenceEqual(new long?[] { 1, 2, 3 }),
                "One actual connection sequences response-batch events, not independent owner counters");
            Require(messages[1].SessionGeneration == 7 && messages[2].SessionGeneration == 7 &&
                messages[3].SessionGeneration == 3 && messages[3].AccountContext == ModeEventProbe.OldAccount,
                "Transport sequencing cannot relabel a stale account event as current device authority");
        }
        finally
        {
            lifetime.Cancel(); await pair.Left.DisposeAsync();
            try { await server; } catch (OperationCanceledException) { }
            await pair.Right.DisposeAsync();
        }
    }

    private sealed class ModeEventProbe : IBridgeRequestDispatcher
    {
        internal static readonly BridgeAccountContext OldAccount = new("synthetic", "synthetic", "synthetic-old");
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken token = default) =>
            ValueTask.FromResult(new BridgeDispatchBatch(BridgeEnvelope.Response(request), [
                BridgeEnvelope.Event("synthetic.account", 7, 900),
                BridgeEnvelope.Event("synthetic.device", 7, 0),
                BridgeEnvelope.Event("synthetic.stale", 3, 1) with { AccountContext = OldAccount }
            ]));
        public void Dispose() { }
    }
}

using System.Net;
using StarBridge.HostRuntime.Images;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.NativeBridge;

internal static class PublicR4Tests
{
    private const string Ship = "https://img.flowcld.com/fixture.png";

    internal static async Task Images()
    {
        var online = true;
        var offline = false;
        long generation = 3;
        var observed = 0;
        var network = new DeviceNetworkAdmission(() => online);
        using var dispatcher = new PublicImageBridgeDispatcher(network, () => generation, () => offline,
            new Handler((_, _) =>
            {
                observed++;
                var content = new ByteArrayContent(new byte[262145]);
                content.Headers.ContentType = new("image/png");
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = content });
            }));
        async Task<BridgeEnvelope> Open(string source) => (await dispatcher.DispatchAsync(Request(
            PublicImageBridgeDispatcher.Open, generation, new
            {
                schemaVersion = 1, source, maxBytes = 400000, followRedirects = true
            }))).Response!;
        var image = await Open(Ship);
        Check(image.Status == "ok" && observed == 1, "signed-out public download");
        var transfer = image.Payload.GetProperty("transfer").GetString();
        var tail = (await dispatcher.DispatchAsync(Request(PublicImageBridgeDispatcher.Read, generation,
            new { schemaVersion = 1, transfer, offset = 262144 }))).Response!;
        Check(tail.Status == "ok" && tail.Payload.GetProperty("chunk").GetString() == "AA==", "bounded chunks");
        generation++;
        Check((await Open(Ship)).Status == "ok" && observed == 1, "public cache survives account generation changes");
        foreach (var url in new[] {
            "https://fixture.invalid/private.png", "https://api.flowcld.com/fixture.png",
            Ship + "?signature=fixture", Ship + "#fixture", "https://robertsspaceindustries.com/account/avatar.png" })
            Check((await Open(url)).Status == "error" && observed == 1, "unapproved source must never reach transport");
        online = false;
        await network.PauseAsync();
        Check((await Open(Ship)).Status == "error", "switching blocks cached opens");
        offline = true;
        Check((await Open(Ship)).Status == "ok" && observed == 1, "stable offline can use cached public image");
        Check((await Open("https://img.flowcld.com/missing.png")).Status == "error" && observed == 1, "offline cache miss stays local");
    }

    internal static async Task Retirement()
    {
        var allowed = true;
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var network = new DeviceNetworkAdmission(() => allowed);
        using var dispatcher = new PublicImageBridgeDispatcher(network, () => 3, () => false,
            new Handler(async (_, token) =>
            {
                using var registration = token.Register(() => cancelled.TrySetResult());
                entered.SetResult();
                await release.Task;
                token.ThrowIfCancellationRequested();
                return new(HttpStatusCode.OK);
            }));
        var request = Request(PublicImageBridgeDispatcher.Open, 3,
            new { schemaVersion = 1, source = Ship, maxBytes = 400000, followRedirects = false });
        var pending = dispatcher.DispatchAsync(request).AsTask();
        await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        allowed = false;
        var drain = network.PauseAsync();
        await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Check(!drain.IsCompleted, "gate must join the physical transfer");
        Check((await dispatcher.DispatchAsync(request)).Response?.Status == "error", "new work during transition is blocked");
        release.SetResult();
        await drain.WaitAsync(TimeSpan.FromSeconds(5));
        Check((await pending).Response?.Status == "cancelled", "retired download cannot publish bytes");
    }

    private static BridgeEnvelope Request(string name, long generation, object payload) =>
        BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), generation, payload);

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Check(request.Headers.Authorization is null && !request.Headers.Contains("Cookie"), "public HTTP carries no account headers");
            return send(request, cancellationToken);
        }
    }
}

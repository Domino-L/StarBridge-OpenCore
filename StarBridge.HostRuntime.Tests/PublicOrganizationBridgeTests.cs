using System.Net;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

internal static class PublicOrganizationBridgeTests
{
    internal static async Task Run()
    {
        var allowed = true;
        var handler = new Capture();
        using var dispatcher = new PublicOrganizationBridgeDispatcher(new Uri("https://scm.invalid/"),
            new DeviceNetworkAdmission(() => allowed), () => 17, handler);
        BridgeEnvelope Request(string sid) => BridgeEnvelope.Request(PublicOrganizationBridgeDispatcher.Capability,
            Guid.NewGuid().ToString("N"), 17, new { schemaVersion = 1, sid });
        var publicProfile = (await dispatcher.DispatchAsync(Request("ASTER"))).Response;
        Require(publicProfile.Status == "ok" && publicProfile.AccountContext is null &&
            publicProfile.Payload.GetProperty("profile").GetProperty("memberCount").GetInt32() == 3 &&
            handler.Anonymous && handler.Count == 1, "Public organization is fetched anonymously by exact SID");

        var invalid = await dispatcher.DispatchAsync(Request("ASTER/other"));
        Require(invalid.Response.Error?.Code == "officialFleet.invalid_request" && handler.Count == 1,
            "Invalid identifiers cannot change host or path");
        allowed = false;
        var blocked = await dispatcher.DispatchAsync(Request("ASTER"));
        Require(blocked.Response.Error?.Code == "officialFleet.offline" && handler.Count == 1,
            "Offline admission prevents public organization HTTP");
        Console.WriteLine("PASS anonymous public organization profile boundary");
    }

    private static void Require(bool condition, string label)
    {
        if (!condition) throw new InvalidOperationException(label);
    }

    private sealed class Capture : HttpMessageHandler
    {
        internal int Count;
        internal bool Anonymous;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Count++;
            Anonymous = request.Headers.Authorization is null && !request.Headers.Contains("Cookie");
            Require(request.RequestUri?.PathAndQuery == "/app-api/member/organization/get?sid=ASTER",
                "Fixed public endpoint and exact SID query");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("""{"code":0,"data":{"id":101,"sid":"ASTER","membersCount":3}}""")
            });
        }
    }
}
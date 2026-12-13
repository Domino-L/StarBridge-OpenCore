using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

internal static partial class FirstUseBusinessOwnerTests
{
    internal static async Task ActivitiesInstalled()
    {
        const string root = "/app-api/starbridge/v1/activities";
        const string fleetId = "999900001";
        const string operationId = "installed-activity-create";
        var calls = new List<string>();
        var writes = 0;
        using var f = new Fixture();
        using var wire = new OrganizationActivitiesBridgeTests.NativeActivityWire(async (request, token) =>
        {
            OrganizationActivitiesBridgeTests.CheckNativeActivityRequest(request);
            var route = request.RequestUri!.AbsolutePath;
            calls.Add(route);
            if (route == root + "/read")
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = JsonContent.Create(OrganizationActivitiesBridgeTests.NativeActivityReadBody())
                };
            Check(route == root + "/polls/create", "installed activity route");
            using var document = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var payload = document.RootElement;
            Check(payload.GetProperty("operationId").ValueEquals(operationId), "installed activity keeps the operation ID");
            if (++writes == 1) throw new HttpRequestException("Synthetic lost response");
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new { schemaVersion = 1, operationId, scope = payload.GetProperty("scope").Clone(),
                    pollId = "00000000-0000-0000-0000-000000000001", pollRevision = 1, status = "OPEN" })
            };
        });
        using var communities = new CommunityClient(new Uri("https://relay.example.invalid/"), wire)
        {
            ActivityResourceBaseUri = new Uri("https://hong-kong.example.invalid/")
        };
        f.Original.Communities = communities;
        f.Original.Clock.AllowTimers = true;
        await f.Start();
        await using var native = new NativeAccountRuntimeBinding(f.Original.Local.Runtime);
        var (prepared, callbacks, sources) = await AdmissionPreparation(f, native);
        var install = prepared.StageInstallation(callbacks, sources)!;
        Check(install.Configure(_ => { }) && install.TryActivate(), "first-use activities installation activates");
        Check(native.InstallBusiness(install) is { IsCurrent: true }, "native binding owns the installed activities lane");
        using var lifecycle = new HostBridgeDispatcher("activities-fixture", () => native.Generation,
            additionalCapabilities: () => native.Read(owner => owner.AdditionalHostCapabilities, (IReadOnlyList<string>)[]));
        var hello = (await lifecycle.DispatchAsync(BridgeEnvelope.Request("host.hello", Id(), native.Generation,
            new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
        Check(hello.Status == BridgeResponseStatuses.Ok, "installed activities handshake succeeds");
        var advertised = hello.Payload.GetProperty("hostCapabilities").EnumerateArray()
            .Select(capability => capability.GetString()).ToHashSet();
        Check(advertised.Contains(ActivityBridgeRequestNames.ActivityEventsCapability) &&
            advertised.Contains(ActivityBridgeRequestNames.ReadOrganizationActivities) &&
            advertised.Contains(ActivityBridgeRequestNames.CreateActivityPoll) &&
            advertised.Contains(ActivityBridgeRequestNames.SaveCommunityActivityPermissions),
            "hello publishes installed activity capabilities");
        var context = f.Original.Host!.GameplayTimeContext;
        async Task<BridgeEnvelope> Send(string name, object payload) =>
            (await native.DispatchAsync(BridgeEnvelope.Request(name, Id(), native.Generation, payload, context))).Response;

        var registration = await Send("organizationActivities.setScope",
            new { schemaVersion = 1, scopeType = "OFFICIAL_FLEET", scopeId = fleetId });
        Check(registration.Status == BridgeResponseStatuses.Ok, "installed lane accepts activity scope");
        var scopeRef = registration.Payload.GetProperty("scopeRef").GetString();
        var projection = await Send("organizationActivities.read", new { schemaVersion = 1, scopeRef });
        Check(projection.Status == BridgeResponseStatuses.Ok, "installed lane reads the Hong Kong projection");
        var create = await Send("organizationActivities.createPoll", new
        {
            schemaVersion = 1, scopeRef, operationId, command = new { kind = "STANDARD", title = "Fixture poll",
                closesAt = "2030-01-01T00:30:00Z", options = new[] { new { label = "A" }, new { label = "B" } } }
        });
        var refreshError = create.Payload.TryGetProperty("refreshError", out var refresh) ? refresh.GetString() : null;
        Check(create.Status == BridgeResponseStatuses.Ok &&
            create.Payload.TryGetProperty("activities", out var activities) && activities.ValueKind == JsonValueKind.Object,
            "installed write returns the confirmed projection (" + (create.Error?.Code ?? refreshError) +
            ", routes=" + string.Join(", ", calls) + ")");
        Check(calls.SequenceEqual([root + "/read", root + "/polls/create", root + "/polls/create", root + "/read"]),
            "installed lane replays the same operation once, then reads back");
        Check(await Finish(install.RetireAsync()), "installed activities retire with their owner");
    }
}

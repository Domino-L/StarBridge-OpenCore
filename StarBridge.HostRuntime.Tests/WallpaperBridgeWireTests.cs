using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Wallpapers;
using StarBridge.NativeBridge;

internal static partial class WallpaperDownloadTests
{
    private static async Task ManifestSubscribersAreIsolated()
    {
        using var fixture = new Fixture();
        var failures = 0;
        await using var service = fixture.Service(log: (_, reason, _) =>
        {
            if (reason == "manifest_subscriber_failed") failures++;
        });
        var delivered = 0;
        service.ManifestChanged += () => throw new InvalidOperationException("fixture subscriber");
        service.ManifestChanged += () => delivered++;
        service.ManifestChanged += () => throw new IOException("fixture subscriber");
        service.ManifestChanged += () => delivered++;
        Check(service.Accept(fixture.Signed(1, Pack("p1", Image("w54")))), "first notification completes");
        Equal(2, delivered, "later subscribers survive throwing subscribers");
        Equal(2, failures, "each failing subscriber is logged");
        Check(service.Accept(fixture.Signed(2, Pack("p1", Image("w54")))), "next refresh still completes");
        Equal(4, delivered, "subsequent notifications still arrive");
        Equal(4, failures, "subsequent failures are logged");
    }

    private static readonly string[] NullResultFixture =
        ["StarBridge.Flutter", "test", "features", "personal_profile", "fixtures", "wallpapers", "bridge-manifest-without-result.json"];
    private static readonly string[] UnconfiguredFixture =
        ["StarBridge.Flutter", "test", "features", "personal_profile", "fixtures", "wallpapers", "bridge-manifest-unconfigured.json"];

    private static async Task ManifestRefreshPublishesThroughComposite()
    {
        using var fixture = new Fixture();
        var pack = Pack("p1", Image("w54"));
        var initial = fixture.Signed(1, pack);
        var refreshed = fixture.Signed(2, pack with { Withdrawn = true });
        var served = initial;
        using var http = new HttpClient(new Handler((request, _) => Task.FromResult(
            Path.GetFileName(request.RequestUri!.AbsolutePath) switch
            {
                "manifest.json" => Bytes(served.Manifest),
                "manifest.json.sig" => Bytes(served.Signature),
                _ => throw new InvalidOperationException("Unexpected wallpaper request")
            })));
        await using var service = fixture.Service(http);
        service.SetSettings(new("jp", false));
        var generation = 6L;
        using var bridge = new WallpaperBridge(service, () => generation,
            () => (new BridgeAccountContext("test", "test", "fixture"), generation), IgnoreImages);
        using var dispatcher = new CompositeBridgeDispatcher(
            new UnusedDispatcher(), new UnusedDispatcher(), new UnusedDispatcher(), wallpapers: bridge);
        var events = new List<BridgeEnvelope>();
        dispatcher.EventReady += events.Add;

        await service.RefreshAsync(CancellationToken.None);
        Equal(1, events.Count, "first verified manifest publishes once");

        generation++;
        served = refreshed;
        await service.RefreshAsync(CancellationToken.None);
        Equal(2, events.Count, "a new manifest version publishes once");
        var changed = events[1];
        BridgeEnvelopeValidator.ValidateWireShape(changed);
        Equal(BridgeMessageTypes.Event, changed.MessageType, "manifest invalidation is an event");
        Equal("wallpapers.manifestChanged", changed.Name, "manifest invalidation name");
        Equal(generation, changed.SessionGeneration, "manifest invalidation uses the current generation");
        Check(changed.AccountContext is null, "manifest invalidation carries no account context");
        Equal(1, changed.Payload.GetProperty("schemaVersion").GetInt32(), "manifest invalidation schema");

        var manifest = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("wallpapers.manifest",
            "fixture", generation, new { schemaVersion = 1 }))).Response.Payload.GetProperty("result");
        Equal(2L, manifest.GetProperty("manifestVersion").GetInt64(), "the new manifest is readable");
        Check(manifest.GetProperty("packs")[0].GetProperty("withdrawn").GetBoolean(), "withdrawal is visible");

        await service.RefreshAsync(CancellationToken.None);
        Equal(2, events.Count, "the same manifest version does not publish");
    }

    private sealed class UnusedDispatcher : IBridgeRequestDispatcher
    {
        public event Action<BridgeEnvelope>? EventReady { add { } remove { } }
        public ValueTask<BridgeDispatchBatch> DispatchAsync(BridgeEnvelope request, CancellationToken cancellationToken = default) =>
            throw new InvalidOperationException($"Unexpected request: {request.Name}");
        public void Dispose() { }
    }

    // Bridge payloads omit null values: with no verified manifest, the
    // manifest reply has no `result` key at all. Flutter reads this exact
    // payload from the shared fixture (user 11-23: the decoration panel
    // failed on it and blanked).
    internal static async Task NullResultIsOmittedOnTheWire()
    {
        using var fixture = new Fixture();
        // A build with download sites that has no verified manifest yet: unchanged wire.
        await using var service = fixture.Service(remoteConfigured: true);
        var bridge = new WallpaperBridge(service, () => 1, () => (null, 1), IgnoreImages);
        var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("wallpapers.manifest", "fixture", 1,
            new { schemaVersion = 1 }))).Response;
        Equal("ok", response.Status, "manifest without a verified manifest still answers ok");
        Check(!response.Payload.TryGetProperty("result", out _), "a null result is omitted on the wire");
        Check(!response.Payload.TryGetProperty("remoteConfigured", out _), "a configured build adds nothing");
        var wire = JsonSerializer.Serialize(response.Payload, BridgeProtocol.JsonOptions);
        var shared = File.ReadAllText(Path.Combine([HostTestSource.Root, .. NullResultFixture])).Trim();
        Equal(shared, wire, "the Flutter fixture is the Host wire payload");
    }

    // A preview build ships placeholder download sites (user 11-24, build112): the
    // manifest reply says so, and Flutter shows "packs come with the full release"
    // instead of a retry that can never help.
    internal static async Task UnconfiguredSitesAreSaidOnTheWire()
    {
        using var fixture = new Fixture();
        await using var service = fixture.Service();
        var bridge = new WallpaperBridge(service, () => 1, () => (null, 1), IgnoreImages);
        var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("wallpapers.manifest", "fixture", 1,
            new { schemaVersion = 1 }))).Response;
        Equal("ok", response.Status, "an unconfigured build still answers ok");
        Check(!response.Payload.TryGetProperty("result", out _), "no manifest result");
        Check(response.Payload.TryGetProperty("remoteConfigured", out var configured) &&
            configured.ValueKind == JsonValueKind.False, "remoteConfigured is false");
        var wire = JsonSerializer.Serialize(response.Payload, BridgeProtocol.JsonOptions);
        var shared = File.ReadAllText(Path.Combine([HostTestSource.Root, .. UnconfiguredFixture])).Trim();
        Equal(shared, wire, "the Flutter fixture is the Host wire payload");
    }

    // Only Hong Kong ships new downloads (11-28): settings say which lines exist,
    // so the Japan choice can be greyed out instead of failing.
    internal static async Task SettingsListConfiguredLines()
    {
        using var fixture = new Fixture();
        using var http = new HttpClient(new Handler((_, _) =>
            Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.ServiceUnavailable))));
        await using (var service = fixture.Service(http, remoteConfigured: true))
        {
            var bridge = new WallpaperBridge(service, () => 1, () => (null, 1), IgnoreImages);
            var response = (await bridge.DispatchAsync(BridgeEnvelope.Request("wallpapers.readSettings", "fixture", 1,
                new { schemaVersion = 1 }))).Response;
            Equal("ok", response.Status, "settings answer ok");
            var result = response.Payload.GetProperty("result");
            Equal("auto", result.GetProperty("line").GetString(), "saved line");
            Check(result.GetProperty("autoDownloadUnlocked").GetBoolean(), "saved auto download");
            Equal("hk,jp", string.Join(",", result.GetProperty("lines").EnumerateArray().Select(line => line.GetString())),
                "configured lines");
        }
        await using var unconfigured = fixture.Service();
        var none = (await new WallpaperBridge(unconfigured, () => 1, () => (null, 1), IgnoreImages)
            .DispatchAsync(BridgeEnvelope.Request("wallpapers.readSettings", "fixture", 1, new { schemaVersion = 1 }))).Response;
        Equal(0, none.Payload.GetProperty("result").GetProperty("lines").GetArrayLength(), "no sites, no lines");
    }
}

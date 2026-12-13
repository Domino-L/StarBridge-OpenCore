using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Onboarding;
using StarBridge.NativeBridge;

/// <summary>D415: the points shop's last tab, per profile, in its own file.</summary>
internal static class PointsShopTabStoreTests
{
    internal static readonly (string Name, Func<Task> Run)[] Cases =
    [
        ("D415 points shop tab: round trip per profile, isolation, null clears", RoundTrip),
        ("D415 points shop tab: invalid values, unknown keys, corrupt and oversized files", Rejections),
        ("D415 points shop tab: rollback safety, guide file byte-identical, own folder only", RollbackSafety),
        ("D415 points shop tab: capability follows guide availability", Capability),
    ];

    internal static async Task RunAll() { foreach (var (_, run) in Cases) await run(); }

    private sealed class Rig : IDisposable
    {
        internal readonly string Root;
        internal FirstUseModeRuntime.GuideScope? Scope;
        internal readonly PointsShopTabBridgeDispatcher Bridge;
        internal Rig()
        {
            var source = Environment.GetEnvironmentVariable("STARBRIDGE_HOST_TEST_SOURCE_ROOT");
            Root = source is null
                ? Path.Combine(Path.GetTempPath(), "starbridge-shop-tab-tests", Guid.NewGuid().ToString("N"))
                : Path.Combine(source, ".codex-build", "shop-tab-tests", Guid.NewGuid().ToString("N"));
            Bridge = new PointsShopTabBridgeDispatcher(Root, () => Scope, () => 1);
        }
        internal async Task<BridgeEnvelope> Send(string name, string payload) =>
            (await Bridge.DispatchAsync(BridgeEnvelope.Request(name, Guid.NewGuid().ToString("N"), 1,
                JsonSerializer.Deserialize<JsonElement>(payload)))).Response;
        internal async Task<JsonElement> Read()
        {
            var r = await Send(PointsShopTabBridgeDispatcher.ReadRequest, "{}");
            Check(r.Status == "ok", "read ok: " + r.Error?.Code);
            return r.Payload;
        }
        internal async Task<JsonElement> Write(string? tab)
        {
            var r = await Send(PointsShopTabBridgeDispatcher.WriteRequest, JsonSerializer.Serialize(new { tab }));
            Check(r.Status == "ok", "write ok: " + r.Error?.Code);
            return r.Payload;
        }
        public void Dispose()
        {
            Bridge.Dispose();
            try { if (Directory.Exists(Root)) Directory.Delete(Root, true); } catch (IOException) { }
        }
    }

    private static void Check(bool ok, string label) { if (!ok) throw new Exception("FAIL " + label); }
    private static string? Tab(JsonElement payload) => payload.GetProperty("tab").ValueKind == JsonValueKind.Null ? null : payload.GetProperty("tab").GetString();

    private static async Task RoundTrip()
    {
        using var rig = new Rig();
        Check((await rig.Read()).GetRawText() == "{\"schemaVersion\":1,\"available\":false,\"tab\":null}", "no profile read unavailable");
        Check((await rig.Write("visor")).GetRawText() == "{\"schemaVersion\":1,\"available\":false,\"tab\":null}" && !Directory.Exists(rig.Root),
            "no profile write is unavailable and never writes");
        rig.Scope = new("profile-a", 1, 1);
        Check((await rig.Read()).GetRawText() == "{\"schemaVersion\":1,\"available\":true,\"tab\":null}", "fresh profile reads null");
        foreach (var tab in PointsShopTabStore.Tabs)
        {
            Check(Tab(await rig.Write(tab)) == tab, "write echoes " + tab);
            Check(Tab(await rig.Read()) == tab, "read returns " + tab);
        }
        await rig.Write("discount");
        rig.Scope = new("profile-b", 2, 2);
        Check(Tab(await rig.Read()) is null, "second profile starts empty");
        await rig.Write("slot");
        rig.Scope = new("profile-a", 3, 3);
        Check(Tab(await rig.Read()) == "discount", "first profile keeps its own tab");
        // A restart is a new dispatcher over the same root.
        using (var restarted = new PointsShopTabBridgeDispatcher(rig.Root, () => new("profile-b", 4, 4), () => 1))
        {
            var r = (await restarted.DispatchAsync(BridgeEnvelope.Request(PointsShopTabBridgeDispatcher.ReadRequest, "restart", 1, new { }))).Response;
            Check(r.Status == "ok" && Tab(r.Payload) == "slot", "tab survives restart");
        }
        Check((await rig.Write(null)).GetRawText() == "{\"schemaVersion\":1,\"available\":true,\"tab\":null}", "null write clears");
        Check(Tab(await rig.Read()) is null, "null persists");
        var path = new PointsShopTabStore(rig.Root).TabPath("profile-a");
        Check(File.ReadAllText(path) == "{\"schemaVersion\":1,\"tab\":null}", "file content after clear");
        await rig.Write("mine");
        Check(File.ReadAllText(path) == "{\"schemaVersion\":1,\"tab\":\"mine\"}", "file content shape");
        Check(!Directory.EnumerateFiles(Path.GetDirectoryName(path)!, "*.tmp").Any(), "no temporaries left");
        var stale = (await rig.Bridge.DispatchAsync(BridgeEnvelope.Request(PointsShopTabBridgeDispatcher.ReadRequest, "stale", 0, new { }))).Response;
        Check(stale.Error?.Code == "points.shopTab.context_changed", "stale generation rejected");
    }

    private static async Task Rejections()
    {
        using var rig = new Rig();
        rig.Scope = new("profile-a", 1, 1);
        Check((await rig.Send(PointsShopTabBridgeDispatcher.WriteRequest, "{\"tab\":\"bogus\"}")).Error?.Code == "points.shopTab.invalid_request" &&
            !Directory.Exists(rig.Root), "first invalid write creates nothing");
        await rig.Write("visor");
        var path = new PointsShopTabStore(rig.Root).TabPath("profile-a");
        foreach (var payload in new[] {
            "{\"tab\":\"bogus\"}", "{\"tab\":\"Mine\"}", "{\"tab\":\"\"}", "{\"tab\":1}", "{\"tab\":true}", "{\"tab\":[]}",
            "{}", "{\"tab\":\"mine\",\"extra\":1}", "{\"other\":\"mine\"}", "{\"tab\":\"mine\",\"tab\":\"slot\"}", "[]", "null" })
        {
            var before = File.ReadAllBytes(path);
            var r = await rig.Send(PointsShopTabBridgeDispatcher.WriteRequest, payload);
            Check(r.Error?.Code == "points.shopTab.invalid_request" && before.SequenceEqual(File.ReadAllBytes(path)), "invalid write rejected: " + payload);
        }
        Check((await rig.Send(PointsShopTabBridgeDispatcher.ReadRequest, "{\"tab\":\"mine\"}")).Error?.Code == "points.shopTab.invalid_request", "read requires empty object");
        Check(Tab(await rig.Read()) == "visor", "rejections keep stored tab");
        foreach (var corrupt in new[] {
            "broken", "", "{}", "[]", "{\"schemaVersion\":1}", "{\"schemaVersion\":2,\"tab\":\"mine\"}", "{\"schemaVersion\":\"1\",\"tab\":\"mine\"}",
            "{\"schemaVersion\":1,\"tab\":\"bogus\"}", "{\"schemaVersion\":1,\"tab\":5}",
            "{\"schemaVersion\":1,\"tab\":\"mine\",\"tab\":\"slot\"}",
            "{\"schemaVersion\":1,\"tab\":\"mine\",\"pad\":\"" + new string('x', 1024) + "\"}" })
        {
            File.WriteAllText(path, corrupt);
            Check(Tab(await rig.Read()) is null, "corrupt or oversized reads null: " + (corrupt.Length > 40 ? corrupt[..40] + "..." : corrupt));
        }
        File.WriteAllText(path, "{\"schemaVersion\":1,\"tab\":\"celebration\",\"addedLater\":{\"x\":1}}");
        Check(Tab(await rig.Read()) == "celebration", "unknown fields ignored on read");
        File.WriteAllText(path, "broken");
        Check(Tab(await rig.Write("small")) == "small" && Tab(await rig.Read()) == "small", "write replaces corrupt file");
    }

    private static async Task RollbackSafety()
    {
        using var rig = new Rig();
        rig.Scope = new("profile-a", 1, 1);
        var guide = new GuideStateStore(rig.Root);
        var ops = JsonSerializer.Deserialize<JsonElement[]>("[{\"op\":\"markEligible\"},{\"op\":\"markSeen\",\"id\":\"tip.shop\"},{\"op\":\"markDone\",\"id\":\"hangar\"},{\"op\":\"setChecklist\",\"collapsed\":true}]")!;
        guide.Update("profile-a", ops, () => true);
        var guidePath = guide.StatePath("profile-a");
        var before = File.ReadAllBytes(guidePath);
        var stamp = File.GetLastWriteTimeUtc(guidePath);
        var strictBefore = guide.Read("profile-a");
        foreach (var tab in new string?[] { "mine", "visor", null, "chatBubble" }) await rig.Write(tab);
        rig.Scope = new("profile-b", 2, 2);
        await rig.Write("slot");
        Check(before.SequenceEqual(File.ReadAllBytes(guidePath)) && stamp == File.GetLastWriteTimeUtc(guidePath), "guide main file byte-identical");
        var strictAfter = guide.Read("profile-a");
        Check(strictAfter.Eligible == strictBefore.Eligible && strictAfter.Eligible &&
            strictAfter.Seen.SequenceEqual(strictBefore.Seen) && strictAfter.Seen.SequenceEqual(["tip.shop"]) &&
            strictAfter.Checklist.Done.SequenceEqual(["hangar"]) && strictAfter.Checklist.Collapsed == strictBefore.Checklist.Collapsed &&
            strictAfter.Checklist.Collapsed, "strict guide read unchanged");
        Check(!File.Exists(guide.StatePath("profile-b")), "no guide file created for the other profile");
        var shopFolder = Path.Combine(Path.GetFullPath(rig.Root), "points-shop-tab-v1");
        var guideFolder = Path.GetDirectoryName(guidePath)!;
        foreach (var file in Directory.EnumerateFiles(rig.Root, "*", SearchOption.AllDirectories))
        {
            var folder = Path.GetDirectoryName(Path.GetFullPath(file))!;
            Check(folder == shopFolder || folder == guideFolder, "file outside the two folders: " + Path.GetFileName(file));
            if (folder == guideFolder) Check(file.EndsWith(".json", StringComparison.Ordinal) || file.EndsWith(".lock", StringComparison.Ordinal), "guide folder holds only guide files");
        }
        Check(Directory.EnumerateFiles(guideFolder).Count() == 2, "guide folder untouched by shop tab writes");
        var store = new PointsShopTabStore(rig.Root);
        Check(Path.GetFileName(store.TabPath("profile-a")) == Path.GetFileName(guidePath) &&
            Path.GetDirectoryName(store.TabPath("profile-a")) == shopFolder, "same hashed name, own folder");
    }

    private static async Task Capability()
    {
        using var rig = new Rig();
        using var guide = new GuideStateBridgeDispatcher(rig.Root, () => null, () => 1);
        foreach (var available in new[] { true, false })
        {
            IBridgeRequestDispatcher? guideOwner = available ? guide : null;
            // Mirrors StarBridge.NativeHost's advertised list for guide state and shop tab.
            string[] list = ["host.lifecycle",
                .. guideOwner is not null ? new[] { GuideStateBridgeDispatcher.Capability } : Array.Empty<string>(),
                .. PointsShopTabBridgeDispatcher.AdvertisedCapabilities(guideOwner, rig.Bridge)];
            using var handshake = new HostBridgeDispatcher("shop-tab-test", () => 1, capabilities: list);
            var hello = (await handshake.DispatchAsync(BridgeEnvelope.Request("host.hello", "shop-tab-hello", 1,
                new { protocols = new { minimum = 1, maximum = 1 }, capabilities = Array.Empty<string>() }))).Response;
            Check(hello.Status == BridgeResponseStatuses.Ok, "hello ok");
            var advertised = hello.Payload.GetProperty("hostCapabilities").EnumerateArray().Select(e => e.GetString()).ToArray();
            Check(advertised.Contains(PointsShopTabBridgeDispatcher.Capability) == available, "shop tab capability follows guide: " + available);
            Check(advertised.Contains(GuideStateBridgeDispatcher.Capability) == available, "guide capability: " + available);
        }
        Check(PointsShopTabBridgeDispatcher.AdvertisedCapabilities(guide, null).Count == 0, "no shop tab owner, no capability");
        Check(PointsShopTabBridgeDispatcher.Capability == "points.shopTab.v1", "capability string");
    }
}

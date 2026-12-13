using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using Roster = StarBridge.HostRuntime.OfficialFleet.OfficialFleetPublicRosterDecoder;

internal static class CommunityWpfS2RosterOrderTests
{
    internal static Task VerifyLaterPageHandle()
    {
        var pages = new ScmAccountBridgeHost.CommunityRosterPages();
        var pin = new Roster.Pin(new string('a', 32), new string('b', 64));
        var snapshot = new Roster.Snapshot("SAME", pin, Roster.Freshness.Fresh,
            default, default, default, default, 2, new(102, 101, 0, 1), 102, 102, true, "exact", true);
        Roster.Row Visible(int index, string handle) =>
            new(index, $"row-{index}", index % 100, Roster.Visibility.Visible, true, handle, null, null, null);
        Roster.Page Page(int number, Roster.Row[] entries) =>
            new(new("officialFleet:1", "SAME", "", number, 100, number == 1 ? null : pin), snapshot, entries, 102, 2);
        if (!pages.Add(Page(1, Enumerable.Range(0, 100).Select(i => Visible(i, $"Fixture{i}")).ToArray())) ||
            pages.Next != 2 || pages.Pin != pin || pages.Complete ||
            !pages.Add(Page(2, [Visible(100, "SecondPage"), new(101, "hidden", 1, Roster.Visibility.Hidden,
                false, null, null, null, null)])) || !pages.Complete ||
            CommunityClient.DisplayRosterHandle("secondpage", false, null, pages.Cases) != "SecondPage" ||
            CommunityClient.DisplayRosterHandle("", false, null, pages.Cases) != "")
            throw new InvalidOperationException("Only visible handles may be recased from later pinned pages.");
        return Task.CompletedTask;
    }

    internal static async Task Verify()
    {
        var members = new[]
        {
            Member("offline", "Offline", false), Member("owner", "Offline", false),
            Member("online", "AppOnline", true), Member("officer", "Away", true),
            Member("game", "InGame", true), Member("hidden-game", "InGame", false),
            Member("away", "Away", true), Member("named-role-only", "AppOnline", true),
            Member("manual", "ManualOffline", true), Member("invisible", " iNvIsIbLe ", true),
            Member("paused", "pAuSeD", true),
        }.Concat(Enumerable.Range(0, 20).Select(i => Member("tail-" + i, "Offline", false)))
            .Concat(new[] { Member("unknown", "Unknown", true), Member("future", "future-state", true) }).ToArray();
        var fleet = new
        {
            code = "A", name = "Fixture", ownerAccount = "owner", totalMembers = members.Length,
            members, memberPermissions = new[]
            {
                new { accountId = "officer", permissionEnabled = true, roleGroupKey = "custom" },
                new { accountId = "named-role-only", permissionEnabled = false, roleGroupKey = "custom" },
            },
        };
        using var handler = new Handler(request => request.RequestUri!.AbsolutePath switch
        {
            "/api/fleets/membership" => Json(new { fleetCode = "A" }),
            "/api/fleets" => Json(new[] { fleet }),
            _ => new(HttpStatusCode.NotFound),
        });
        using var client = new CommunityClient(new Uri("https://fixture.invalid"), handler);
        var directory = await client.ReadWpfS2Async("fixture", new("mine", "", null, null), "scope", "owner", default);
        var reference = directory.Items.Single().TargetRef;
        async Task<JsonElement[]> ReadRows(int offset, string query = "")
        {
            var page = JsonSerializer.SerializeToElement(await client.ReadWorkspaceAsync("fixture",
                JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = reference, query, offset }), "scope", default,
                selfHandle: "OwNeR"));
            return page.GetProperty("members").EnumerateArray().ToArray();
        }
        async Task<string[]> Read(int offset, string query = "") => (await ReadRows(offset, query))
            .Select(row => row.GetProperty("callsign").GetString()!).ToArray();
        var rows = (await ReadRows(0)).Concat(await ReadRows(20)).ToArray();
        var all = rows.Select(row => row.GetProperty("callsign").GetString()!).ToArray();
        var expected = new[] { "game", "officer", "online", "away", "named-role-only", "owner", "offline", "hidden-game" }
            .Concat(new[] { "manual", "invisible", "paused" })
            .Concat(Enumerable.Range(0, 20).Select(i => "tail-" + i)).Concat(new[] { "unknown", "future" });
        if (!all.SequenceEqual(expected))
            throw new InvalidOperationException("WPF member order differs: " + string.Join(",", all.Take(8)));
        if (!(await Read(20)).SequenceEqual(Enumerable.Range(9, 11).Select(i => "tail-" + i)
                .Concat(new[] { "unknown", "future" })))
            throw new InvalidOperationException("Unknown presence must stay in ordinary offline source order across the 20-row page boundary.");
        if (rows.Count(row => row.GetProperty("online").GetBoolean()) != 5 ||
            rows.Count(row => row.GetProperty("liveStatus").GetString() == "InGame") != 1)
            throw new InvalidOperationException("Unknown presence cannot inflate public online/game counts.");
        var gameSearch = await ReadRows(0, "GAME");
        if (!gameSearch.Select(row => row.GetProperty("callsign").GetString()).SequenceEqual(new[] { "game", "hidden-game" }) ||
            gameSearch[0].GetProperty("gameName").GetString() != "GaMe" ||
            rows.Single(row => row.GetProperty("isSelf").GetBoolean()).GetProperty("gameName").GetString() != "OwNeR")
            throw new InvalidOperationException("Case-insensitive search must preserve original roster casing and privacy-projected order.");
        foreach (var row in rows.Where(row => new[] { "offline", "hidden-game", "manual", "invisible", "paused", "unknown", "future" }
                     .Contains(row.GetProperty("callsign").GetString())))
        {
            if (row.GetProperty("online").GetBoolean() || row.GetProperty("liveStatus").GetString() != "Offline")
                throw new InvalidOperationException("Organization offline presence must not reveal a private sharing choice.");
            foreach (var key in new[] { "serverRegion", "serverShard", "hasServerSession", "ship", "location", "locationConfidence", "locationHiddenReason", "arrivalTargetCode", "lastUpdated" })
                if (row.TryGetProperty(key, out var value) && value.ValueKind != JsonValueKind.Null)
                    throw new InvalidOperationException("Organization offline runtime leaked: " + key);
            if (row.GetProperty("arrivalPendingConfirmation").GetBoolean())
                throw new InvalidOperationException("Organization offline arrival state leaked.");
        }
    }

    internal static Task VerifyDisplayHandle()
    {
        if (CommunityClient.DisplayRosterHandle("pilot_cn", true, "Pilot_CN") != "Pilot_CN" ||
            CommunityClient.DisplayRosterHandle("Other-Pilot", false, "other-pilot") != "Other-Pilot" ||
            CommunityClient.DisplayRosterHandle("another-user", true, "Pilot_CN") != "another-user" ||
            CommunityClient.DisplayRosterHandle("", true, "Pilot_CN") != "")
            throw new InvalidOperationException("Roster display must preserve source casing and correct only the matched visible self handle.");
        return Task.CompletedTask;
    }

    internal static Task VerifyScmRosterHandle() => VerifyRosterHandleSource(
        ScmAccountBridgeHost.CommunityRosterHandleCases([
            new(0, "fixture-row", 0, Roster.Visibility.Visible, true, "PiLot_CN", null, null, null)
        ]), "PiLot_CN");

    internal static Task VerifyRelayOnlyHandle() => VerifyRosterHandleSource(
        ScmAccountBridgeHost.CommunityRosterHandleCases([
            new(0, "fixture-row", 0, Roster.Visibility.Redacted, false, null, null, null, null)
        ]), "pilot_cn");

    private static async Task VerifyRosterHandleSource(IReadOnlyDictionary<string, string> source, string expected)
    {
        var fleet = new
        {
            code = "A", name = "Fixture", ownerAccount = "viewer", totalMembers = 2,
            members = new[] { Member("pilot_cn", "AppOnline", true), Member("other", "Offline", false) },
        };
        using var handler = new Handler(request => request.RequestUri!.AbsolutePath switch
        {
            "/api/fleets/membership" => Json(new { fleetCode = "A" }),
            "/api/fleets" => Json(new[] { fleet }),
            _ => new(HttpStatusCode.NotFound),
        });
        using var client = new CommunityClient(new Uri("https://fixture.invalid"), handler);
        var directory = await client.ReadWpfS2Async("fixture", new("mine", "", null, null), "scope", "viewer", default);
        var targetRef = directory.Items.Single().TargetRef;
        var body = JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef, query = "PILOT_CN", offset = 0 });
        var page = JsonSerializer.SerializeToElement(
            await client.ReadWorkspaceAsync("fixture", body, "scope", default, rosterHandles: source));
        var row = page.GetProperty("members").EnumerateArray().Single();
        if (row.GetProperty("gameName").GetString() != expected ||
            CommunityClient.DisplayRosterHandle("", false, null, source) != "")
            throw new InvalidOperationException("Only a visible matching SCM handle may change the relay spelling.");
    }

    private static object Member(string id, string status, bool online) => new
    {
        accountId = id, gameName = id == "game" ? "GaMe" : id, callsign = id, roleTitle = "Custom title", online, liveStatus = status,
        ship = "Private ship", location = "Private location", serverRegion = "USA", serverShard = "Private shard",
        hasServerSession = true, locationConfidence = "Confirmed", arrivalPendingConfirmation = true,
        arrivalTargetCode = "Private destination", lastUpdated = DateTimeOffset.UtcNow,
    };
    private static HttpResponseMessage Json(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
    private sealed class Handler(Func<HttpRequestMessage, HttpResponseMessage> read) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => Task.FromResult(read(request));
    }
}

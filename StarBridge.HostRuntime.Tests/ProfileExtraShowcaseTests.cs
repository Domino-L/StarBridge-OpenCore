using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

/// <summary>Bought achievement showcases 2-5 and the two side sections, from the save to the visitor.
/// The synthetic server keeps raw JSON, so a field the Host drops is visible here.</summary>
internal static partial class LegacyPasswordLoginTests
{
    private const string ExtraGroups = "[[\"journey-area18\",\"journey-lorville\"],[],[\"first-flight\"],[\"hangar-home-2\"]]";
    private const string ExtraShowcases = """
        [{"id":"achievements","isVisible":true},{"id":"achievements-2","isVisible":true},
         {"id":"achievements-3","isVisible":false},{"id":"achievements-4","isVisible":true},
         {"id":"achievements-5","isVisible":true},{"id":"trade-card","isVisible":true},
         {"id":"salute","isVisible":false},{"id":"achievement-progress","isVisible":false}]
        """;
    private const string SaluteCount = "{\"count\":12,\"thisWeek\":3,\"salutedToday\":true}";
    private const string Progress = "[{\"groupId\":\"journey\",\"earned\":4,\"total\":10},{\"groupId\":\"hangar\",\"earned\":0,\"total\":15}]";

    internal static async Task ExtraShowcasesOwner()
    {
        using var server = new ExtraShowcaseServer();
        var (host, dispatcher) = ExtraShowcaseHost(server);
        using (host) using (dispatcher)
        {
            var saved = await ExtraShowcaseSave(host, dispatcher, 7, content =>
            {
                content["showcases"] = JsonNode.Parse(ExtraShowcases);
                content["achievementShowcase"] = new JsonArray("first-entry");
                content["achievementShowcaseExtras"] = JsonNode.Parse(ExtraGroups);
            });
            Check(saved.Error is null, "saving bought showcases failed: " + saved.Error?.Code);
            Check(server.Writes == 1 && Same(server.Content["achievementShowcaseExtras"], ExtraGroups) &&
                Same(server.Content["showcases"], ExtraShowcases), "the server did not receive every showcase");
            Check(Same(saved.Payload.GetProperty("profile").GetProperty("content"), "achievementShowcaseExtras", ExtraGroups),
                "the save answer lost the extra showcases");

            var own = await ExtraShowcaseRead(host, dispatcher);
            var content = own.GetProperty("content");
            Check(Same(content, "achievementShowcaseExtras", ExtraGroups) && Same(content, "showcases", ExtraShowcases),
                "the owner cannot see the saved showcases");
            Check(Same(own, "salute", SaluteCount), "the owner's salute count did not arrive");
            Check(!own.TryGetProperty("achievementProgress", out _), "the owner page counts its own progress");

            // An editor that does not know the field leaves the stored showcases alone; [] clears them.
            var old = await ExtraShowcaseSave(host, dispatcher, 8, content => content["introduction"] = "old editor");
            Check(old.Error is null && server.LastContent!["achievementShowcaseExtras"] is null &&
                Same(server.Content["achievementShowcaseExtras"], ExtraGroups), "an older editor changed the extra showcases");
            // The editor sends the whole page back, so an introduction edit also carries the showcases.
            var echoed = await ExtraShowcaseSave(host, dispatcher, 9, content =>
            {
                content["introduction"] = "new introduction";
                content["showcases"] = JsonNode.Parse(ExtraShowcases);
                content["achievementShowcaseExtras"] = JsonNode.Parse(ExtraGroups);
            }, "introduction");
            Check(echoed.Error is null, "an introduction edit failed because the page has bought showcases: " + echoed.Error?.Code);
            var cleared = await ExtraShowcaseSave(host, dispatcher, 10, content =>
                content["achievementShowcaseExtras"] = new JsonArray());
            Check(cleared.Error is null && Same(server.Content["achievementShowcaseExtras"], "[]"), "clearing did not reach the server");
        }
    }

    internal static async Task ExtraShowcasesUnconfirmed()
    {
        // A server that drops the field must not look like a successful save.
        using var server = new ExtraShowcaseServer { DropsExtras = true };
        var (host, dispatcher) = ExtraShowcaseHost(server);
        using (host) using (dispatcher)
        {
            var lost = await ExtraShowcaseSave(host, dispatcher, 7, content =>
                content["achievementShowcaseExtras"] = JsonNode.Parse(ExtraGroups));
            Check(lost.Error?.Code == "personalProfile.write_unconfirmed" && server.Writes == 1,
                "a dropped extra showcase was reported as saved: " + lost.Error?.Code);
            var none = await ExtraShowcaseSave(host, dispatcher, 8, content =>
                content["achievementShowcaseExtras"] = new JsonArray());
            Check(none.Error is null, "no extra showcases must save on a server that omits the field");
        }
    }

    internal static async Task ExtraShowcasesInvalid()
    {
        using var server = new ExtraShowcaseServer();
        var (host, dispatcher) = ExtraShowcaseHost(server);
        using (host) using (dispatcher)
        {
            foreach (var bad in new[] { "{}", "[null]", "[\"journey-area18\"]", "[[1]]", "[[null]]", "[[\"BAD\"]]",
                "[[\"a\",\"a\"]]", "[[],[],[],[],[]]", "[[\"a1\",\"a2\",\"a3\",\"a4\",\"a5\",\"a6\",\"a7\",\"a8\",\"a9\",\"a10\"]]" })
            {
                var response = await ExtraShowcaseSave(host, dispatcher, 7, content =>
                    content["achievementShowcaseExtras"] = JsonNode.Parse(bad));
                Check(response.Error?.Code == "personalProfile.write_invalid", "invalid extra showcases accepted: " + bad);
            }
            foreach (var id in new[] { "achievements-1", "achievements-6", "achievements-02", "achievements-22", "salutes" })
            {
                var response = await ExtraShowcaseSave(host, dispatcher, 7, content =>
                    content["showcases"] = new JsonArray(new JsonObject { ["id"] = id, ["isVisible"] = true }));
                Check(response.Error?.Code == "personalProfile.write_invalid", "unknown showcase accepted: " + id);
            }
            Check(server.Writes == 0, "an invalid edit reached the server");

            server.RejectedField = "achievementShowcaseExtras";
            var lossy = await ExtraShowcaseSave(host, dispatcher, 7, content =>
                content["achievementShowcaseExtras"] = JsonNode.Parse(ExtraGroups));
            Check(lossy.Error?.Code == "personalProfile.field_lossy", "the refused field is not named: " + lossy.Error?.Code);
        }
    }

    internal static async Task ExtraShowcasesVisitor()
    {
        using var profile = new ScmVisitorTransport();
        using var communities = new StarBridge.HostRuntime.Communities.CommunityClient(new Uri("https://example.invalid/"),
            new ScmVisitorCommunityTransport());
        var (host, dispatcher) = ExtraShowcaseHost(profile, communities);
        using (host) using (dispatcher)
        {
            var owner = host.CurrentContext!;
            var directory = (StarBridge.HostRuntime.Communities.CommunityPage)await host.ReadCommunitiesAsync(owner,
                BridgePayload.From(new { schemaVersion = 1, view = "mine", query = "" }), default);
            var target = directory.Items.Single().TargetRef;
            var workspace = BridgePayload.From(await host.ReadCommunityWorkspaceAsync(owner,
                BridgePayload.From(new { schemaVersion = 1, targetRef = target, query = "", offset = 0 }), default));
            var member = workspace.GetProperty("members")[0].GetProperty("memberRef").GetString();
            string? saluteTarget = null;
            async Task<JsonElement> Visit(Action<JsonObject> page)
            {
                var body = ExtraShowcasePage(7);
                body.Remove("presentation");
                body["content"]!["showcases"] = JsonNode.Parse("[{\"id\":\"achievements\",\"isVisible\":true},{\"id\":\"achievements-2\",\"isVisible\":true}]");
                body["content"]!["achievementShowcaseExtras"] = JsonNode.Parse("[[\"journey-area18\"]]");
                body["publicAchievements"] = JsonNode.Parse("[{\"id\":\"first-entry\",\"earnedAt\":\"2026-11-01T12:00:00Z\"}]");
                page(body);
                profile.WireBody = body.ToJsonString();
                var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("users.profile", Guid.NewGuid().ToString("N"),
                    host.Generation, new { schemaVersion = 1, source = "community", reference = member, contextRef = target }, owner))).Response;
                Check(response.Error is null, "visitor page failed: " + response.Error?.Code);
                Check(!response.Payload.GetRawText().Contains("scm-v1:"), "the visited account's id left the Host");
                saluteTarget = response.Payload.TryGetProperty("businessSubjectId", out var id) ? id.GetString() : null;
                return response.Payload.GetProperty("profile");
            }

            var seen = await Visit(page =>
            {
                page["salute"] = JsonNode.Parse(SaluteCount);
                page["achievementProgress"] = JsonNode.Parse(Progress);
            });
            Check(Same(seen.GetProperty("content"), "achievementShowcaseExtras", "[[\"journey-area18\"]]") &&
                Same(seen.GetProperty("content"), "showcases",
                    "[{\"id\":\"achievements\",\"isVisible\":true},{\"id\":\"achievements-2\",\"isVisible\":true}]"),
                "a visitor cannot see the extra showcase");
            Check(Same(seen, "salute", SaluteCount), "a visitor cannot see the salute count");
            Check(Same(seen, "achievementProgress", Progress), "a visitor cannot see achievement progress");

            Check(!string.IsNullOrEmpty(saluteTarget), "the visitor page has nobody to salute");
            async Task<BridgeEnvelope> Salute(string reference) => (await dispatcher.DispatchAsync(BridgeEnvelope.Request(
                "personalProfile.salute", Guid.NewGuid().ToString("N"), host.Generation,
                new { businessSubjectId = reference }, owner))).Response;
            var saluted = await Salute(saluteTarget!);
            Check(saluted.Error is null && profile.Salutes == 1, "the salute did not reach the visited account: " + saluted.Error?.Code);
            Check((await Salute("salute-" + new string('0', 32))).Error?.Code == "profile.visitor_unavailable" &&
                profile.Salutes == 1, "an unknown reference was sent");
            var first = saluteTarget;
            await Visit(page => page["salute"] = JsonNode.Parse(SaluteCount));
            Check(saluteTarget == first, "reopening the page changed its reference");

            // Hidden sections are absent from the server's answer and are never filled in.
            var hidden = await Visit(_ => { });
            Check(saluteTarget is null && !hidden.TryGetProperty("salute", out _) && !hidden.TryGetProperty("achievementProgress", out _),
                "a hidden section was filled in");
            // A malformed addition is dropped and the page still opens.
            foreach (var bad in new[] { "[]", "\"x\"", "{\"count\":1}", "{\"count\":-1,\"thisWeek\":0,\"salutedToday\":false}",
                "{\"count\":1,\"thisWeek\":2,\"salutedToday\":false}", "{\"count\":1,\"thisWeek\":1,\"salutedToday\":1}" })
                Check(!(await Visit(page => page["salute"] = JsonNode.Parse(bad))).TryGetProperty("salute", out _), "bad salute passed: " + bad);
            foreach (var bad in new[] { "{}", "[null]", "[{\"groupId\":\"journey\",\"earned\":11,\"total\":10}]",
                "[{\"groupId\":\"\",\"earned\":1,\"total\":10}]", "[{\"groupId\":\"journey\",\"earned\":1,\"total\":0}]",
                "[{\"groupId\":\"a\",\"earned\":1,\"total\":2},{\"groupId\":\"a\",\"earned\":1,\"total\":2}]" })
                Check(!(await Visit(page => page["achievementProgress"] = JsonNode.Parse(bad))).TryGetProperty("achievementProgress", out _),
                    "bad progress passed: " + bad);
        }
    }

    private static (ScmAccountBridgeHost Host, AccountBridgeDispatcher Dispatcher) ExtraShowcaseHost(HttpMessageHandler transport,
        StarBridge.HostRuntime.Communities.CommunityClient? communities = null)
    {
        var uri = new Uri("http://127.0.0.1:9/");
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
            new("synthetic", uri, uri, uri, "synthetic", "synthetic", "profile.read", "/callback"));
        var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
            initialSession: new("synthetic", "owner", "Synthetic", "synthetic-read-token", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]),
            profileAuthorization: new ScmBackgroundAuthorization(), communities: communities);
        return (host, new AccountBridgeDispatcher(host));
    }

    private static async Task<BridgeEnvelope> ExtraShowcaseSave(ScmAccountBridgeHost host, AccountBridgeDispatcher dispatcher,
        long revision, Action<JsonObject> change, string group = "layout")
    {
        var edit = ProfileShowcaseTests.BridgeEdit(PersonalProfileContentContract.Empty);
        edit["expectedRevision"] = revision;
        edit["editedGroups"] = new JsonArray(group);
        change(edit["content"]!.AsObject());
        return (await dispatcher.DispatchAsync(BridgeEnvelope.Request("personalProfile.updatePresentation",
            Guid.NewGuid().ToString("N"), host.Generation, edit, host.CurrentContext))).Response;
    }

    private static async Task<JsonElement> ExtraShowcaseRead(ScmAccountBridgeHost host, AccountBridgeDispatcher dispatcher)
    {
        var response = (await dispatcher.DispatchAsync(BridgeEnvelope.Request("personalProfile.getSelf",
            Guid.NewGuid().ToString("N"), host.Generation, new { schemaVersion = 1 }, host.CurrentContext))).Response;
        Check(response.Error is null, "own page failed: " + response.Error?.Code);
        return response.Payload.GetProperty("profile");
    }

    private static bool Same(JsonNode? actual, string expected) => JsonNode.DeepEquals(actual, JsonNode.Parse(expected));

    private static bool Same(JsonElement owner, string field, string expected) =>
        owner.TryGetProperty(field, out var value) && Same(JsonNode.Parse(value.GetRawText()), expected);

    private static JsonObject ExtraShowcasePage(long revision)
    {
        var origins = new JsonObject();
        foreach (var group in new[] { "introduction", "layout", "favorites", "schedule", "playStyle", "wishlist", "avatarStyle", "wallpaper" })
            origins[group] = "custom";
        var page = JsonSerializer.SerializeToNode(new PersonalProfileDocumentContract(3, "synthetic-public", false, revision,
            DateTimeOffset.UnixEpoch, new("Synthetic", ""), PersonalProfileContentContract.Empty, null), ProfileShowcaseTests.Web)!.AsObject();
        page["presentation"] = new JsonObject { ["schemaVersion"] = 1, ["origins"] = origins, ["sourceVersion"] = new string('a', 64) };
        return page;
    }

    private sealed class ExtraShowcaseServer : HttpMessageHandler
    {
        internal int Writes;
        internal bool DropsExtras;
        internal string? RejectedField;
        internal JsonObject? LastContent;
        internal JsonObject Content = JsonSerializer.SerializeToNode(PersonalProfileContentContract.Empty, ProfileShowcaseTests.Web)!.AsObject();

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri!.IsLoopback && request.RequestUri.Port == 9, "non-synthetic showcase endpoint");
            if (request.Method == HttpMethod.Patch)
            {
                if (RejectedField is { } field)
                    return Answer(HttpStatusCode.BadRequest, new JsonObject { ["code"] = "PERSONAL_PROFILE_FIELD_LOSSY", ["field"] = field });
                Writes++;
                var body = JsonNode.Parse(await request.Content!.ReadAsStringAsync(token))!;
                LastContent = body["page"]!["content"]!.AsObject();
                foreach (var (name, value) in LastContent)
                    if (!(DropsExtras && name == "achievementShowcaseExtras")) Content[name] = value?.DeepClone();
            }
            else Check(request.Method == HttpMethod.Get, "unexpected showcase method");
            var page = ExtraShowcasePage(7 + Writes);
            page["content"] = Content.DeepClone();
            page["salute"] = JsonNode.Parse(SaluteCount);
            return Answer(HttpStatusCode.OK, page);
        }

        private static HttpResponseMessage Answer(HttpStatusCode status, JsonNode body) =>
            new(status) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };
    }
}

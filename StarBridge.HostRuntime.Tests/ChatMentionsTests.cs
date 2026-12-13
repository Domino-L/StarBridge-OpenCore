using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Friends;

// Todo 60 (contract CHAT-MENTIONS-REPLY-CONTRACT-074 v2.1): the Host resolves
// leased references into the relay's optional extensions, never edits the text,
// silently drops anything it cannot resolve, and keeps account IDs inside the Host.
internal static class ChatMentionsTests
{
    internal static async Task Verify()
    {
        var featuresOn = false;
        var posted = new List<JsonElement>();
        object[] historyRows = [];
        using var handler = new Handler(async request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/api/chat/features")
                return featuresOn ? Json(new { schemaVersion = 1, mentions = true, replies = true }) : new(HttpStatusCode.NotFound);
            if (path == "/api/fleets/directory") return Json(new
            {
                schemaVersion = 1, membershipModelVersion = 2, view = "mine", query = "", next = (string?)null,
                items = new[] { new { code = "A", name = "A", description = "", language = "", activeTime = "",
                    memberCount = 2, relationship = "member", joinMode = "direct", actions = new[] { "leave" }, logoImageData = (string?)null } },
            });
            if (path == "/api/fleets/workspace")
            {
                var workspace = CommunityWorkspaceClientTests.Workspace();
                workspace["members"]![0]!["memberId"] = "account:acct-bob";
                return Json(workspace);
            }
            if (request.Method == HttpMethod.Get)
            {
                if (path.EndsWith("channels")) return Json(new { totalUnread = 0,
                    channels = new[] { new { type = "fleet", channelId = "fleet:A", unreadCount = 0, canSend = true } } });
                var latest = historyRows.Length == 0 ? 0 : 6;
                var oldest = historyRows.Length == 0 ? 0 : 7 - historyRows.Length;
                return Json(new { schemaVersion = 1, channelId = "fleet:A", latestSequence = latest, oldestSequence = oldest,
                    hasOlder = false, canSend = true, serverTime = "2026-11-23T00:00:00Z", messages = historyRows });
            }
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            posted.Add(body.RootElement.Clone());
            var sent = body.RootElement;
            return Json(new { status = "sent", error = (string?)null, message = new {
                sequence = 12, messageId = sent.GetProperty("clientMessageId").GetString(), channelId = "fleet:A",
                text = sent.GetProperty("text").GetString(), senderAccountId = "acct-me" } });
        });
        using var client = new CommunityClient(new Uri("https://community.invalid"), handler);
        var directory = await client.ReadAsync("bearer", new("mine", "", null, null), "scope", default);
        var a = directory.Items[0].TargetRef;
        string Id() => Guid.NewGuid().ToString("N");
        async Task<JsonElement> Send(object body) => JsonSerializer.SerializeToElement(await client.SendChatAsync("bearer",
            JsonSerializer.SerializeToElement(body), "scope", () => { }, default), Wire);
        async Task<JsonElement> Features() => JsonSerializer.SerializeToElement(await client.ReadChatFeaturesAsync("bearer",
            JsonSerializer.SerializeToElement(new { schemaVersion = 1 }), "scope", () => { }, default), Wire);
        async Task<JsonElement> Roster() => JsonSerializer.SerializeToElement(await client.ReadWorkspaceAsync("bearer",
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = a, query = "", offset = 0 }), "scope", default), Wire);
        async Task<JsonElement> Read() => JsonSerializer.SerializeToElement(await client.ReadChatAsync("bearer",
            JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = a, after = 0, before = 0 }), "scope", () => { }, default), Wire);

        // An older relay (404) keeps the features off, and the new keys stay rejected (same as before).
        var off = await Features();
        Check(!off.GetProperty("mentions").GetBoolean() && !off.GetProperty("replies").GetBoolean(), "older relay means off");
        foreach (var early in new object[] {
            new { schemaVersion = 1, targetRef = a, requestId = Id(), text = "@Bob hi", mentions = new[] { new { memberRef = Id(), start = 0, length = 4 } } },
            new { schemaVersion = 1, targetRef = a, requestId = Id(), text = "hi", mentions = (object?)null },
            new { schemaVersion = 1, targetRef = a, requestId = Id(), text = "hi", replyToMessageRef = (string?)null } })
            Check((await Send(early)).GetProperty("error").GetString() == "dataInvalid", "new keys, even null, rejected while off");
        Check(posted.Count == 0, "rejected keys never posted");
        // Main-fleet scopes look up the account's switches.
        Check(!client.ChatRepliesObserved("scope|officialFleet:12"), "off for the main fleet too");

        // Feature on (the off state is cached for a minute; advance the clock).
        featuresOn = true;
        client.ChatFeatureUtcNow = () => DateTimeOffset.UtcNow.AddMinutes(2);
        Check((await Features()).GetProperty("mentions").GetBoolean(), "relay switch observed");
        Check(client.ChatRepliesObserved("scope|officialFleet:12") && !client.ChatRepliesObserved("other|officialFleet:12"),
            "main-fleet scope sees the account switch only");
        var rosterRef = (await Roster()).GetProperty("members")[0].GetProperty("memberRef").GetString()!;

        historyRows =
        [
            Row(4, "m-carol", "acct-carol", "Carol here", false),
            Row(5, "m-bob", "acct-bob", "Bob here", false),
            Row(6, "m-mine", "acct-me", "@Me look", true, mentions: new[] { new { accountId = "acct-me", start = 0, length = 3, isReader = true } },
                replyTo: new { messageId = "m-bob", sequence = 5, excerpt = "Bob here", available = true, senderAccountId = "acct-bob", senderIsReader = false }),
        ];
        var page = await Read();
        var carolRef = page.GetProperty("messages")[0].GetProperty("senderRef").GetString()!;
        var bob = page.GetProperty("messages")[1];
        var bobRef = bob.GetProperty("senderRef").GetString()!;
        var bobMessageRef = bob.GetProperty("messageRef").GetString()!;
        var mine = page.GetProperty("messages")[2];
        Check(mine.GetProperty("mentions")[0].GetProperty("isSelf").GetBoolean() && mine.GetProperty("mentions")[0].GetProperty("start").GetInt32() == 0,
            "the relay's reader mark becomes isSelf");
        Check(mine.GetProperty("replyTo").GetProperty("messageRef").GetString() == bobMessageRef &&
            mine.GetProperty("replyTo").GetProperty("senderRef").GetString() == bobRef, "reply reuses this page's lease for the original");
        Check(bobRef == rosterRef, "the roster lease names the reply author (read-only reuse)");
        Check(mine.GetProperty("mentionsMe").GetBoolean() && !bob.TryGetProperty("mentionsMe", out _), "mentionsMe only where the reader is mentioned");
        Check(!bob.TryGetProperty("mentions", out _) && !bob.TryGetProperty("replyTo", out _), "absent fields stay absent");
        Check(!page.GetRawText().Contains("acct-", StringComparison.Ordinal), "account IDs never leave the Host");
        Check(mine.GetProperty("text").GetString() == "@Me look", "text unchanged");

        // Send: references resolve into the relay's extensions; the text is untouched.
        var request = Id();
        var body = new { schemaVersion = 1, targetRef = a, requestId = request, text = " @Bob hi ",
            mentions = new[] { new { memberRef = rosterRef, start = 0, length = 4 }, new { memberRef = carolRef, start = 5, length = 3 } },
            replyToMessageRef = bobMessageRef };
        Check((await Send(body)).GetProperty("status").GetString() == "accepted", "send accepted");
        var sentBody = posted.Last();
        Check(sentBody.GetProperty("text").GetString() == "@Bob hi", "Trim is the only normalization; positions use the trimmed text");
        var extensions = sentBody.GetProperty("extensions");
        Check(extensions.GetProperty("mentions").GetArrayLength() == 1 &&
            extensions.GetProperty("mentions")[0].GetProperty("accountId").GetString() == "acct-bob" &&
            extensions.GetProperty("replyToMessageId").GetString() == "m-bob", "roster ref resolved; a chat-only author ref silently dropped");
        var count = posted.Count;
        Check((await Send(body)).GetProperty("status").GetString() == "accepted" && posted.Count == count, "same intent retry never reposts");
        var changed = new { body.schemaVersion, body.targetRef, body.requestId, body.text, body.mentions, replyToMessageRef = (string?)null };
        Check((await Send(changed)).GetProperty("error").GetString() == "intentConflict" && posted.Count == count, "changed reply is a different intent");

        // A malformed item drops only itself.
        Check((await Send(new { schemaVersion = 1, targetRef = a, requestId = Id(), text = "@Bob yo",
            mentions = new object[] { new { memberRef = rosterRef, start = "0", length = 4 }, new { memberRef = "BAD" }, 7 },
            replyToMessageRef = 5 })).GetProperty("status").GetString() == "accepted" && !posted.Last().TryGetProperty("extensions", out _),
            "malformed items are dropped, the message still goes out");

        // Invalid ranges and an unresolvable reply leave no extensions at all (old fingerprint shape).
        await Send(new { schemaVersion = 1, targetRef = a, requestId = Id(), text = "x @Bob",
            mentions = new[] { new { memberRef = rosterRef, start = 0, length = 4 } }, replyToMessageRef = Id() });
        Check(!posted.Last().TryGetProperty("extensions", out _), "nothing valid means no extensions");

        // Features turn off later: a retry of the earlier request matches on the r52 base fingerprint.
        featuresOn = false;
        client.ChatFeatureUtcNow = () => DateTimeOffset.UtcNow.AddMinutes(20);
        Check(!(await Features()).GetProperty("replies").GetBoolean(), "switch observed off");
        var plain = new { body.schemaVersion, body.targetRef, body.requestId, body.text };
        var beforeRetry = posted.Count;
        Check((await Send(plain)).GetProperty("status").GetString() == "accepted" && posted.Count == beforeRetry, "off: same request ID and text returns the earlier result");
        featuresOn = true;
        client.ChatFeatureUtcNow = () => DateTimeOffset.UtcNow.AddMinutes(40);
        await Features();

        // Malformed optional fields never fail the page.
        historyRows = [Row(5, "m-x", "acct-bob", "@hi", false, mentions: new object[] { new { accountId = 7 }, "bad",
            new { accountId = "acct-bob", start = "0", length = 3 } }, replyTo: new { messageId = 1 }), Row(6, "m-y", "acct-bob", "yo", false)];
        var tolerant = await Read();
        Check(tolerant.GetProperty("messages").GetArrayLength() == 2 && !tolerant.GetProperty("messages")[0].TryGetProperty("mentions", out _) &&
            !tolerant.GetProperty("messages")[0].TryGetProperty("replyTo", out _), "malformed mentions/replyTo ignored");

        Check(CommunityClient.ValidMentionRange("@Bob", 0, 4) && !CommunityClient.ValidMentionRange("@Bob", 1, 3) &&
            !CommunityClient.ValidMentionRange("@😀", 0, 2) && !CommunityClient.ValidMentionRange("@B", 0, 3), "mention ranges");

        // Direct messages: the reply key is parsed, and stays rejected until replies were seen on.
        var dm = FriendsReader.ParseChatSendWithReply(JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = Id(),
            clientMessageId = Id(), text = " hi ", replyToMessageId = "m-1" }));
        Check(dm.Text == "hi" && dm.ReplyTo == "m-1" && dm.ReplyKey, "DM reply parsed");
        var dmBad = FriendsReader.ParseChatSendWithReply(JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = Id(),
            clientMessageId = Id(), text = "hi", replyToMessageId = 7 }));
        Check(dmBad.ReplyTo is null && dmBad.ReplyKey, "malformed DM reply value dropped silently, key presence kept for gating");
        Check(FriendsReader.ParseChatSend(JsonSerializer.SerializeToElement(new { schemaVersion = 1, targetRef = Id(), clientMessageId = Id(), text = "hi" }))
            .Text == "hi", "old four-key DM send unchanged");
        Console.WriteLine("PASS chat mentions/replies: features gate, lease resolution, silent drops, intent retries, reader marks, no account IDs");
    }

    private static object Row(long sequence, string id, string sender, string text, bool self, object? mentions = null, object? replyTo = null) => new
    {
        sequence, messageId = id, senderAccountId = sender, senderCallsign = "Example", senderGameId = "", senderRoleTitle = "成员",
        senderRoleColor = "#29AFFF", text, createdAt = "2026-11-23T00:00:00Z", isSelf = self, hasAvatar = false, hasAttachment = false,
        mentions, replyTo,
    };
    // Host results reach Flutter through the bridge's own serializer (camelCase, nulls omitted).
    private static readonly JsonSerializerOptions Wire = StarBridge.NativeBridge.BridgeProtocol.JsonOptions;
    private static HttpResponseMessage Json(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
    private static void Check(bool condition, string label) { if (!condition) throw new InvalidOperationException(label); }
    private sealed class Handler(Func<HttpRequestMessage, Task<HttpResponseMessage>> run) : HttpMessageHandler
    { protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => run(request); }
}

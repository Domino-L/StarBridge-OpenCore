using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

internal static class OfficialFleetNotificationAuthorTests
{
    internal static async Task Run()
    {
        foreach (var mode in new[] { "visible", "callsignModerated", "hidden", "unavailable", "failure", "expired", "old", "withdrawn" })
        {
            using var handler = new Handler(mode);
            using var client = new CommunityClient(new("https://notification.invalid/"), handler, handler.Clock);
            var source = await client.ReadOfficialFleetNotificationAsync("synthetic", "scope", () => { }, default);
            Check(source.Chat is { Text: "Content survives", Incoming: true }, mode + ": content remains available");
            Check(source.Chat!.Callsign == (mode == "visible" ? "Verified Pilot" : ""), mode + ": author visibility");
            Check(handler.AuthorReads == (mode == "old" ? 0 : 1), mode + ": at most one bounded projection read");
            Check(handler.LegacyReads == (mode is "failure" or "old" ? 1 : 0), mode + ": no duplicate content read on success");
            Check(source.Chat.OfficialFleetAuthorValidUntil.HasValue == (mode == "visible"), mode + ": only verified authors carry a deadline");
            if (mode == "visible")
            {
                Check(source.Chat.OfficialFleetAuthorValidUntil == handler.Clock.Now.AddSeconds(5), "Original wire observation deadline retained");
                await OfficialFleetDeadlineDelivery(source, handler.Clock);
                Check(handler.AuthorReads == 1 && handler.LegacyReads == 0,
                    "Advancing the desktop preparation clock does not reread the author or content");
            }
        }
    }

    private static async Task OfficialFleetDeadlineDelivery(CommunityNotificationSource source, Clock clock)
    {
        var root = Path.Combine(Path.GetTempPath(), "starbridge-official-author-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var sink = new OfficialFleetSink();
            var owner = new BridgeAccountContext("fixture", "fixture", "owner");
            using var settings = new NotificationSettingsBridgeDispatcher(root, () => 1, () => true, desktop: sink);
            var saved = (await settings.DispatchAsync(BridgeEnvelope.Request("notificationSettings.save", "starbridge-channels", 1,
                new { schemaVersion = 1, expectedRevision = 0, inAppEnabled = true, windowsEnabled = true,
                    position = "bottomRight", preview = "fullContent" }))).Response;
            Check(saved.Status == "ok", "Isolated notification settings saved");
            settings.SavePolicies(owner, 0, Guid.NewGuid().ToString("N"),
                [new(source.PolicyKey, NotificationSourceMode.Normal) { TypeRules = [new("chat", "enabled")] }],
                () => true, extended: true);
            await settings.PresentCommunityAsync(new(owner, source, NotificationEventKind.OrganizationChat, () => true), default);
            var notice = sink.Notice!;
            Check(notice is { Community.Callsign: "Verified Pilot" }, "Verified author reaches the desktop queue");
            Check(notice.OfficialFleetAuthorValidUntil == source.Chat!.OfficialFleetAuthorValidUntil,
                "Desktop retains the original observation deadline");
            var until = notice.OfficialFleetAuthorValidUntil!.Value;
            clock.Now = until.AddTicks(-1);
            Check(notice.OfficialFleetAuthorNow!() < until && notice.Community!.Text == "Content survives",
                "Desktop preparation receives a still-valid author and the original content before the deadline");
            clock.Now = until;
            Check(notice.OfficialFleetAuthorNow!() == until && notice.OfficialFleetAuthorValidUntil == until,
                "Separate desktop preparation observes the exact original deadline without extending it");
            clock.Now = clock.Now.AddSeconds(6);
            Check(notice.OfficialFleetAuthorNow!() == source.Chat.OfficialFleetAuthorNow!() &&
                notice.OfficialFleetAuthorNow() >= notice.OfficialFleetAuthorValidUntil,
                "Desktop uses the live injected identity clock, without renewing the read");
        }
        finally { Directory.Delete(root, true); }
    }

    private sealed class OfficialFleetSink : IDesktopNotificationSink
    {
        internal DesktopNotification? Notice;
        public ValueTask<bool> TryPresentAsync(DesktopNotification notice, CancellationToken token)
        { Notice = notice; return ValueTask.FromResult(true); }
        public void Clear() { }
        public void Dispose() { }
    }

    private sealed class Clock : TimeProvider
    {
        internal DateTimeOffset Now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
        public override long GetTimestamp() => Now.UtcTicks;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
    }

    private sealed class Handler(string mode) : HttpMessageHandler
    {
        private const string Source = "officialFleet:7", Code = "OFFICIALFLEET:7", Channel = "fleet:" + Code;
        private static readonly string Subject = "scm-v1:" + new string('a', 64);
        internal readonly Clock Clock = new();
        internal int AuthorReads, LegacyReads;
        private int _contexts;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/api/official-fleets/context")
            {
                _contexts++;
                if (mode == "expired" && _contexts == 2) Clock.Now = Clock.Now.AddSeconds(20);
                var context = JsonSerializer.SerializeToNode(new { schemaVersion = 1, sourceRef = Source, fleetCode = Code,
                    name = "Fixture", chatAvailable = true, canManageAnnouncements = false })!.AsObject();
                if (mode != "old" && !(mode == "withdrawn" && _contexts == 2)) context["authorIdentitySchemaVersion"] = 1;
                return Ok(context);
            }
            if (path == "/api/official-fleets/announcements") return new(HttpStatusCode.NotFound);
            if (path == "/api/official-fleets/chat/channels") return Ok(new { totalUnread = 1,
                channels = new[] { new { channelId = Channel, type = "fleet", unreadCount = 1 } } });
            if (path == "/api/official-fleets/chat/messages") { LegacyReads++; return Ok(Page()); }
            Check(path == "/api/official-fleets/chat/messages/read" && request.Method == HttpMethod.Post, "Only the existing author route is used");
            AuthorReads++;
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            Check(body.RootElement.GetProperty("limit").GetInt32() == 1 &&
                body.RootElement.GetProperty("observedMessages").GetArrayLength() == 0, "One author, no historical renewals");
            if (mode == "failure") return new(HttpStatusCode.ServiceUnavailable);
            var identity = new JsonObject { ["businessSubjectId"] = Subject, ["state"] = mode is "hidden" or "unavailable" ? mode : "visible" };
            if (mode is not ("hidden" or "unavailable"))
            {
                identity["callsign"] = "Verified Pilot";
                identity["hasAvatar"] = false;
                identity["identityVersion"] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
                    "StarBridge.OfficialFleet.CommunicationAuthor.v1\n" + JsonSerializer.Serialize(new string?[] { "Verified Pilot", null })))).ToLowerInvariant();
                identity["identityObservedAtUtc"] = JsonValue.Create(Clock.Now);
                identity["identityValidUntilUtc"] = JsonValue.Create(Clock.Now.AddSeconds(5));
                // An overbroad/malformed moderated identity must never leak a name.
                if (mode == "callsignModerated") identity["callsignModerated"] = true;
            }
            return Ok(new { schemaVersion = 2, sourceRef = Source, page = Page(),
                observedMessages = Array.Empty<object>(), identities = new[] { identity }, authorRefreshRequired = false });
        }

        private object Page() => new { schemaVersion = 1, channelId = Channel, latestSequence = 1, oldestSequence = 1,
            hasOlder = false, serverTime = Clock.Now, messages = new[] { new { sequence = 1, createdAt = Clock.Now,
                isSelf = false, senderAccountId = Subject, senderCallsign = "Unverified archive", text = "Content survives" } } };
        private static HttpResponseMessage Ok(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
    }
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
}

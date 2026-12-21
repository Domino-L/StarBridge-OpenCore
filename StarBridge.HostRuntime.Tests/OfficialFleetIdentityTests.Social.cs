using System.Net;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

internal static partial class OfficialFleetIdentityTests
{
    internal static async Task SocialMenus()
    {
        foreach (var mode in new[] { "member", "shipOwner", "blocked", "invisible", "privacy", "self", "revoked" })
        {
            using var identities = new Handler { Viewer = mode == "self" ? Subject : "scm-v1:" + new string('b', 64) };
            using var identityTransport = new SocialIdentityHandler(identities);
            using var host = Host(identityTransport);
            using var socialHandler = new SocialHandler(mode);
            using var friends = new FriendsReader(new("https://social.invalid/"), socialHandler);
            typeof(ScmAccountBridgeHost).GetField("_friends", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(host, friends);
            using var runtime = new AccountBridgeRuntime(host);
            var page = (await runtime.DispatchAsync(BridgeEnvelope.Request("officialFleet.getMembers", "social-members", 1, Query, host.CurrentContext!))).Response;
            Check(page.Status == "ok", "Social fixture has a verified member page");
            var reference = page.Payload.GetProperty("members")[0].GetProperty("profileTargetRef").GetString()!;
            // Ships call the same RememberFleetProfileTargets seam with the verified
            // owner identity. Exercise that independent entry too, without raw IDs in Bridge.
            if (mode == "shipOwner")
            {
                var epoch = (long)typeof(ScmAccountBridgeHost).GetField("_fleetNavigationEpoch", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(host)!;
                typeof(ScmAccountBridgeHost).GetMethod("RememberFleetProfileTargets", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(host,
                    [host.CurrentContext!, 1L, "officialFleet:7", epoch,
                        new Dictionary<long, StarBridge.HostRuntime.OfficialFleet.OfficialFleetMemberIdentity> { [101] = new(101, "visible", Subject, "Bridge Pilot") }]);
            }
            if (mode == "revoked") socialHandler.OnRead = () => identities.State = "restricted";
            if (mode == "privacy") identities.State = "restricted";
            var response = (await runtime.DispatchAsync(BridgeEnvelope.Request("users.social", "fleet-social", 1,
                new { schemaVersion = 1, source = "officialFleet", reference, contextRef = "officialFleet:7", query = "Untrusted name" }, host.CurrentContext!))).Response;
            if (mode is "revoked" or "privacy") { Check(response.Status == "error", "A denied or revoked link cannot publish social targets"); continue; }
            Check(response.Status == "ok", mode + ": social read admitted: " + response.Error?.Code);
            var row = response.Payload.GetProperty("results")[0];
            var actions = row.GetProperty("actions").EnumerateArray().Select(a => a.GetString()).ToArray();
            if (mode is "member" or "shipOwner")
                Check(actions.Contains("send") && row.TryGetProperty("chatTargetRef", out _), mode + ": existing add and chat targets");
            if (mode == "blocked") Check(!actions.Contains("send") && !row.TryGetProperty("chatTargetRef", out _), "Blocked peer has no add or chat");
            if (mode == "self") Check(row.GetProperty("relationship").GetString() == "self" && actions.Length == 0 && socialHandler.Reads == 0, "Self has no social actions");
            if (mode == "invisible") Check(!row.GetRawText().Contains("Invisible"), "Hidden presence is not disclosed");
            Check(!response.Payload.GetRawText().Contains(Subject) && !response.Payload.GetRawText().Contains("memberId"), "Business and member IDs stay in Host");
            Check(socialHandler.Writes == 0, "Opening a menu only reads");
        }
    }

    private sealed class SocialIdentityHandler(HttpMessageHandler inner) : HttpMessageHandler
    {
        private readonly HttpMessageInvoker _inner = new(inner, disposeHandler: false);
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            request.RequestUri!.AbsolutePath == "/app-api/starbridge/v1/participants/search"
                ? Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) {
                    Content = System.Net.Http.Json.JsonContent.Create(new { schemaVersion = 1, users = Array.Empty<object>() }) })
                : _inner.SendAsync(request, token);
        protected override void Dispose(bool disposing) { if (disposing) _inner.Dispose(); base.Dispose(disposing); }
    }

    private sealed class SocialHandler(string mode) : HttpMessageHandler
    {
        internal int Reads, Writes;
        internal Action? OnRead;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Reads++;
            if (request.Method != HttpMethod.Get) Writes++;
            OnRead?.Invoke();
            object User(string relation) => new { accountId = Subject, callsign = "Bridge Pilot", gameId = "BridgePilot",
                relationshipState = relation, presence = mode == "invisible" ? "Invisible" : "Offline", lastUpdated = FriendsReaderTests.Now,
                identityUnavailable = mode == "privacy" };
            object[] Empty() => [];
            object body = request.RequestUri!.AbsolutePath.EndsWith("/search", StringComparison.Ordinal)
                ? new { results = new[] { User(mode == "privacy" ? "unknown" : "none") } }
                : new { friends = Empty(), incomingRequests = Empty(), outgoingRequests = Empty(),
                    blockedUsers = mode == "blocked" ? new object[] { new { user = User("blocked"), relationshipUpdatedAt = FriendsReaderTests.Now } } : Empty(), refreshedAt = FriendsReaderTests.Now };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = System.Net.Http.Json.JsonContent.Create(body) });
        }
    }
}

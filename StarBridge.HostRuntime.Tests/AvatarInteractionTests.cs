using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Friends;

internal static class AvatarInteractionTests
{
    internal static async Task Verify()
    {
        using var handler = new Handler();
        using var reader = new FriendsReader(new Uri("https://example.invalid/"), handler);
        var directory = await reader.ReadAsync("token", null, default, "scope");
        var row = directory.Friends.Single();
        Check(reader.ResolveAvatarTarget("friend", row.TargetRef!, "token", "scope") == "peer-id", "opaque friend resolves exact account");
        var social = await reader.ReadAvatarSocialAsync("token", "peer-id", "Peer", "scope", () => {}, default);
        Check(social.Results.Single().ChatTargetRef != null && social.Results.Single().Relationship == "friend", "existing friend actions reused");
        Check(reader.ResolveAvatarTarget("friend", row.TargetRef!, "token", "scope") == "peer-id", "menu refresh cannot retire profile target");
        handler.DirectoryId = "different-account";
        var readsBefore = handler.Reads;
        var command = await reader.ExecuteAsync("token", JsonSerializer.SerializeToElement(new {
            schemaVersion = 1, action = "remove", targetRef = row.TargetRef
        }), default, "scope");
        Check(handler.Reads > readsBefore && command.Error == "targetChanged",
            "original friend card remains valid through avatar read and reaches authoritative preflight");
        handler.DirectoryId = "peer-id";
        social = await reader.ReadAvatarSocialAsync("token", "peer-id", "Peer", "scope", () => {}, default);
        var chat = social.Results.Single().ChatTargetRef!;
        Check(reader.ResolveAvatarTarget("conversation", chat, "token", "scope") == "peer-id", "conversation has authoritative profile target");
        await reader.ReadAsync("token", null, default, "scope");
        Check(reader.ResolveAvatarTarget("conversation", chat, "token", "scope") == "peer-id", "conversation profile survives social refresh");
        var activeReference = (await reader.ReadAsync("token", null, default, "scope")).Friends.Single().TargetRef;
        for (var refresh = 0; refresh < 4100; refresh++) {
            var current = await reader.ReadAsync("token", null, default, "scope");
            var refreshed = current.Friends.Single();
            Check(refreshed.TargetRef != activeReference,
                "directory refresh must replace mutation references");
            Check(refreshed.ChatTargetRef == chat,
                "same authoritative friend retains independent profile read reference");
            activeReference = refreshed.TargetRef;
        }
        Check(reader.ResolveAvatarTarget("conversation", chat, "token", "scope") == "peer-id",
            "an unchanged friend entry must still open the same profile after repeated directory refreshes");
        foreach (var source in new[] { "friend", "conversation" }) {
            try { reader.ResolveAvatarTarget(source, source == "friend" ? activeReference! : chat, "token", "other-scope"); throw new Exception("scope accepted"); }
            catch (AccountBridgeHostException) { }
        }
        handler.DirectoryId = "different-account";
        handler.SearchId = "wrong-same-name";
        social = await reader.ReadAvatarSocialAsync("token", "peer-id", "Peer", "scope", () => {}, default);
        Check(social.Results.Length == 0, "same-name search must never target another account");
        handler.SearchId = "peer-id";
        social = await reader.ReadAvatarSocialAsync("token", "peer-id", "Peer", "scope", () => {}, default);
        Check(social.Results.Single().Actions.Contains("send") && social.Results.Single().ChatTargetRef != null,
            "verified nonfriend can request friendship or open server-guarded conversation");
        Check(reader.ResolveAvatarTarget("conversation", social.Results.Single().ChatTargetRef!, "token", "scope") == "peer-id", "new chat target binds exact account");
        Check(handler.Writes == 0, "opening an avatar never performs a write");
        // Board 12-03: an SCM-only player found by the friends search (Java) but unknown to the Relay
        // search must get the same relationship and actions on their profile.
        var scmId = "scm-v1:" + new string('a', 64);
        handler.DirectoryId = "different-account";
        handler.SearchId = "relay-only";
        var scmSearches = 0;
        Task<FriendsView> ScmSearch(string query, CancellationToken _) {
            scmSearches++;
            return Task.FromResult(new FriendsView(query, null, [], [], [], [],
                [new FriendView("Scm Peer", "scmpeer", "none", null, DateTimeOffset.UtcNow) { AccountId = scmId }]));
        }
        social = await reader.ReadAvatarSocialAsync("token", scmId, "scmpeer", "scope", () => {}, default);
        Check(social.Results.Length == 0, "relay search alone cannot see an SCM-only player");
        social = await reader.ReadAvatarSocialAsync("token", scmId, "scmpeer", "scope", () => {}, default, ScmSearch);
        Check(scmSearches == 1 && social.Results.Single().Actions.Contains("send"),
            "profile uses the friends list's SCM search, so a searchable player can be added there too");
        // Review P2-2: a Relay-only player (rooms, communities) is still found when SCM search misses.
        handler.SearchId = "peer-id";
        Task<FriendsView> EmptyScm(string query, CancellationToken _) =>
            Task.FromResult(new FriendsView(query, null, [], [], [], [], []));
        social = await reader.ReadAvatarSocialAsync("token", "peer-id", "Peer", "scope", () => {}, default, EmptyScm);
        Check(social.Results.Single().Actions.Contains("send"), "relay-only player keeps the Relay search fallback");
        // Review P2-3: a Handle longer than SCM search accepts searches by its first 64 characters.
        var longHandle = new string('h', 100);
        string? scmQuery = null;
        Task<FriendsView> LongScm(string query, CancellationToken _) {
            scmQuery = query;
            if (query.Length > 64) throw new AccountBridgeHostException("friends.invalid_request");
            return Task.FromResult(new FriendsView(query, null, [], [], [], [],
                [new FriendView("Long Peer", longHandle, "none", null, DateTimeOffset.UtcNow) { AccountId = scmId }]));
        }
        social = await reader.ReadAvatarSocialAsync("token", scmId, longHandle, "scope", () => {}, default, LongScm);
        Check(scmQuery?.Length == 64 && social.Results.Single().Actions.Contains("send"),
            "a long Handle is searched within SCM's limit and still found");
    }
    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }
    private sealed class Handler : HttpMessageHandler
    {
        internal string DirectoryId = "peer-id", SearchId = "peer-id";
        internal int Writes;
        internal int Reads;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) {
            if (request.Method != HttpMethod.Get) Writes++;
            else Reads++;
            var bytes = request.RequestUri!.AbsolutePath.EndsWith("/search")
                ? JsonSerializer.SerializeToUtf8Bytes(new { results = new[] { FriendsReaderTests.User(SearchId, "none") } })
                : FriendsReaderTests.Directory(FriendsReaderTests.User(DirectoryId));
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) });
        }
    }
}

using System.Diagnostics;
using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Friends;
using StarBridge.NativeBridge;

internal static class FriendSearchAvatarTests
{
    private const string Query = "Pilot";
    private const string ValidAvatar = "https://cdn.robertsspaceindustries.com/synthetic/avatar.png";
    private const string UpdatedAvatar = "https://cdn.robertsspaceindustries.com/synthetic/updated.png";
    private const string FailingAvatar = "https://cdn.robertsspaceindustries.com/synthetic/failing.png";

    internal static async Task Run()
    {
        var v1 = Parse(1, User('a')).Results.Single();
        Check(v1.Callsign == Query && v1.GameId == "synthetic-pilot" &&
            v1.AvatarSourceUrl is null && v1.AvatarImageData is null, "v1 keeps the existing search projection");

        var valid = Parse(2, User('a', "avatarUrl", ValidAvatar)).Results.Single();
        Check(valid.AvatarSourceUrl == ValidAvatar, "v2 accepts an RSI avatar URL");
        var wire = JsonSerializer.SerializeToElement(valid);
        Check(!wire.TryGetProperty(nameof(FriendView.AvatarSourceUrl), out _), "the source URL stays inside the host");
        Check(Parse(2, User('a')).Results.Single().AvatarSourceUrl is null &&
            Parse(2, User('a', "avatarUrl", null)).Results.Single().AvatarSourceUrl is null,
            "v2 accepts an omitted or null avatar URL");
        Check(Parse(2, User('a', "avatarUrl", "https://example.com/a.png")).Results.Single().AvatarSourceUrl is null,
            "v2 discards addresses outside RSI");
        Reject(2, User('a', "otherField", ValidAvatar));
        Reject(2, User('a', "avatarUrl", 42));
        Reject(1, User('a', "avatarUrl", ValidAvatar));

        await SearchDeadlineIsRetryable();
        await CallerCancellationPropagates();
        await DownloadAndCache();
        await SkipAvatarsAfterCutoff();
        await DropOversizedAvatar();
        TrimNonPagedSearchAvatars();
    }

    private static async Task SearchDeadlineIsRetryable()
    {
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), new RelayHandler());
        var started = Stopwatch.GetTimestamp() - 59 * Stopwatch.Frequency / 10;
        try {
            await reader.ReadScmSearchAsync("synthetic-a", Query, WaitForSearchCancellation, default, "", () => { },
                searchStartedAt: started).WaitAsync(TimeSpan.FromSeconds(2));
        } catch (AccountBridgeHostException error) when (error.Code == "friends.read_transient" && error.Retryable) {
            return;
        }
        throw new Exception("An expired search must return a retryable friends.read_transient error");
    }

    private static async Task CallerCancellationPropagates()
    {
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), new RelayHandler());
        using var caller = new CancellationTokenSource();
        var pending = reader.ReadScmSearchAsync("synthetic-a", Query, WaitForSearchCancellation, caller.Token, "", () => { });
        caller.Cancel();
        try {
            await pending.WaitAsync(TimeSpan.FromSeconds(2));
        } catch (OperationCanceledException) {
            return;
        }
        throw new Exception("Caller cancellation must propagate as OperationCanceledException");
    }

    private static async Task<FriendsView> WaitForSearchCancellation(string query, CancellationToken token)
    {
        await Task.Delay(Timeout.InfiniteTimeSpan, token);
        throw new InvalidOperationException("The synthetic search must be canceled");
    }

    private static async Task DownloadAndCache()
    {
        var png = CommunityImageFixtures.Png();
        var expectedImage = "data:image/png;base64," + Convert.ToBase64String(png);
        var successfulDownloads = 0;
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), new RelayHandler(),
            rsiAvatarDownload: (uri, _) => {
                if (uri.AbsoluteUri == FailingAvatar) throw new HttpRequestException("Synthetic avatar download failure");
                Check(uri.AbsoluteUri is ValidAvatar or UpdatedAvatar, "only an allowed avatar is downloaded");
                Interlocked.Increment(ref successfulDownloads);
                return Task.FromResult<byte[]?>(png);
            });

        Task<FriendsView> Read(string owner = "synthetic-a", string source = ValidAvatar) =>
            reader.ReadScmSearchAsync(owner, Query, (_, _) => Task.FromResult(Parse(2,
                User('a', "avatarUrl", source), User('b', "avatarUrl", FailingAvatar))), default, "", () => { });

        var first = await Read();
        Check(first.Results.Length == 2 && first.Results[0].AvatarImageData == expectedImage &&
            first.Results[1].AvatarImageData is null && successfulDownloads == 1,
            "one failed download leaves a usable search response and the other image");
        var second = await Read();
        Check(second.Results[0].AvatarImageData == expectedImage && successfulDownloads == 1,
            "the same account reuses its cached image on the next search");
        var otherOwner = await Read("synthetic-b");
        Check(otherOwner.Results[0].AvatarImageData == expectedImage && successfulDownloads == 2,
            "a different owner downloads the same target's avatar again");
        var updated = await Read("synthetic-b", UpdatedAvatar);
        Check(updated.Results[0].AvatarImageData == expectedImage && successfulDownloads == 3,
            "a changed source URL downloads the avatar again");
        reader.ClearSearchAvatars();
        var afterClear = await Read();
        Check(afterClear.Results[0].AvatarImageData == expectedImage && successfulDownloads == 4,
            "clearing account state removes previously cached avatars");
    }

    private static async Task SkipAvatarsAfterCutoff()
    {
        var downloads = 0;
        var started = Stopwatch.GetTimestamp() - 5 * Stopwatch.Frequency;
        var relay = new RelayHandler(async token => {
            var remaining = TimeSpan.FromSeconds(8.1) - Stopwatch.GetElapsedTime(started);
            if (remaining > TimeSpan.Zero) await Task.Delay(remaining, token);
        });
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), relay,
            rsiAvatarDownload: (_, _) => {
                Interlocked.Increment(ref downloads);
                return Task.FromResult<byte[]?>(CommunityImageFixtures.Png());
            });
        var found = Parse(2, User('a', "avatarUrl", ValidAvatar));
        var view = await reader.ReadScmSearchAsync("synthetic-a", Query, (_, _) => Task.FromResult(found),
            default, "", () => { }, searchStartedAt: started);
        var row = view.Results.Single();
        Check(row.AccountId == found.Results.Single().AccountId && row.AvatarImageData is null && downloads == 0,
            "finishing the relationship read after the eight-second cutoff skips downloading the avatar");
    }

    private static async Task DropOversizedAvatar()
    {
        // Seven application segments grow a valid small JPEG without changing its dimensions.
        var jpeg = CommunityImageFixtures.Jpeg();
        var segment = new byte[ushort.MaxValue + 2];
        segment[0] = 0xff;
        segment[1] = 0xef; // APP15
        segment[2] = segment[3] = 0xff; // Segment length including these two bytes.
        using var image = new MemoryStream();
        image.Write(jpeg.AsSpan(0, 2));
        for (var i = 0; i < 7; i++) image.Write(segment);
        image.Write(jpeg.AsSpan(2));
        var bytes = image.ToArray();
        var found = Parse(2, User('a', "avatarUrl", ValidAvatar));
        var original = found.Results.Single();
        var data = RsiAvatarImage.ToImageData(bytes);
        Check(data is not null && JsonSerializer.SerializeToUtf8Bytes(original with { AvatarImageData = data },
            BridgeProtocol.JsonOptions).Length > BridgeProtocol.MaximumFrameBytes / 2,
            "the JPEG passes avatar validation and exceeds the serialized row budget");

        var downloads = 0;
        using var reader = new FriendsReader(new Uri("https://relay.example.test/"), new RelayHandler(),
            rsiAvatarDownload: (_, _) => {
                Interlocked.Increment(ref downloads);
                return Task.FromResult<byte[]?>(bytes);
            });
        Task<FriendsView> Read() => reader.ReadScmSearchAsync("synthetic-a", Query,
            (_, _) => Task.FromResult(found), default, "", () => { });
        var first = (await Read()).Results.Single();
        var second = (await Read()).Results.Single();
        Check(first.AccountId == original.AccountId && first.AvatarImageData is null &&
            second.AccountId == original.AccountId && second.AvatarImageData is null && downloads == 2,
            "an oversized avatar is omitted without dropping the row or caching the image");
    }

    private static void TrimNonPagedSearchAvatars()
    {
        var found = Parse(1, User('a'), User('b'), User('c'));
        static string Avatar(int length) => "data:image/png;base64," + new string('A', length);
        var view = found with
        {
            Friends = [found.Results[0] with { AvatarImageData = Avatar(40) }],
            Incoming = [found.Results[1] with { AvatarImageData = Avatar(40) }],
            Results = [
                found.Results[0] with { AvatarImageData = Avatar(320), TargetRef = "first" },
                found.Results[1] with { AvatarImageData = Avatar(360), TargetRef = "second" },
                found.Results[2] with { AvatarImageData = Avatar(340), TargetRef = "third" }
            ]
        };
        var request = BridgeEnvelope.Request(AccountBridgeRequestNames.ReadFriends, "search-frame", 1);
        var response = BridgeEnvelope.Response(request, view);
        static int Size(BridgeEnvelope envelope) =>
            JsonSerializer.SerializeToUtf8Bytes(envelope, BridgeProtocol.JsonOptions).Length;
        // The payload fits exactly, but the complete response is over budget.
        var limit = JsonSerializer.SerializeToUtf8Bytes(response.Payload, BridgeProtocol.JsonOptions).Length;
        Check(Size(response) > limit, "the response envelope adds bytes beyond the payload budget");
        var trimmed = AccountBridgeRuntime.TrimFriendsAvatarsToFrame(request, response, limit);
        var results = trimmed.Payload.GetProperty("results");
        Check(Size(trimmed) <= limit && results.GetArrayLength() == 3 &&
            results.EnumerateArray().Select(row => row.GetProperty("targetRef").GetString())
                .SequenceEqual(new[] { "first", "second", "third" }),
            "the trimmed envelope fits and retains all search rows in order");
        Check(results[0].GetProperty("avatarImageData").GetString() == Avatar(320) &&
            !results[1].TryGetProperty("avatarImageData", out _) &&
            results[2].GetProperty("avatarImageData").GetString() == Avatar(340),
            "only the largest search avatar is removed when one removal is enough");
        Check(JsonNode.DeepEquals(JsonNode.Parse(trimmed.Payload.GetProperty("friends").GetRawText()),
                JsonNode.Parse(response.Payload.GetProperty("friends").GetRawText())) &&
            JsonNode.DeepEquals(JsonNode.Parse(trimmed.Payload.GetProperty("incoming").GetRawText()),
                JsonNode.Parse(response.Payload.GetProperty("incoming").GetRawText())),
            "other groups keep their rows and avatars");
        Check(ReferenceEquals(AccountBridgeRuntime.TrimFriendsAvatarsToFrame(request, response, Size(response)), response),
            "an envelope that fits is returned as-is");

        var largeResponse = BridgeEnvelope.Response(request, view with
        {
            Friends = [
                found.Results[0] with { AvatarImageData = Avatar(600 * 1024), TargetRef = "friend-first" },
                found.Results[1] with { AvatarImageData = Avatar(601 * 1024), TargetRef = "friend-second" }
            ],
            Outgoing = [found.Results[2] with { AvatarImageData = Avatar(40) }]
        });
        var frameBudget = BridgeProtocol.MaximumFrameBytes * 3 / 4;
        var expected = JsonNode.Parse(largeResponse.Payload.GetRawText())!.AsObject();
        foreach (var row in expected["results"]!.AsArray().OfType<JsonObject>())
            row.Remove("avatarImageData");
        Check(Size(largeResponse with { Payload = JsonSerializer.SerializeToElement(expected, BridgeProtocol.JsonOptions) }) > frameBudget,
            "the directory avatars still exceed the budget after all search avatars are removed");
        expected["friends"]![1]!.AsObject().Remove("avatarImageData");
        var trimmedDirectory = AccountBridgeRuntime.TrimFriendsAvatarsToFrame(request, largeResponse, frameBudget);
        Check(trimmedDirectory.Status == BridgeResponseStatuses.Ok && Size(trimmedDirectory) <= frameBudget &&
            JsonNode.DeepEquals(JsonNode.Parse(trimmedDirectory.Payload.GetRawText()), expected),
            "trimming continues with the largest directory avatar and keeps all groups and rows in order");

        var error = AccountBridgeRuntime.TrimFriendsAvatarsToFrame(request, response, 1);
        Check(error.Status == BridgeResponseStatuses.Error &&
            error.Error is { Code: "friends.snapshot_too_large", Retryable: true } &&
            error.CorrelationId == request.CorrelationId && Size(error) <= BridgeProtocol.MaximumFrameBytes,
            "a snapshot that remains too large without avatars returns a retryable error that fits the frame");
    }

    private static Dictionary<string, object?> User(char id, string? extraKey = null, object? extraValue = null)
    {
        var row = new Dictionary<string, object?> {
            ["businessSubjectId"] = "scm-v1:" + new string(id, 64),
            ["callSign"] = Query,
            ["handle"] = "synthetic-pilot"
        };
        if (extraKey is not null) row.Add(extraKey, extraValue);
        return row;
    }

    private static FriendsView Parse(int version, params object[] users) =>
        FriendsReader.ParseScmSearch(JsonSerializer.SerializeToUtf8Bytes(new { schemaVersion = version, users }), Query);

    private static void Reject(int version, object user)
    {
        try { Parse(version, user); }
        catch (AccountBridgeHostException error) when (error.Code == "friends.data_invalid") { return; }
        throw new Exception("Unexpected search field was accepted");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }

    private sealed class RelayHandler(Func<CancellationToken, Task>? beforeRelationships = null) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/api/friends/relationships" && beforeRelationships is not null)
                await beforeRelationships(cancellationToken);
            return path switch {
                "/api/friends" => new HttpResponseMessage(HttpStatusCode.OK) {
                    Content = new StringContent("""
                        {"friends":[],"incomingRequests":[],"outgoingRequests":[],"blockedUsers":[],
                         "refreshedAt":"2026-12-03T00:00:00Z"}
                        """)
                },
                "/api/friends/relationships" => new HttpResponseMessage(HttpStatusCode.NotFound),
                _ => throw new InvalidOperationException("Unexpected synthetic relay request")
            };
        }
    }
}

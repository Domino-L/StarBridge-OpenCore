using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;

internal static class CommunityMemberAvatarsTests
{
    private const int BridgeMessageLimit = 1024 * 1024;

    internal static async Task Verify()
    {
        await LegacyBatch();
        await ModernConcurrency();
        await Rejections();
        await ItemOutcomes();
        await Denied();
        await LeaveDuringRead();
        await LargePictures();
        await SlowPicture();
    }

    internal static async Task LegacyBatch()
    {
        var withdrawn = false;
        var duplicate = false;
        var snapshots = 0;
        using var handler = new Handler((request, _) =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/api/fleets/membership") return Task.FromResult(Json(new { fleetCode = "A" }));
            if (path != "/api/fleets") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            Interlocked.Increment(ref snapshots);
            var rows = Enumerable.Range(0, 20).Select(i => LegacyMember(i, withdrawn && i == 3 ? null :
                i == 4 ? "data:image/png;base64,%%%" : Convert.ToBase64String(Picture(i, 64)))).ToList();
            if (duplicate) rows.Add(LegacyMember(5, null));
            return Task.FromResult(Json(new[] { new { code = "A", name = "Organization A", totalMembers = rows.Count,
                description = "", type = "", language = "", activeTime = "", lastUpdated = "2026-09-10T00:00:00Z", members = rows } }));
        });
        using var client = new CommunityClient(new Uri("https://relay.invalid"), handler);
        var directory = await client.ReadWpfS2Async("bearer", new("mine", "", null, null), "scope", "account-0", default);
        var target = directory.Items[0].TargetRef;
        var refs = MemberRefs(await client.ReadWorkspaceAsync("bearer", Query(target), "scope", default));
        Check(refs.Length == 20, "Fixture fills one page");
        snapshots = 0;
        handler.Calls.Clear();
        var result = await Batch(client, target, refs);
        Check(snapshots == 1 && handler.Calls.Count == 2, "Twenty legacy portraits need one membership read");
        Check(Status(result, 4) == "failed" && Enumerable.Range(0, 20).Where(i => i != 4).All(i => Status(result, i) == "ok"),
            "One broken legacy picture fails alone");
        Check(Bytes(result, 7).SequenceEqual(Picture(7, 64)) && Item(result, 7).GetProperty("version").GetString() == Hash(Picture(7, 64)),
            "Every person keeps their own picture and its content version");
        Check(!result.GetRawText().Contains("account-", StringComparison.Ordinal), "Raw account IDs never cross the Bridge");
        withdrawn = true;
        Check(Status(await Batch(client, target, refs), 3) == "none", "A withdrawn or hidden picture is reported absent on the next batch");
        duplicate = true;
        await Error(() => Read(client, target, refs), "communities.refreshRequired");
    }

    internal static async Task ModernConcurrency()
    {
        using var f = new Fixture(20);
        var refs = await f.Members();
        var gate = new TaskCompletionSource();
        int active = 0, peak = 0;
        f.Media = async (id, _, token) =>
        {
            var current = Interlocked.Increment(ref active);
            lock (gate) peak = Math.Max(peak, current);
            try { await gate.Task.WaitAsync(token); return Whole(id, Picture(Index(id), 64)); }
            finally { Interlocked.Decrement(ref active); }
        };
        var first = Read(f.Client, f.Target, refs);
        var second = Read(f.Client, f.Target, refs);
        await CelebrationTestClock.Until(() => Volatile.Read(ref active) == 4);
        await Task.Delay(20);
        Check(Volatile.Read(ref active) == 4, "Two batches share four relay reads");
        gate.SetResult();
        foreach (var result in new[] { ToJson(await first), ToJson(await second) })
        {
            Check(Enumerable.Range(0, 20).All(i => Status(result, i) == "ok" && Bytes(result, i).SequenceEqual(Picture(i, 64))),
                "Answers keep request order and identity");
            Check(!result.GetRawText().Contains("account:", StringComparison.Ordinal), "Relay member IDs never cross the Bridge");
        }
        Check(peak == 4 && f.MediaCalls == 40, "Every person is read once per batch, never more than four at a time");
    }

    internal static async Task Rejections()
    {
        var clock = new CelebrationTestClock();
        using var f = new Fixture(20, clock);
        var refs = await f.Members();
        var otherOrganization = MemberRefs(await f.Client.ReadWorkspaceAsync("bearer", Query(f.TargetB), "scope", default));
        var other = await f.Client.ReadAsync("bearer", new("mine", "", null, null), "other", default);
        var calls = f.Handler.Calls.Count;
        foreach (var bad in new object[]
        {
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = refs.Append(new string('a', 32)).ToArray() },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = new[] { refs[0], refs[0] } },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = Array.Empty<string>() },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = new[] { "short" } },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = new[] { 1 } },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = "text" },
            new { schemaVersion = 1, targetRef = f.Target },
            new { schemaVersion = 1, targetRef = f.Target, memberRefs = refs, memberId = "account:0" }
        }) await Error(() => f.Client.ReadMemberAvatarsAsync("bearer", ToJson(bad), "scope", default), "communities.dataInvalid");
        await Error(() => Read(f.Client, f.Target, [refs[0], otherOrganization[1]]), "communities.refreshRequired");
        await Error(() => Read(f.Client, f.TargetB, [refs[0]]), "communities.refreshRequired");
        await Error(() => Read(f.Client, f.Target, [refs[0], new string('a', 32)]), "communities.refreshRequired");
        await Error(() => Read(f.Client, f.Target, [refs[0]], "other"), "communities.refreshRequired");
        await Error(() => Read(f.Client, other.Items[0].TargetRef, [refs[0]], "other"), "communities.refreshRequired");
        clock.Advance(TimeSpan.FromMinutes(6));
        await Error(() => Read(f.Client, f.Target, [refs[0]]), "communities.refreshRequired");
        Check(f.Handler.Calls.Count == calls, "Malformed, foreign and expired references never reach HTTP");
    }

    internal static async Task ItemOutcomes()
    {
        using var f = new Fixture(8);
        var refs = await f.Members();
        f.Media = (id, offset, _) => Task.FromResult(Index(id) switch
        {
            1 => new HttpResponseMessage(HttpStatusCode.NotFound),
            2 => new HttpResponseMessage(HttpStatusCode.InternalServerError),
            3 => new HttpResponseMessage(HttpStatusCode.Conflict),
            4 => Chunk(id, Picture(4, 64), 0, new string('b', 64)),
            5 => Whole("account:0", Picture(5, 64)),
            6 => Chunk(id, Picture(6, 400 * 1024), offset),
            _ => Whole(id, Picture(Index(id), 64))
        });
        var result = await Batch(f.Client, f.Target, refs);
        Check(Enumerable.Range(0, 8).Select(i => Status(result, i))
            .SequenceEqual(["ok", "none", "failed", "failed", "failed", "failed", "ok", "ok"]),
            "Missing, broken and mismatched pictures stay with their own row");
        Check(Bytes(result, 6).SequenceEqual(Picture(6, 400 * 1024)), "A picture in several chunks arrives whole");
        Check(!Item(result, 1).TryGetProperty("data", out _) && !Item(result, 2).TryGetProperty("version", out _),
            "Rows without a picture carry their status only");
    }

    internal static async Task Denied()
    {
        foreach (var (status, code) in new[]
        {
            (HttpStatusCode.Unauthorized, "communities.identityUnavailable"), (HttpStatusCode.Forbidden, "communities.notAllowed")
        })
        {
            using var f = new Fixture(20);
            var refs = await f.Members();
            var cancelled = 0;
            f.Media = async (id, _, token) =>
            {
                if (Index(id) == 0) return Whole(id, Picture(0, 64));
                if (Index(id) == 2) { await Task.Yield(); return new(status); }
                try { await Task.Delay(Timeout.Infinite, token); }
                finally { Interlocked.Increment(ref cancelled); }
                throw new InvalidOperationException("unreachable");
            };
            await Error(() => Read(f.Client, f.Target, refs), code);
            Check(f.MediaCalls <= 6 && cancelled == f.MediaCalls - 2, "A denied batch cancels its peers and starts no further read");
        }
    }

    internal static async Task LeaveDuringRead()
    {
        foreach (var dispose in new[] { false, true })
        {
            using var f = new Fixture(3);
            var refs = await f.Members();
            var gate = new TaskCompletionSource();
            f.Media = async (id, _, _) => { await gate.Task; return Whole(id, Picture(Index(id), 64)); };
            var pending = Read(f.Client, f.Target, refs);
            await CelebrationTestClock.Until(() => f.MediaCalls == 3);
            if (dispose) f.Client.Dispose();
            else
            {
                var left = await f.Client.ExecuteAsync("bearer", ToJson(new { schemaVersion = 1, action = "leave", targetRef = f.Target }),
                    "scope", () => { }, default);
                Check(left.Status == "accepted", "Fixture leaves the organization");
            }
            gate.SetResult();
            await Error(() => pending, "communities.refreshRequired");
        }
    }

    internal static async Task LargePictures()
    {
        using var f = new Fixture(20);
        var refs = await f.Members();
        f.Media = (id, offset, _) => Task.FromResult(Chunk(id, Picture(Index(id), 512 * 1024), offset));
        var left = refs.ToList();
        var rounds = 0;
        while (left.Count > 0)
        {
            Check(++rounds <= 20, "Every batch makes progress");
            var result = await Batch(f.Client, f.Target, left.ToArray());
            Check(result.GetRawText().Length < BridgeMessageLimit - 4096, "One answer fits the Bridge message");
            var done = new List<string>();
            for (var i = 0; i < left.Count; i++)
            {
                if (Status(result, i) == "later") continue;
                Check(Status(result, i) == "ok" && Bytes(result, i).SequenceEqual(Picture(Array.IndexOf(refs, left[i]), 512 * 1024)),
                    "Large pictures stay intact");
                done.Add(left[i]);
            }
            left.RemoveAll(done.Contains);
        }
    }

    internal static async Task SlowPicture()
    {
        var clock = new CelebrationTestClock();
        using var f = new Fixture(20, clock);
        var refs = await f.Members();
        int stuck = 0, released = 0;
        f.Media = async (id, _, token) =>
        {
            if (Index(id) != 5) return Whole(id, Picture(Index(id), 64));
            Interlocked.Increment(ref stuck);
            try { await Task.Delay(Timeout.Infinite, token); }
            finally { Interlocked.Increment(ref released); }
            throw new InvalidOperationException("unreachable");
        };
        var pending = Read(f.Client, f.Target, refs);
        await CelebrationTestClock.Until(() => stuck == 1 && f.MediaCalls == 20 && clock.Waiting(TimeSpan.FromSeconds(3)));
        await Task.Delay(20);
        Check(!pending.IsCompleted, "The batch waits its full budget for a slow picture");
        clock.Advance(TimeSpan.FromSeconds(3));
        var result = ToJson(await pending);
        Check(Status(result, 5) == "later" && Enumerable.Range(0, 20).Where(i => i != 5).All(i => Status(result, i) == "ok"),
            "One slow picture is postponed without holding the others");
        Check(released == 1, "The abandoned read ended before the answer");

        // Nothing answered yet: a slow relay still gets time for its first picture.
        var gate = new TaskCompletionSource();
        f.Media = async (id, _, token) => { await gate.Task.WaitAsync(token); return Whole(id, Picture(Index(id), 64)); };
        pending = Read(f.Client, f.Target, [refs[0]]);
        await CelebrationTestClock.Until(() => f.MediaCalls == 21 && clock.Waiting(TimeSpan.FromSeconds(3)));
        clock.Advance(TimeSpan.FromSeconds(3));
        await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(7)));
        Check(!pending.IsCompleted, "A batch without any answer keeps waiting for the first one");
        gate.SetResult();
        Check(Status(ToJson(await pending), 0) == "ok", "The late first picture still arrives");

        f.Media = async (_, _, token) => { await Task.Delay(Timeout.Infinite, token); return new(HttpStatusCode.OK); };
        pending = Read(f.Client, f.Target, [refs[0]]);
        await CelebrationTestClock.Until(() => f.MediaCalls == 22 && clock.Waiting(TimeSpan.FromSeconds(3)));
        clock.Advance(TimeSpan.FromSeconds(3));
        await CelebrationTestClock.Until(() => clock.Waiting(TimeSpan.FromSeconds(7)));
        clock.Advance(TimeSpan.FromSeconds(7));
        Check(Status(ToJson(await pending), 0) == "later", "The wait for a first answer is bounded too");
    }

    private static object LegacyMember(int index, string? avatar) => new
    {
        accountId = "account-" + index, gameName = "", callsign = "Member " + index, roleTitle = "成员", online = false,
        liveStatus = "Offline", ship = (string?)null, location = (string?)null, lastUpdated = "2026-09-10T00:00:00Z", avatarImageData = avatar
    };

    // A PNG signature followed by bytes that differ per person.
    private static byte[] Picture(int index, int size)
    {
        var bytes = new byte[size];
        new Random(index).NextBytes(bytes);
        new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 }.CopyTo(bytes, 0);
        return bytes;
    }
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    private static int Index(string memberId) => int.Parse(memberId["account:".Length..], System.Globalization.CultureInfo.InvariantCulture);
    private static HttpResponseMessage Whole(string memberId, byte[] bytes) => Chunk(memberId, bytes, 0);
    private static HttpResponseMessage Chunk(string memberId, byte[] bytes, int offset, string? version = null)
    {
        var count = Math.Min(192 * 1024, bytes.Length - offset);
        return Json(new
        {
            schemaVersion = 1, kind = "avatar", memberId, version = version ?? Hash(bytes), mimeType = "image/png", totalBytes = bytes.Length,
            offset, next = offset + count < bytes.Length ? (int?)(offset + count) : null, data = Convert.ToBase64String(bytes, offset, count)
        });
    }

    private static Task<object> Read(CommunityClient client, string target, string[] refs, string scope = "scope") =>
        client.ReadMemberAvatarsAsync("bearer", ToJson(new { schemaVersion = 1, targetRef = target, memberRefs = refs }), scope, default);
    private static async Task<JsonElement> Batch(CommunityClient client, string target, string[] refs)
    {
        var result = ToJson(await Read(client, target, refs));
        Check(result.GetProperty("schemaVersion").GetInt32() == 1 && result.GetProperty("targetRef").GetString() == target &&
            result.GetProperty("items").EnumerateArray().Select(row => row.GetProperty("memberRef").GetString()).SequenceEqual(refs),
            "Answers match the request in count and order");
        return result;
    }
    private static JsonElement ToJson(object value) => JsonSerializer.SerializeToElement(value);
    private static JsonElement Item(JsonElement result, int index) => result.GetProperty("items")[index];
    private static string? Status(JsonElement result, int index) => Item(result, index).GetProperty("status").GetString();
    private static byte[] Bytes(JsonElement result, int index) => Item(result, index).GetProperty("data").GetBytesFromBase64();
    private static JsonElement Query(string targetRef) => ToJson(new { schemaVersion = 1, targetRef, query = "", offset = 0 });
    private static string[] MemberRefs(object workspace) => ToJson(workspace).GetProperty("members").EnumerateArray()
        .Select(row => row.GetProperty("memberRef").GetString()!).ToArray();
    private static HttpResponseMessage Json(object value) => new(HttpStatusCode.OK) { Content = JsonContent.Create(value) };
    private static void Check(bool value, string message) { if (!value) throw new InvalidOperationException(message); }
    private static async Task Error(Func<Task<object>> read, string code)
    {
        try { await read(); }
        catch (AccountBridgeHostException error) when (error.Code == code) { return; }
        throw new InvalidOperationException("Expected " + code);
    }

    private sealed class Fixture : IDisposable
    {
        internal readonly Handler Handler;
        internal readonly CommunityClient Client;
        internal readonly string Target, TargetB;
        internal Func<string, int, CancellationToken, Task<HttpResponseMessage>> Media =
            (id, _, _) => Task.FromResult(Whole(id, Picture(Index(id), 64)));
        private int _mediaCalls;
        private bool _left;
        internal int MediaCalls => Volatile.Read(ref _mediaCalls);

        internal Fixture(int members, TimeProvider? clock = null)
        {
            Handler = new(async (request, token) =>
            {
                var query = System.Web.HttpUtility.ParseQueryString(request.RequestUri!.Query);
                switch (request.RequestUri.AbsolutePath)
                {
                    case "/api/fleets/leave": _left = true; return Json(new { });
                    case "/api/fleets/directory":
                        return Json(new
                        {
                            schemaVersion = 1, membershipModelVersion = 2, view = query["view"], query = "", next = (string?)null,
                            items = (query["code"] is { } only ? [only] : new[] { "A", "B" }).Select(code => new { code, name = "Fixture",
                                description = "", language = "", activeTime = "", memberCount = members, relationship = _left ? "none" : "member",
                                joinMode = "direct", actions = new[] { "leave" }, logoImageData = (string?)null })
                        });
                    case "/api/fleets/workspace":
                        var body = CommunityWorkspaceClientTests.Workspace();
                        body["code"] = query["code"];
                        var row = body["members"]![0]!;
                        body["members"] = new JsonArray(Enumerable.Range(0, members).Select(i =>
                        {
                            var member = row.DeepClone();
                            member["memberId"] = "account:" + i;
                            return member;
                        }).ToArray());
                        body["totalCount"] = members;
                        body["matchedCount"] = members;
                        return Json(body);
                    case "/api/fleets/media":
                        Interlocked.Increment(ref _mediaCalls);
                        return await Media(query["memberId"]!, int.Parse(query["offset"]!, System.Globalization.CultureInfo.InvariantCulture), token);
                    default: return new(HttpStatusCode.NotFound);
                }
            });
            Client = new(new Uri("https://community.invalid"), Handler, clock);
            var page = Client.ReadAsync("bearer", new("mine", "", null, null), "scope", default).GetAwaiter().GetResult();
            Target = page.Items[0].TargetRef;
            TargetB = page.Items[1].TargetRef;
        }
        internal async Task<string[]> Members() => MemberRefs(await Client.ReadWorkspaceAsync("bearer", Query(Target), "scope", default));
        public void Dispose() => Client.Dispose();
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        internal readonly System.Collections.Concurrent.ConcurrentQueue<string> Calls = new();
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Calls.Enqueue(request.RequestUri!.AbsolutePath);
            return send(request, token);
        }
    }
}

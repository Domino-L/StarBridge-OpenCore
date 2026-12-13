using System.Net;
using System.Reflection;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

// 0.7.2 G5/G6/G7: received reviews, own reports, own blocklist and unblock. Only display fields
// leave the Host; SCM member ids stay behind an opaque per-process reference.
internal static class MarketplaceRecordsTests
{
    private const string RsiAvatar = "https://robertsspaceindustries.com/media/reviewer.png";
    private const long Viewer = 4242000000000042;
    private const long TradeReviewer = 5550000000000005;
    private const long ContractReviewer = 6660000000000006;
    private const long OtherMember = 7770000000000007;
    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception("FAIL " + message);
    }

    private sealed class Handler : HttpMessageHandler
    {
        internal readonly List<(string Method, string PathAndQuery, string? Body)> Requests = [];
        internal bool DistinctReviewers, FailReferenceLookup, HangReferenceLookup;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var body = request.Content is null ? null : await request.Content.ReadAsStringAsync(token);
            var path = request.RequestUri!.PathAndQuery;
            Requests.Add((request.Method.Method, path, body));
            if (path == "/app-api/member/user/get" && FailReferenceLookup && Requests.Count(r => r.PathAndQuery == path) > 1)
                throw new InvalidOperationException("Synthetic reference preparation failure");
            if (path == "/app-api/member/user/get" && HangReferenceLookup && Requests.Count(r => r.PathAndQuery == path) > 1)
                await Task.Delay(Timeout.Infinite, token);
            if (path == "/app-api/starbridge/v1/personal-profile/visitor/scm-member")
                return new HttpResponseMessage(HttpStatusCode.NotFound);
            object data = request.RequestUri.AbsolutePath switch
            {
                "/app-api/member/user/get" => new { id = Viewer, nickname = "Self", userMobile = "QQ 1" },
                "/app-api/sc/order-reviews/page" => new { total = 2, list = new object[] {
                    new { reviewerId = Viewer, reviewerType = 0, creator = "5550000000000005", userId = OtherMember, reviewerName = "Aster", reviewerAvatar = RsiAvatar, rating = 5, content = "快", createTime = 1760000000000 },
                    new { reviewerId = 78, reviewerType = 1, creator = "fixture", reviewerName = "", reviewerAvatar = "https://fixture.invalid/a.png", rating = 4, content = "", createTime = 1760000000001 } } },
                "/app-api/trade/contract/review-page" => new { total = 1, list = new object[] {
                    new { id = 3, contractId = 4, participantId = 5, reviewerId = DistinctReviewers ? ContractReviewer : TradeReviewer, revieweeId = Viewer,
                        creator = OtherMember.ToString(), userId = OtherMember,
                        reviewerName = "P***t", reviewerAvatar = RsiAvatar, rating = 5, comment = "准时", contractTitle = "护航",
                        sourceType = "contract", sourceLabel = "合约评价", createTime = 1760000000002 } } },
                "/app-api/trade/order-report/my-list" => new { total = 1, list = new object[] {
                    new { id = 9, transactionNumber = "TX9", reportedUserId = 55, reportedUserNickname = "Raider", reportTypeName = "欺诈", reportContent = "收款后拉黑", reportEvidence = "https://cdn/e.png", handleStatusName = "已处理", handleResult = "已封禁", handler = "admin", createTime = "2026-10-09" } } },
                "/app-api/member/user-blacklist/my-list" => new { total = 1, list = new object[] {
                    new { id = 3, blockedUserId = 5550000000000005, blockedUserNickname = "Dodger", blockedUserAvatar = "https://cdn/d.png", reason = "多次爽约", status = 1, createTime = 1760000000002 } } },
                "/app-api/member/user-blacklist/remove" => true,
                _ => throw new Exception("Unexpected route " + path),
            };
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(new { code = 0, data })) };
        }
    }

    private sealed class Vault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string key) => null;
        public void SaveRefreshToken(string key, string token) { }
        public void DeleteRefreshToken(string key) { }
    }

    internal static async Task Run()
    {
        var handler = new Handler();
        var uri = new Uri("https://fixture.invalid/");
        var client = new OAuthPkceClient(new ScmHttpClient(handler), new Vault(), new("fixture", uri, uri, uri, "desktop", "starbridge-api", "", "/callback"));
        var session = new ScmOAuthSession("fixture", "opaque", "Fixture", "synthetic", DateTimeOffset.UtcNow.AddHours(1),
            ["profile.read", "trade.read", "blocklist.read", "blocklist.write"]);
        async Task<JsonElement> Call(object input, ScmOAuthSession? as_ = null) =>
            BridgePayload.From((await client.MarketplaceRecordsAsync(as_ ?? session, BridgePayload.From(input), () => true, default)).Data);

        var reviews = await Call(new { schemaVersion = 1, operation = "reviews" });
        Check(handler.Requests.Any(r => r.PathAndQuery.StartsWith("/app-api/sc/order-reviews/page?reviewerId=4242000000000042&", StringComparison.Ordinal)),
            "reviews about me are read with my own SCM id, resolved by the Host");
        var review = reviews.GetProperty("rows")[0];
        Check(review.GetProperty("reviewer").GetString() == "Aster" && review.GetProperty("avatar").GetString() == RsiAvatar,
            "SCM nickname and validated RSI avatar preserved");
        Check(!review.TryGetProperty("reviewerId", out _) && !review.TryGetProperty("creator", out _), "reviewer identity stays in the Host");
        var anonymous = reviews.GetProperty("rows")[1];
        Check(!anonymous.TryGetProperty("reviewer", out _) &&
            !anonymous.TryGetProperty("avatar", out _), "empty name and non-RSI avatar omitted");
        Check(reviews.GetProperty("total").GetInt64() == 3, "TR6: both totals summed");
        Check(reviews.GetProperty("tradeTotal").GetInt64() == 2 && reviews.GetProperty("contractTotal").GetInt64() == 1,
            "both source totals retained for completeness");
        Check(!review.TryGetProperty("id", out _) && !review.TryGetProperty("transactionId", out _) &&
            !review.TryGetProperty("auditStatus", out _) && review.GetProperty("sourceType").GetString() == "trade",
            "trade review uses actual SCM VO fields");
        var contract = reviews.GetProperty("rows")[2];
        Check(contract.GetProperty("reviewer").GetString() == "P***t" && contract.GetProperty("avatar").GetString() == RsiAvatar,
            "contract review preserves the name supplied by SCM and its RSI avatar");
        Check(contract.GetProperty("sourceType").GetString() == "contract" &&
            contract.GetProperty("contractTitle").GetString() == "护航" && contract.GetProperty("content").GetString() == "准时",
            "contract title and comment projected");
        Check(!contract.TryGetProperty("revieweeId", out _) && !contract.TryGetProperty("participantId", out _),
            "contract review has no private member fields");
        Check(handler.Requests.Any(r => r.PathAndQuery.StartsWith("/app-api/trade/contract/review-page?revieweeId=4242000000000042&")),
            "contract reviews requested about self");
        await Call(new { schemaVersion = 1, operation = "reviews", page = 2 });
        Check(handler.Requests.Count(r => r.PathAndQuery == "/app-api/member/user/get") == 1, "own id read once per owner");

        var reports = await Call(new { schemaVersion = 1, operation = "reports" });
        var report = reports.GetProperty("rows")[0];
        Check(report.GetProperty("reported").GetString() == "R*****r" && report.GetProperty("result").GetString() == "已封禁", "report projected");
        var reportText = report.GetRawText();
        Check(!reportText.Contains("reportedUserId") && !reportText.Contains("admin") && !reportText.Contains("cdn/e.png"),
            "no reported id, handler or evidence URL");

        var blocklist = await Call(new { schemaVersion = 1, operation = "blocklist" });
        var blocked = blocklist.GetProperty("rows")[0];
        var reference = blocked.GetProperty("ref").GetString()!;
        Check(reference.Length == 32 && reference.All(Uri.IsHexDigit) &&
              !blocked.GetRawText().Contains("5550000000000005") && blocked.GetProperty("active").GetBoolean(),
            "blocked user is an opaque reference, never the SCM id");
        var blockedReviews = (await Call(new { operation = "reviews" })).GetProperty("rows");
        Check(!blockedReviews[0].TryGetProperty("avatar", out _) &&
              !blockedReviews[2].TryGetProperty("avatar", out _) &&
              blockedReviews[0].GetProperty("reviewer").GetString() == "Aster", "cached block hides only avatars in both review sources");
        Check(handler.Requests.Count(r => r.PathAndQuery.StartsWith("/app-api/member/user-blacklist/my-list", StringComparison.Ordinal)) == 1,
            "reviews do not fetch blocklist");
        await Call(new { schemaVersion = 1, operation = "unblock", @ref = reference });
        var remove = handler.Requests.Single(r => r.Method == "DELETE");
        Check(remove.PathAndQuery == "/app-api/member/user-blacklist/remove" && remove.Body!.Contains("\"blockedUserId\":5550000000000005"),
            "unblock maps the reference back to the SCM id in a DELETE body");
        var owner = OAuthPkceClient.ChatOwner(session);
        client.BlockReference(owner, 5550000000000005, active: true, seq: 1);
        var unblockedReviews = (await Call(new { operation = "reviews" })).GetProperty("rows");
        Check(unblockedReviews[0].GetProperty("avatar").GetString() == RsiAvatar &&
              unblockedReviews[2].GetProperty("avatar").GetString() == RsiAvatar, "unblock clears avatar suppression even after an older block observation");
        try { await Call(new { schemaVersion = 1, operation = "unblock", @ref = reference }); throw new Exception("FAIL spent reference reused"); }
        catch (AccountBridgeHostException e) when (e.Code == "marketplace.state_changed") { }
        try { await Call(new { schemaVersion = 1, operation = "unblock", @ref = new string('0', 32) }); throw new Exception("FAIL unknown reference accepted"); }
        catch (AccountBridgeHostException e) when (e.Code == "marketplace.state_changed") { }
        var reblocked = (await Call(new { schemaVersion = 1, operation = "blocklist" })).GetProperty("rows")[0];
        var newReference = reblocked.GetProperty("ref").GetString()!;
        Check(reblocked.GetProperty("active").GetBoolean() && newReference.Length == 32 &&
              newReference.All(Uri.IsHexDigit) && newReference != reference,
            "the next block round has a different opaque reference");
        try { await Call(new { schemaVersion = 1, operation = "unblock", @ref = reference }); throw new Exception("FAIL old reference unblocked the next round"); }
        catch (AccountBridgeHostException e) when (e.Code == "marketplace.state_changed") { }
        Check(handler.Requests.Count(r => r.Method == "DELETE") == 1, "replaying the old reference never sends another DELETE");
        var removedAgain = await Call(new { schemaVersion = 1, operation = "unblock", @ref = newReference });
        Check(removedAgain.GetProperty("confirmed").GetBoolean() &&
              removedAgain.GetProperty("ref").GetString() == newReference &&
              handler.Requests.Count(r => r == remove) == 2,
            "the new reference sends one DELETE for the same member");

        var readOnly = session with { Capabilities = ["profile.read", "trade.read", "blocklist.read"] };
        await Call(new { schemaVersion = 1, operation = "blocklist" }, readOnly);
        try { await Call(new { schemaVersion = 1, operation = "unblock", @ref = reference }, readOnly); throw new Exception("FAIL unblock without blocklist.write"); }
        catch (AccountBridgeHostException e) when (e.Code == "marketplace.reauthorize_required") { }
        foreach (var bad in new object[] {
            new { schemaVersion = 1, operation = "delete" },
            new { schemaVersion = 1, operation = "reviews", page = 0 },
            new { schemaVersion = 1, operation = "reviews", reviewerId = 1 },
        })
        {
            try { await Call(bad); throw new Exception("FAIL invalid request accepted"); }
            catch (AccountBridgeHostException e) when (e.Code == "marketplace.invalid_request") { }
        }
        await ReviewProfileReferences();
        Console.WriteLine("PASS marketplace records: reviews about me, reports, blocklist with opaque unblock, scopes, no ids");
    }

    private static async Task ReviewProfileReferences()
    {
        foreach (var (failPreparation, hangPreparation) in new[] { (false, false), (true, false), (true, true) })
        {
            using var handler = new Handler { DistinctReviewers = true,
                FailReferenceLookup = failPreparation && !hangPreparation, HangReferenceLookup = hangPreparation };
            var uri = new Uri("https://fixture.invalid/");
            var client = new OAuthPkceClient(new ScmHttpClient(handler), new Vault(),
                new("fixture", uri, uri, uri, "desktop", "starbridge-api", "", "/callback"));
            var session = new ScmOAuthSession("fixture", "opaque", "Fixture", "synthetic", DateTimeOffset.UtcNow.AddHours(1),
                ["profile.read", "trade.read"]);
            var payload = new { schemaVersion = 1, operation = "reviews" };
            using var host = new ScmAccountBridgeHost(client, new ScmProfileCacheStore(HostDataRoot.CurrentRoot),
                "fixture", () => null, initialSession: session, initialGeneration: 1)
            {
                ReviewReferenceBudget = hangPreparation ? TimeSpan.FromMilliseconds(200) : TimeSpan.FromSeconds(3),
            };
            using var runtime = new AccountBridgeRuntime(host);

            async Task<JsonElement> Reviews()
            {
                var response = (await runtime.DispatchAsync(BridgeEnvelope.Request("marketplace.records",
                    Guid.NewGuid().ToString("N"), host.Generation, payload, host.CurrentContext))).Response;
                Check(response.Status == "ok", "reference availability does not change review read status");
                var serialized = response.Payload.GetRawText();
                foreach (var member in new[] { Viewer, TradeReviewer, ContractReviewer, OtherMember })
                    Check(!serialized.Contains(member.ToString(), StringComparison.Ordinal), "raw member id omitted from the review payload");
                var data = response.Payload.GetProperty("data");
                Check(data.GetProperty("total").GetInt64() == 3, "reviews remain visible on the wire");
                return data.GetProperty("rows");
            }

            var started = DateTimeOffset.UtcNow;
            var rows = await Reviews();
            // A hanging optional lookup gives up within its own short budget instead of the request deadline.
            if (hangPreparation)
                Check(DateTimeOffset.UtcNow - started < TimeSpan.FromSeconds(5), "a hanging reference lookup does not hold back reviews");
            Check(!rows[1].TryGetProperty("traderRef", out _), "invalid creator cannot use another member field as a fallback");
            if (failPreparation)
            {
                Check(rows.EnumerateArray().All(row => !row.TryGetProperty("traderRef", out _)), "failed preparation omits references");
                continue;
            }

            foreach (var (row, member) in new[] { (rows[0], TradeReviewer), (rows[2], ContractReviewer) })
            {
                var reference = row.GetProperty("traderRef").GetString()!;
                Check(reference.Length == 32 && reference.All(Uri.IsHexDigit), "review reference is opaque");
                var target = new { schemaVersion = 1, source = "market", reference };
                try { await host.ReadUserProfileAsync(host.CurrentContext!, BridgePayload.From(target), default); }
                catch (AccountBridgeHostException e) when (e.Code == "profile.visitor_not_visible") { }
                var request = handler.Requests.Last();
                Check(request.Method == "POST" && request.PathAndQuery == "/app-api/starbridge/v1/personal-profile/visitor/scm-member" &&
                    JsonSerializer.Deserialize<JsonElement>(request.Body!).GetProperty("scmUserId").GetInt64() == member,
                    "review reference resolves to the actual author in the existing visitor flow");
            }

            const BindingFlags instancePrivate = BindingFlags.Instance | BindingFlags.NonPublic;
            var hostSessionField = typeof(ScmAccountBridgeHost).GetField("_session", instancePrivate)!;
            var oauthSessionField = typeof(OAuthPkceClient).GetField("_currentSession", instancePrivate)!;
            var activeSession = (ScmOAuthSession)hostSessionField.GetValue(host)!;
            var tradeOnly = activeSession with { Capabilities = ["trade.read"] };
            hostSessionField.SetValue(host, tradeOnly);
            oauthSessionField.SetValue(client, tradeOnly);
            var tradeOnlyRows = await Reviews();
            Check(tradeOnlyRows.EnumerateArray().All(row => !row.TryGetProperty("traderRef", out _)) &&
                tradeOnlyRows[0].GetProperty("avatar").GetString() == RsiAvatar,
                "a cached self ID keeps reviews readable without the optional profile scope");
            hostSessionField.SetValue(host, activeSession);
            oauthSessionField.SetValue(client, activeSession);

            client.BlockReference(OAuthPkceClient.ChatOwner(session), TradeReviewer);
            client.BlockReference(OAuthPkceClient.ChatOwner(session), ContractReviewer);
            var blocked = await Reviews();
            Check(blocked.EnumerateArray().All(row => !row.TryGetProperty("traderRef", out _)) &&
                blocked[0].GetProperty("reviewer").GetString() == "Aster" && blocked[2].GetProperty("reviewer").GetString() == "P***t",
                "blocked reviewers remain visible without links");
            Check(handler.Requests.Count(r => r.PathAndQuery == "/app-api/member/user/get") == 2,
                "the existing viewer lookup is reused after the first reviews read");

        }
    }
}

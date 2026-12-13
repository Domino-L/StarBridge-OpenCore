using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Marketplace;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    // 0.7.2 G5/G6/G7: the member's received reviews, own reports and own blocklist. SCM already
    // grants these routes (blocklist.* and trade.* scopes on master). SCM member ids never reach
    // Flutter: a blocked user is an opaque per-process reference the Host maps back on unblock.
    private readonly object _recordsGate = new();
    private readonly byte[] _blockKey = RandomNumberGenerator.GetBytes(32);
    private const int BlockCacheLimit = 4096;
    private readonly Dictionary<(string Owner, long Member), (bool Active, long Seq, long Round, long LastBlocked)> _blockStates = new();
    private readonly Dictionary<string, (long Member, long Round)> _issuedBlockRefs = new(StringComparer.Ordinal);
    private string? _blockOwner;
    private long _blockObservation;
    private long _blockRoundStart;
    private (string Owner, long Id)? _selfMemberId;

    private long GetSelfMemberId(string owner)
    {
        lock (_recordsGate)
            return _selfMemberId is { } known && known.Owner == owner ? known.Id : 0;
    }

    private long CacheSelfMemberId(string owner, JsonElement profile)
    {
        var self = profile.ValueKind == JsonValueKind.Object &&
            profile.TryGetProperty("id", out var id) && id.ValueKind == JsonValueKind.Number &&
            id.TryGetInt64(out var value) ? value : 0;
        if (self <= 0) throw new AccountBridgeHostException("marketplace.unavailable");
        lock (_recordsGate) _selfMemberId = (owner, self);
        return self;
    }

    private string BlockReferenceKey(string owner, long blockedUserId, long round)
    {
        var input = FormattableString.Invariant($"{owner}\n{blockedUserId}\n{round}");
        var mac = HMACSHA256.HashData(_blockKey, Encoding.UTF8.GetBytes(input));
        return Convert.ToHexString(mac, 0, 16).ToLowerInvariant();
    }

    private void ClearBlockCache()
    {
        lock (_recordsGate)
        {
            _blockStates.Clear();
            _issuedBlockRefs.Clear();
            _blockOwner = null;
            // Exclude in-flight observations and keep references distinct if this owner returns.
            _blockRoundStart = ++_blockObservation;
        }
    }

    private long NextBlockObservation(string owner)
    {
        lock (_recordsGate)
        {
            if (_blockOwner is not null && _blockOwner != owner) ClearBlockCache();
            _blockOwner = owner;
            return ++_blockObservation;
        }
    }

    internal string BlockReference(string owner, long blockedUserId) =>
        BlockReference(owner, blockedUserId, active: true, seq: NextBlockObservation(owner));

    internal string BlockReference(string owner, long blockedUserId, bool active, long seq)
    {
        lock (_recordsGate)
        {
            if (ObserveBlock(owner, blockedUserId, active, seq) && active)
            {
                var round = _blockStates[(owner, blockedUserId)].Round;
                var reference = BlockReferenceKey(owner, blockedUserId, round);
                if (_issuedBlockRefs.ContainsKey(reference) ||
                    (_issuedBlockRefs.Count < BlockCacheLimit && _issuedBlockRefs.TryAdd(reference, (blockedUserId, round))))
                    return reference;
            }
            // Keep the projection opaque even when a stale, inactive or uncached row cannot be used.
            return BlockReferenceKey(owner, blockedUserId, round: -1);
        }
    }

    // Called with _recordsGate held.
    private bool ObserveBlock(string owner, long member, bool active, long seq)
    {
        if (_blockOwner != owner || seq <= _blockRoundStart) return false;
        var key = (owner, member);
        if (_blockStates.TryGetValue(key, out var block))
        {
            if (seq < block.Seq) return false;
            _blockStates[key] = (active, seq, block.Round, active && !block.Active ? seq : block.LastBlocked);
            return true;
        }
        return _blockStates.Count < BlockCacheLimit &&
            _blockStates.TryAdd(key, (active, seq, _blockRoundStart, active ? seq : 0));
    }

    private void ForgetCachedBlock(string owner, long member, long seq)
    {
        lock (_recordsGate) ObserveBlock(owner, member, active: false, seq);
    }

    internal bool IsCachedBlocked(string owner, long member) => CachedBlockStatus(owner, member).Active;

    internal (bool Active, long Version) CachedBlockStatus(string owner, long member)
    {
        if (member <= 0) return default;
        lock (_recordsGate)
            return _blockStates.TryGetValue((owner, member), out var block)
                ? (block.Active, block.LastBlocked) : default;
    }

    internal async Task<(object Data, ScmOAuthSession ActiveSession)> MarketplaceRecordsAsync(
        ScmOAuthSession session, JsonElement input, Func<bool> current, CancellationToken token,
        Func<Task<Func<long, string?>?>>? prepareReviewerReferences = null)
    {
        if (input.ValueKind != JsonValueKind.Object || input.GetRawText().Length > 2048 ||
            input.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "operation" or "page" or "id" or "ref")))
            throw new AccountBridgeHostException("marketplace.invalid_request");
        var op = MarketplaceTradePolicy.Text(input, "operation") ?? "";
        if (op is not ("reviews" or "reports" or "report" or "blocklist" or "unblock"))
            throw new AccountBridgeHostException("marketplace.invalid_request");
        var page = MarketplaceTradePolicy.Number(input, "page") ?? 1;
        if (page is < 1 or > 10000) throw new AccountBridgeHostException("marketplace.invalid_request");
        if (op == "unblock" && !session.Capabilities.Contains("blocklist.write", StringComparer.Ordinal))
            throw new AccountBridgeHostException("marketplace.reauthorize_required");
        var active = await EnsureActiveSessionAsync(session, token);
        if (active.Subject != session.Subject || active.AuthorityId != session.AuthorityId || !current())
            throw new AccountBridgeHostException("marketplace.context_changed");
        var owner = active.AuthorityId + "\n" + active.Subject;
        string[] needed = op switch
        {
            "blocklist" => ["blocklist.read"],
            "unblock" => ["blocklist.write"],
            _ => ["trade.read"],
        };
        if (needed.Any(scope => !active.Capabilities.Contains(scope, StringComparer.Ordinal)))
            throw new AccountBridgeHostException("marketplace.reauthorize_required");

        async Task<JsonElement> Send(HttpMethod method, string path, object? body = null)
        {
            var diagnosticId = ScmAuthDiagnostics.NewCorrelationId();
            var watch = ScmAuthDiagnostics.Start(diagnosticId, "marketplace-records", $"operation={op} method={method.Method}");
            try
            {
                token.ThrowIfCancellationRequested();
                if (!current()) throw new AccountBridgeHostException("marketplace.context_changed");
                using var request = new HttpRequestMessage(method, new Uri(options.ResourceServerBaseUri, "app-api/" + path));
                request.Headers.TryAddWithoutValidation(ScmAuthDiagnostics.CorrelationHeader, diagnosticId);
                if (body is not null) request.Content = System.Net.Http.Json.JsonContent.Create(body);
                // Writes are sent once; an uncertain answer is reconciled by reading the list again.
                using var response = await scmHttpClient.SendAsync(request, active.AccessToken, token);
                var envelope = await (method == HttpMethod.Get ? ReadMarketplaceEnvelopeAsync(response, "marketplace-records", token)
                    : ReadMarketplaceWriteEnvelopeAsync(response, "marketplace-records", token));
                if (envelope.TryGetProperty("code", out var authCode) && authCode.ValueKind == JsonValueKind.Number)
                {
                    if (authCode.GetInt32() == 401) throw new AccountBridgeHostException("marketplace.sign_in_required");
                    if (authCode.GetInt32() == 403) throw new AccountBridgeHostException("marketplace.forbidden");
                }
                if (!envelope.TryGetProperty("code", out var code) || code.GetInt32() != 0)
                    throw new AccountBridgeHostException("marketplace.unavailable");
                var data = envelope.TryGetProperty("data", out var value) ? value.Clone() : default;
                ScmAuthDiagnostics.Completed(diagnosticId, "marketplace-records", watch, $"dataKind={data.ValueKind}");
                return data;
            }
            catch (Exception exception)
            {
                ScmAuthDiagnostics.Failed(diagnosticId, "marketplace-records", watch, exception);
                throw;
            }
        }

        object Page(JsonElement data, Func<JsonElement, object> project) => new
        {
            rows = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("list", out var list) && list.ValueKind == JsonValueKind.Array
                ? list.EnumerateArray().Take(50).Select(project).ToArray()
                : [],
            total = data.ValueKind == JsonValueKind.Object && data.TryGetProperty("total", out var total) && total.ValueKind == JsonValueKind.Number
                ? total.GetInt64() : 0,
        };

        switch (op)
        {
            case "reviews":
            {
                // SCM lists the reviews *about* a member by its own id, which only the Host knows.
                var self = GetSelfMemberId(owner);
                var canReadProfile = active.Capabilities.Contains("profile.read", StringComparer.Ordinal);
                if (self <= 0)
                {
                    if (!canReadProfile) throw new AccountBridgeHostException("marketplace.reauthorize_required");
                    var me = await Send(HttpMethod.Get, "member/user/get");
                    self = CacheSelfMemberId(owner, me);
                }
                var data = await Send(HttpMethod.Get, $"sc/order-reviews/page?reviewerId={self}&pageNo={page}&pageSize=20");
                var contracts = await Send(HttpMethod.Get, $"trade/contract/review-page?revieweeId={self}&pageNo={page}&pageSize=20");
                var reviewerReference = canReadProfile && prepareReviewerReferences is not null
                    ? await prepareReviewerReferences() : null;
                return (MarketplaceRecords.ReviewPage(data, contracts,
                    member => IsCachedBlocked(owner, member), reviewerReference), active);
            }
            case "reports":
                return (Page(await Send(HttpMethod.Get, $"trade/order-report/my-list?pageNo={page}&pageSize=20"), MarketplaceRecords.Report), active);
            case "report":
            {
                var id = MarketplaceTradePolicy.Number(input, "id") ?? 0;
                if (id <= 0) throw new AccountBridgeHostException("marketplace.invalid_request");
                return (MarketplaceRecords.Report(await Send(HttpMethod.Get, $"trade/order-report/get?id={id}")), active);
            }
            case "blocklist":
            {
                var seq = NextBlockObservation(owner);
                var data = await Send(HttpMethod.Get, $"member/user-blacklist/my-list?pageNo={page}&pageSize=20");
                return (Page(data, row => MarketplaceRecords.Block(row,
                    blocked => BlockReference(owner, blocked, MarketplaceTradePolicy.Number(row, "status") == 1, seq))), active);
            }
            default:
            {
                var reference = MarketplaceTradePolicy.Text(input, "ref") ?? "";
                (long Member, long Round) issued;
                lock (_recordsGate)
                    if (_blockOwner != owner || !_issuedBlockRefs.TryGetValue(reference, out issued) ||
                        !_blockStates.TryGetValue((owner, issued.Member), out var block) ||
                        !block.Active || block.Round != issued.Round)
                        throw new AccountBridgeHostException("marketplace.state_changed");
                await Send(HttpMethod.Delete, "member/user-blacklist/remove", new { blockedUserId = issued.Member });
                lock (_recordsGate)
                {
                    var key = (owner, issued.Member);
                    if (_blockStates.TryGetValue(key, out var block) && block.Round == issued.Round)
                    {
                        _blockStates[key] = (false, ++_blockObservation, block.Round + 1, block.LastBlocked);
                        _issuedBlockRefs.Remove(reference);
                    }
                }
                return (new { @ref = reference, confirmed = true }, active);
            }
        }
    }
}

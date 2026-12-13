using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.NativeBridge;
using static StarBridge.HostRuntime.AccountBridgeRuntime;

namespace StarBridge.HostRuntime.Account;

internal sealed record PointsRedemption(string RequestId, string ItemId, int ExpectedPrice);

internal sealed record PointsRequest(string Name, long? Before = null, int Limit = 50,
    PointsRedemption? Redemption = null)
{
    internal bool IsWrite => Name is PointsRedeem or PointsSyncScm;
    internal string Scope => IsWrite ? "profile.write" : "profile.read";
    internal string RelativePath => "app-api/starbridge/v1/points" + (Name switch
    {
        PointsReadSummary => "",
        PointsReadCatalog => "/catalog",
        PointsReadOwned => "/owned",
        PointsReadEntries => "/entries?limit=" + Limit.ToString(CultureInfo.InvariantCulture) +
            (Before is { } before ? "&before=" + before.ToString(CultureInfo.InvariantCulture) : ""),
        PointsRedeem => "/redemptions",
        PointsSyncScm => "/scm-sync",
        _ => throw new InvalidOperationException("Unknown points request.")
    });
}

internal sealed partial class AccountBridgeDispatcher
{
    private static readonly Regex PointsRequestId = new(
        @"\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}\z");
    private static readonly Regex PointsItemId = new(@"\A[a-z0-9][a-z0-9._-]{0,99}\z");

    private async Task<BridgeEnvelope> DispatchPointsAsync(BridgeEnvelope request, CancellationToken token)
    {
        if (_host is not ScmAccountBridgeHost scm)
            throw new AccountBridgeHostException(BridgeErrorCodes.CapabilityUnavailable);
        var context = RequireCurrentContext(request);
        var call = ParsePointsRequest(request.Name, request.Payload);
        var result = await scm.SendPointsAsync(context, request.SessionGeneration, call, token).ConfigureAwait(false);
        if (result.TryGetProperty("balance", out var balance) &&
            (call.Name == PointsRedeem ||
             call.Name == PointsSyncScm && result.GetProperty("granted").GetArrayLength() > 0))
        {
            PublishDomainEvent(PointsChangedEvent, request.SessionGeneration,
                new { schemaVersion = 1, balance = balance.GetInt64() });
        }
        return BridgeEnvelope.Response(request, result);
    }

    private static PointsRequest ParsePointsRequest(string name, JsonElement payload)
    {
        var fields = payload.EnumerateObject().Select(field => field.Name).ToArray();
        var allowed = name switch
        {
            PointsRedeem => new[] { "schemaVersion", "requestId", "itemId", "expectedPrice" },
            PointsReadEntries => ["schemaVersion", "before", "limit"],
            _ => ["schemaVersion"]
        };
        if (fields.Distinct(StringComparer.Ordinal).Count() != fields.Length ||
            fields.Any(field => !allowed.Contains(field, StringComparer.Ordinal)))
            throw new AccountBridgeHostException("points.invalid");

        if (name == PointsRedeem)
        {
            if (!payload.TryGetProperty("requestId", out var requestId) || requestId.ValueKind != JsonValueKind.String ||
                requestId.GetString() is not { Length: 36 } id || !PointsRequestId.IsMatch(id) ||
                !payload.TryGetProperty("itemId", out var itemId) || itemId.ValueKind != JsonValueKind.String ||
                itemId.GetString() is not { Length: > 0 and <= 100 } item || !PointsItemId.IsMatch(item) ||
                !payload.TryGetProperty("expectedPrice", out var price) || price.ValueKind != JsonValueKind.Number ||
                !price.TryGetInt32(out var expectedPrice) || expectedPrice < 0)
                throw new AccountBridgeHostException("points.invalid");
            return new(name, Redemption: new(id, item, expectedPrice));
        }

        long? before = null;
        var limit = 50;
        if (payload.TryGetProperty("before", out var cursor))
        {
            if (cursor.ValueKind != JsonValueKind.Number || !cursor.TryGetInt64(out var entry) || entry <= 0)
                throw new AccountBridgeHostException("points.invalid");
            before = entry;
        }
        if (payload.TryGetProperty("limit", out var size) &&
            (size.ValueKind != JsonValueKind.Number || !size.TryGetInt32(out limit) || limit is < 1 or > 100))
            throw new AccountBridgeHostException("points.invalid");
        return new(name, before, limit);
    }
}

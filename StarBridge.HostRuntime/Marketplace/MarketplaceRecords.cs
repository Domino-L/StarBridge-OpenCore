using System.Globalization;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Marketplace;

/// <summary>Reviews show the name supplied by SCM and a validated RSI avatar unless the reviewer
/// is locally known to be blocked. SCM member ids stay in the Host. Reports and blocklist records
/// retain masked names and omit avatars, handler names, and evidence URLs.</summary>
internal static class MarketplaceRecords
{
    private static object? Value(JsonElement row, string key, int max = 2000)
    {
        if (row.ValueKind != JsonValueKind.Object || !row.TryGetProperty(key, out var v)) return null;
        return v.ValueKind switch
        {
            JsonValueKind.String => v.GetString() is { } text ? text.Length > max ? text[..max] : text : null,
            JsonValueKind.Number => v.Clone(),
            JsonValueKind.True or JsonValueKind.False => v.GetBoolean(),
            _ => null,
        };
    }

    internal static string? Mask(string? name)
    {
        if (string.IsNullOrEmpty(name)) return null;
        if (name.Contains('*')) return name;
        // Keep whole text elements: a UTF-16 cut would split emoji into lone surrogates.
        var starts = StringInfo.ParseCombiningCharacters(name);
        return starts.Length < 2 ? "*" : name[..starts[1]] + "*****" + name[starts[^1]..];
    }

    private static string? ReviewerName(JsonElement row) =>
        Value(row, "reviewerName", 100) is string name && !string.IsNullOrWhiteSpace(name) ? name : null;

    private static string? ReviewerAvatar(JsonElement row, bool blocked) =>
        blocked || row.ValueKind != JsonValueKind.Object
            ? null
            : RsiAvatarImage.Validate(MarketplaceTradePolicy.Text(row, "reviewerAvatar"))?.AbsoluteUri;

    private static long ReviewerId(JsonElement row, string field)
    {
        if (row.ValueKind != JsonValueKind.Object) return 0;
        return long.TryParse(MarketplaceTradePolicy.Text(row, field), NumberStyles.None,
            CultureInfo.InvariantCulture, out var id) && id > 0 ? id : MarketplaceChat.Id(row, field);
    }

    private static object Review(JsonElement row, bool blocked, string? reference) => new
    {
        reviewer = ReviewerName(row),
        avatar = ReviewerAvatar(row, blocked),
        rating = Value(row, "rating"),
        content = Value(row, "content", 500),
        createTime = Value(row, "createTime", 40),
        sourceType = "trade",
        traderRef = reference,
    };

    private static object ContractReview(JsonElement row, bool blocked, string? reference) => new
    {
        reviewer = ReviewerName(row),
        avatar = ReviewerAvatar(row, blocked),
        rating = Value(row, "rating"),
        content = Value(row, "comment", 500),
        createTime = Value(row, "createTime", 40),
        sourceType = "contract",
        contractTitle = Value(row, "contractTitle", 200),
        traderRef = reference,
    };

    internal static object ReviewPage(JsonElement trades, JsonElement contracts, Func<long, bool> isBlocked,
        Func<long, string?>? reviewerReference)
    {
        IEnumerable<object> Rows(JsonElement data, string reviewerField, Func<JsonElement, bool, string?, object> project) =>
            data.GetProperty("list").EnumerateArray().Take(20).Select(row =>
            {
                var reviewer = ReviewerId(row, reviewerField);
                var blocked = isBlocked(reviewer);
                var reference = blocked || reviewer <= 0 ? null : reviewerReference?.Invoke(reviewer);
                return project(row, blocked, reference);
            });
        return new
        {
            rows = Rows(trades, "creator", Review)
                .Concat(Rows(contracts, "reviewerId", ContractReview))
                .ToArray(),
            total = trades.GetProperty("total").GetInt64() + contracts.GetProperty("total").GetInt64(),
            tradeTotal = trades.GetProperty("total").GetInt64(),
            contractTotal = contracts.GetProperty("total").GetInt64(),
        };
    }

    internal static object Report(JsonElement row) => new
    {
        id = Value(row, "id"),
        transactionNumber = Value(row, "transactionNumber", 100),
        reported = Mask(Value(row, "reportedUserNickname", 100) as string),
        reportType = Value(row, "reportTypeName", 60),
        content = Value(row, "reportContent", 500),
        status = Value(row, "handleStatusName", 40),
        result = Value(row, "handleResult", 500),
        handleTime = Value(row, "handleTime", 40),
        createTime = Value(row, "createTime", 40),
    };

    internal static object Block(JsonElement row, Func<long, string> reference)
    {
        var blocked = row.ValueKind == JsonValueKind.Object && row.TryGetProperty("blockedUserId", out var id) &&
            id.ValueKind == JsonValueKind.Number && id.TryGetInt64(out var value) && value > 0 ? value : 0;
        if (blocked == 0) throw new JsonException("Blocked user without id.");
        return new
        {
            @ref = reference(blocked),
            name = Mask(Value(row, "blockedUserNickname", 100) as string),
            reason = Value(row, "reason", 200),
            active = Value(row, "status") is JsonElement status && status.TryGetInt32(out var s) ? s == 1 : (bool?)null,
            createTime = Value(row, "createTime", 40),
        };
    }
}

using System.Text.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Marketplace;
using StarBridge.HostRuntime.Notifications;
using static StarBridge.HostRuntime.Auth.ScmHallRealtimeConnection;

namespace StarBridge.HostRuntime.Auth;

internal static class ScmHallProjection
{
    internal static int? Number(JsonElement row, string key) =>
        At(row, key) is { ValueKind: JsonValueKind.Number } value && value.TryGetInt32(out var number) ? number : null;

    internal static long? Version(JsonElement row, string key)
    {
        var value = At(row, key);
        if (value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out var number))
            return number > 0 ? number : null;
        var text = Text(row, key);
        if (long.TryParse(text, out number)) return number > 0 ? number : null;
        // Zone-less SCM dates are Beijing civil time, like the REST trade projections.
        if (text is null || text.Length is < 16 or > 40) return null;
        var zone = text.IndexOfAny(['+', '-'], 10) >= 0 || text.EndsWith("Z", StringComparison.OrdinalIgnoreCase);
        return DateTimeOffset.TryParse(zone ? text : text + "+08:00", System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.DateTimeStyles.None, out var date) ? date.ToUnixTimeMilliseconds() : null;
    }

    internal static string? OrderConfirmation(string type, JsonElement row)
    {
        var data = At(row, "data");
        if (type is not ("order-market-event" or "order-self-event") ||
            Text(row, "event") != "subscribe-confirm" || At(row, "success").ValueKind == JsonValueKind.False ||
            At(data, "success").ValueKind != JsonValueKind.True) return null;
        return (Text(row, "scope"), Text(data, "filter")) switch
        {
            ("market" or null, "market") => "market",
            ("self" or null, "my-orders") => "self",
            _ => null
        };
    }

    private static object? Scalar(JsonElement row, string key) => At(row, key) switch
    {
        { ValueKind: JsonValueKind.String } value when value.GetString() is { Length: <= 2000 } text => text,
        { ValueKind: JsonValueKind.Number } value => value.Clone(),
        { ValueKind: JsonValueKind.True } => true,
        { ValueKind: JsonValueKind.False } => false,
        _ => null
    };

    private static string? Identifier(JsonElement row, string key) =>
        Text(row, key) is { Length: > 0 and <= 100 } text &&
        text.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_') ? text : null;

    internal static object? Trade(JsonElement row, Func<long, bool>? reviewerBlocked = null,
        Func<long, string?>? traderRef = null)
    {
        var number = Identifier(row, "transactionNumber");
        var kind = Text(row, "event");
        var role = Text(row, "actorRole");
        if (number is null || kind is not ("created" or "approved" or "shipped" or "received" or "cancelled" or "timeout" or "commented") ||
            role is not ("buyer" or "seller") || Number(row, "transactionStatus") is not { } status ||
            Number(row, "deliveryStatus") is not { } delivery)
            return null;
        var patch = new Dictionary<string, object?>
        {
            ["transactionNumber"] = number, ["actorRole"] = role, ["transactionStatus"] = status,
            ["deliveryStatus"] = delivery
        };
        if (Identifier(row, "orderNumber") is { } orderNumber) patch["orderNumber"] = orderNumber;
        var snapshot = At(row, "snapshot");
        if (kind == "created")
        {
            foreach (var key in new[] { "itemsId", "itemsName", "number", "amount", "creatorType", "createTime",
                         "locationName", "displayType", "orderType" })
                if (Scalar(snapshot, key) is { } value) patch[key] = value;
            if (Number(snapshot, "creatorType") is 0 or 1)
            {
                var requester = (Number(snapshot, "creatorType") == 0) == (role == "buyer");
                var other = At(snapshot, requester ? "tradinger" : "orderOwner");
                patch["counterpartyName"] = Text(other, "userName") ??
                    Text(snapshot, requester ? "requesterName" : "orderOwnerName");
                patch["counterpartyAvatar"] = RsiAvatarImage.Validate(Text(other, "userAvatar") ??
                    Text(snapshot, requester ? "requesterAvatar" : "orderOwnerAvatar"))?.AbsoluteUri;
                var member = MarketplaceChat.Id(other, "userId");
                if (member > 0 && reviewerBlocked?.Invoke(member) != true && traderRef?.Invoke(member) is { } reference)
                    patch["counterpartyRef"] = reference;
            }
        }
        if (kind == "commented")
        {
            var comments = At(snapshot, "commentsPair");
            foreach (var side in new[] { "buyer", "seller" })
            {
                var comment = At(comments, side + "Comment");
                if (comment.ValueKind != JsonValueKind.Object) continue;
                patch[side + "Rating"] = Number(comment, "rating");
                if (Text(comment, "content") is { } message)
                    patch[side + "Content"] = TradeNotificationEvent.SafeText(message, 2000);
                patch[side + "CommentTime"] = Scalar(comment, "commentTime");
                patch[side + "ReviewerName"] = Text(comment, "reviewerName");
                var reviewer = MarketplaceChat.Id(comment, "reviewerUserId");
                var blocked = reviewerBlocked?.Invoke(reviewer) == true;
                patch[side + "ReviewerAvatar"] = blocked ? null :
                    RsiAvatarImage.Validate(Text(comment, "reviewerAvatar"))?.AbsoluteUri;
                if (!blocked && reviewer > 0 && traderRef?.Invoke(reviewer) is { } reference)
                    patch[side + "ReviewerRef"] = reference;
                if (side == role) patch["reviewedLocally"] = true;
            }
        }
        var timestamp = Version(row, "timestamp") ?? Version(row, "updateTime") ?? Version(snapshot, "updateTime");
        return new { kind = "trade", change = kind, timestamp, row = patch };
    }

    internal static object? Order(JsonElement row, Func<JsonElement, string?> traderRef)
    {
        var scope = Text(row, "scope");
        var kind = Text(row, "event");
        var data = At(row, "data");
        if (scope == "market" && kind is ("online" or "auto-online" or "update"))
        {
            var order = At(data, "order");
            if (order.ValueKind != JsonValueKind.Object) order = data;
            if (Identifier(order, "orderNumber") is not { } number) return null;
            var quote = (Dictionary<string, object?>)ScmMarketplaceReader.Quote(order, traderRef);
            foreach (var key in new[] { "itemId", "categoryId", "creatorStatus", "orderType" })
                if (Number(order, key) is { } value) quote[key] = value;
            return new { kind = "market", change = kind, number, timestamp = Version(order, "updateTime") ?? Version(data, "updateTime") ?? Version(row, "updateTime"), row = quote };
        }
        if (Identifier(data, "orderNumber") is not { } orderNumber) return null;
        if (scope == "market" && kind is ("offline" or "auto-offline" or "delete"))
            return new { kind = "market", change = kind, number = orderNumber, timestamp = Version(data, "updateTime") ?? Version(row, "updateTime") };
        if (scope == "self" && kind is not (null or "subscribe-confirm"))
        {
            var action = Text(data, "action");
            return new { kind = "self", change = kind == "delete" || action == "delete" ? "delete" : "update",
                number = orderNumber, timestamp = Version(data, "updateTime") ?? Version(row, "updateTime"), row = new { status = Number(data, "status"),
                    hasOngoingTransactions = Scalar(data, "hasOngoingTransactions") as bool? } };
        }
        return null;
    }
}

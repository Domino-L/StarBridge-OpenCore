using System.Globalization;
using System.Text.Json;

namespace StarBridge.HostRuntime.Marketplace;

internal static class MarketplaceListingProjection
{
    // Keep the full signed Long precision across JSON decoders.
    internal static string? ListingId(JsonElement value)
    {
        var text = value.ValueKind switch
        {
            JsonValueKind.Number => value.GetRawText(),
            JsonValueKind.String => value.GetString(),
            _ => null,
        };
        return text is { Length: > 0 } && text.All(char.IsAsciiDigit) &&
            long.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out var id) && id > 0
            ? id.ToString(CultureInfo.InvariantCulture)
            : null;
    }

    private static object? Value(JsonElement row, string key) => row.TryGetProperty(key, out var v) ? v.Clone() : null;
    // Match the public catalog's item-image projection; no image is downloaded here.
    private static string? Image(JsonElement row)
    {
        if (row.ValueKind != JsonValueKind.Object) return null;
        foreach (var key in new[] { "thumbnailUrl", "thumbnailUrlHd" })
            if (row.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String &&
                !string.IsNullOrWhiteSpace(value.GetString())) return value.GetString();
        return null;
    }
    internal static object Receipt(JsonElement row, string orderNumber)
    {
        var fields = Order(row);
        fields.Remove("scmListingId");
        // An identifier-only or partial acknowledgment still needs a targeted read.
        return fields.Count == 1
            ? new { orderNumber }
            : new { orderNumber, row = fields, complete = fields.ContainsKey("visible") &&
                fields.ContainsKey("side") && fields.ContainsKey("name") &&
                fields.ContainsKey("quantity") && fields.ContainsKey("itemId") &&
                (Equals(fields["side"], "barter") || Equals(fields.GetValueOrDefault("checklist"), true) ||
                    fields.ContainsKey("price")) };
    }

    private static object? Quality(JsonElement item) => item.ValueKind != JsonValueKind.Object ? null
        : MarketplaceQuality.FromSpec(item, out var text) ? text : Value(item, "qualityData");
    internal static Dictionary<string, object?> Order(JsonElement row)
    {
        var first = row.TryGetProperty("itemDetails", out var items) && items.ValueKind == JsonValueKind.Array
            ? items.EnumerateArray().FirstOrDefault() : default;
        object? Item(string key) => first.ValueKind == JsonValueKind.Object ? Value(first, key) : null;
        var display = MarketplaceTradePolicy.Number(row, "displayType");
        var creator = MarketplaceTradePolicy.Number(row, "creatorType");
        var status = MarketplaceTradePolicy.Number(row, "status");
        var fields = new Dictionary<string, object?> {
            ["id"] = Value(row, "orderNumber"), ["name"] = Value(row, "itemName"), ["itemId"] = Item("itemId"),
            ["side"] = display == 3 ? "barter" : creator == 0 ? "buy" : creator == 1 ? "sell" : null,
            ["quantity"] = Value(row, "remainingQuantity"), ["price"] = Value(row, "unitPrice"),
            ["availableQuantity"] = Value(row, "availableQuantity"),
            ["visible"] = status is 0 or 1 ? status == 1 : null,
            ["checklist"] = display.HasValue ? display == 2 : null,
            ["location"] = Value(row, "locationId"), ["locationName"] = Value(row, "locationName"),
            ["qualityData"] = Quality(first), ["image"] = Image(first) ?? MarketplaceTradePolicy.Text(row, "thumbnailUrl"),
            ["displayType"] = Value(row, "displayType"), ["creatorType"] = Value(row, "creatorType"),
            // A list can contain only the first item. Do not invent a total of one.
            ["itemCount"] = Value(row, "itemCount"), ["expiry"] = Value(row, "expireTime"),
            ["timezoneId"] = Value(row, "timezoneId"),
            ["hasOngoingTransactions"] = Value(row, "hasOngoingTransactions"),
        };
        if (row.TryGetProperty("id", out var id) && ListingId(id) is { } listingId)
            fields["scmListingId"] = listingId;
        // A copy is a new listing, so it must fit what SCM accepts for the item now, not what it accepted then.
        if (MarketplaceQuality.FromProfile(first, out var info)) fields["hasQuality"] = info is not null;
        fields["qualityRule"] = MarketplaceQuality.Rule(first);
        if (Auth.ScmHallProjection.Version(row, "updateTime") is { } version) fields["updateTime"] = version;
        return fields.Where(field => field.Value is not null &&
            field.Value is not JsonElement { ValueKind: JsonValueKind.Null or JsonValueKind.Undefined })
            .ToDictionary(field => field.Key, field => field.Value);
    }
    internal static object Manifest(JsonElement row) => new {
        id = Value(row, "id"), name = Value(row, "title"), remark = Value(row, "remark"),
        // The SCM that writes qualitySpec also multiplies line prices by quantity; the one before only added them up.
        bundlePriceMultiplied = MarketplaceQuality.Modern(row), updated = Value(row, "updateTime"),
        items = row.TryGetProperty("itemDetails", out var items) && items.ValueKind == JsonValueKind.Array
            ? items.EnumerateArray().Take(50).Select(item => new {
                itemId = Value(item, "itemId"), name = Value(item, "itemName"), quantity = Value(item, "quantity"),
                price = Value(item, "unitPrice"), qualityData = Quality(item), thumbnailUrl = Image(item)
            }).ToArray() : []
    };
}

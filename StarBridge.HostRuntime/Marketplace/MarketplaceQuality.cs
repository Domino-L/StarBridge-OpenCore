using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Marketplace;

/// <summary>SCM's two quality contracts. Until 2026-12-25 SCM used the text <c>qualityData</c>; since its
/// deacab43d it uses the object <c>qualitySpec</c> and refuses any request that still names the old field.
/// The client keeps one shape, the old text, so only the Host knows there are two.</summary>
internal static class MarketplaceQuality
{
    /// <summary>True when the row answers with the new field; <paramref name="text"/> is then its quality in the
    /// old text form, or null for none or for a spec this client cannot read.</summary>
    internal static bool FromSpec(JsonElement row, out string? text)
    {
        text = null;
        if (!Has(row, "qualitySpec", out var spec)) return false;
        // Should SCM send both for a while, an empty new field does not hide a filled old one.
        if (spec.ValueKind == JsonValueKind.Null && Has(row, "qualityData", out var old) && old.ValueKind != JsonValueKind.Null) return false;
        text = Text(spec);
        return true;
    }

    /// <summary>Copies the row's quality, whichever field holds it; adds nothing when it has neither.</summary>
    internal static void Copy(JsonElement row, Dictionary<string, object?> target)
    {
        if (FromSpec(row, out var text)) target["qualityData"] = text;
        else if (Has(row, "qualityData", out var data)) target["qualityData"] = data.Clone();
    }

    /// <summary>True when the item states its rules as <c>qualityProfile</c>; <paramref name="info"/> is then the old
    /// text, only for a material SCM lets a trade put a 0–1000 quality on.</summary>
    internal static bool FromProfile(JsonElement row, out string? info)
    {
        info = null;
        if (!Has(row, "qualityProfile", out var profile)) return false;
        if (profile.ValueKind == JsonValueKind.Null && Has(row, "qualityInfo", out var old) && old.ValueKind != JsonValueKind.Null) return false;
        if (Rule(row) is not null) info = """{"type":"material"}""";
        return true;
    }

    /// <summary>Which qualities SCM accepts for this item now, from its own <c>qualityProfile</c> (SCM's
    /// <c>QualitySpecs.validate</c>); null when it accepts none or does not say. <c>values</c>: only these;
    /// <c>fixed</c>: a sale is exactly this and a buy order asks for no more; else <c>min</c> to <c>max</c>.</summary>
    internal static Dictionary<string, object?>? Rule(JsonElement row)
    {
        if (!Has(row, "qualityProfile", out var profile) || Word(profile, "kind") != "MATERIAL" ||
            !Has(profile, "trade", out var trade) || trade.ValueKind != JsonValueKind.Object) return null;
        var input = Word(trade, "inputMode");
        Has(profile, "acquisition", out var source);
        var mode = Word(source, "mode");
        if (input == "DISABLED" || mode == "NOT_APPLICABLE") return null;
        int min = Grade(source, "minQuality") ?? 0, max = Grade(source, "maxQuality") ?? 1000;
        if (min > max) return null;
        var rule = new Dictionary<string, object?>
        {
            ["min"] = min, ["max"] = max,
            ["required"] = input == "REQUIRED_EXACT" || Has(trade, "allowUnset", out var unset) && unset.ValueKind == JsonValueKind.False,
        };
        if (mode == "QUANTIZED" || input == "QUANTIZED_SELECT")
        {
            var values = Has(source, "bands", out var bands) && bands.ValueKind == JsonValueKind.Array
                ? bands.EnumerateArray().Select(band => Grade(band, "mappedValue")).OfType<int>()
                    .Where(value => value >= min && value <= max).Distinct().Order().ToArray() : [];
            if (values.Length == 0) return null;
            rule["values"] = values;
        }
        else if (mode == "FIXED" && Grade(source, "referenceQuality") is { } reference) rule["fixed"] = reference;
        return rule;
    }

    private static int? Grade(JsonElement row, string key) => Has(row, key, out var value) &&
        value.ValueKind == JsonValueKind.Number && value.TryGetInt32(out var grade) && grade is >= 0 and <= 1000 ? grade : null;

    private static string? Text(JsonElement spec)
    {
        var mode = Word(spec, "mode");
        if (mode is not ("EXACT" or "MIN")) return null;
        switch (Word(spec, "kind"))
        {
            case "MATERIAL":
                if (!Has(spec, mode == "EXACT" ? "quality" : "qualityMin", out var number) || number.ValueKind != JsonValueKind.Number ||
                    !number.TryGetInt32(out var value) || value is < 0 or > 1000) return null;
                return MaterialText(value, mode == "MIN");
            case "BLUEPRINT_PRODUCT":
                if (!Has(spec, "bonuses", out var bonuses) || bonuses.ValueKind != JsonValueKind.Array || bonuses.GetArrayLength() == 0) return null;
                var lines = new List<object>();
                foreach (var bonus in bonuses.EnumerateArray())
                {
                    if (Word(bonus, "key") is not { Length: > 0 } key || !Has(bonus, "value", out var factor) ||
                        factor.ValueKind != JsonValueKind.Number || !factor.TryGetDecimal(out var multiplier)) return null;
                    // The new value multiplies (1.12); the old one was the change (0.12).
                    lines.Add(new { property = key, value = multiplier - 1 });
                }
                return JsonSerializer.Serialize(new { type = "blueprint", bonuses = lines });
            default: return null;
        }
    }

    private static string MaterialText(long value, bool minimum) => minimum
        ? JsonSerializer.Serialize(new { type = "material", qualityMin = value })
        : JsonSerializer.Serialize(new { type = "material", quality = value });

    /// <summary>Puts a material quality on a write under the one field this SCM knows. No quality adds no field:
    /// both servers read that as "none" on a new row and "unchanged" on an edit, while a null
    /// <c>qualitySpec</c> would erase the stored one.</summary>
    internal static Dictionary<string, object?> With(Dictionary<string, object?> body, long? value, bool minimum, bool modern)
    {
        if (value is not { } quality) return body;
        if (!modern) body["qualityData"] = MaterialText(quality, minimum);
        else body["qualitySpec"] = minimum
            ? new { kind = "MATERIAL", mode = "MIN", qualityMin = quality }
            // Typed in by the member, not measured by a warehouse: SCM's own clients mark it the same way.
            : new { kind = "MATERIAL", mode = "EXACT", quality, selfReported = true };
        return body;
    }

    /// <summary>Carries a stored checklist line's own quality into a write, in the form the checklist was read in.</summary>
    internal static Dictionary<string, object?> WithLine(Dictionary<string, object?> body, JsonElement line, bool minimum)
    {
        // Only the new key names the server: while SCM answers with both fields, it is still the new one.
        if (!Has(line, "qualitySpec", out var spec))
        {
            if (Word(line, "qualityData") is { } old) body["qualityData"] = old;
            return body;
        }
        if (!FromSpec(line, out var text)) throw MarketplaceListingRequest.Invalid(); // The two fields disagree.
        if (spec.ValueKind == JsonValueKind.Null || Word(spec, "mode") == "UNSET") return body;
        // Publishing without a quality the member set would misstate the goods.
        if (text is null) throw MarketplaceListingRequest.Invalid();
        // SCM reads specs strictly: only the fields that are set. A buy order must state a minimum.
        var fields = spec.EnumerateObject().Where(p => p.Value.ValueKind != JsonValueKind.Null)
            .ToDictionary(p => p.Name, p => (object?)p.Value.Clone());
        if (minimum && Word(spec, "mode") == "EXACT")
        {
            fields["mode"] = "MIN";
            fields.Remove("selfReported");
            if (fields.Remove("quality", out var exact)) fields["qualityMin"] = exact;
        }
        body["qualitySpec"] = fields;
        return body;
    }

    /// <summary>True when the row already holds this quality. Sending it again could be refused: SCM compares the
    /// whole spec, its own <c>selfReported</c> mark included, and locks quality during trades.</summary>
    internal static bool Holds(JsonElement row, long value, bool minimum)
    {
        if (!FromSpec(row, out var text))
        {
            if (!Has(row, "qualityData", out var old)) return false;
            text = old.ValueKind == JsonValueKind.String ? old.GetString() : old.GetRawText();
        }
        if (string.IsNullOrWhiteSpace(text)) return false;
        try
        {
            using var json = JsonDocument.Parse(text);
            return Word(json.RootElement, "type") == "material" &&
                Has(json.RootElement, minimum ? "qualityMin" : "quality", out var stored) &&
                stored.ValueKind == JsonValueKind.Number && stored.TryGetInt64(out var number) && number == value;
        }
        catch (JsonException) { return false; }
    }

    /// <summary>Which SCM answered, from its own order or checklist: the new one always writes the key
    /// <c>qualitySpec</c> on an item row, null included, and the old one never does. Null without an item row.</summary>
    internal static bool? Modern(JsonElement order) =>
        Has(order, "itemDetails", out var items) && items.ValueKind == JsonValueKind.Array &&
        items.EnumerateArray().FirstOrDefault(item => item.ValueKind == JsonValueKind.Object) is { ValueKind: JsonValueKind.Object } item
            ? Has(item, "qualitySpec", out _) : null;

    /// <summary>Asks SCM which field it knows before a write that states a quality. Never guesses: the old server
    /// drops the new field in silence and would publish without a quality. A read that fails stops the write as
    /// "offline"; reads that all succeed without an item row stop it as "quality_unknown".</summary>
    /// <param name="reads">Lists of rows with items; the next one is read only when the one before has none.</param>
    internal static async Task<bool> AskAsync(CancellationToken token, params Func<Task<JsonElement>>[] reads)
    {
        foreach (var read in reads)
        {
            var data = await ReadFirstAsync(read, token);
            var rows = Has(data, "list", out var list) ? list : data;
            if (rows.ValueKind == JsonValueKind.Array)
                foreach (var row in rows.EnumerateArray())
                    if (Modern(row) is { } modern) return modern;
        }
        throw new AccountBridgeHostException("marketplace.quality_unknown");
    }

    /// <summary>A read a write depends on. When it fails nothing has been sent yet, and the client must hear
    /// exactly that instead of "the write is unconfirmed".</summary>
    internal static async Task<JsonElement> ReadFirstAsync(Func<Task<JsonElement>> read, CancellationToken token)
    {
        try { return await read(); }
        catch (Exception e) when (e is HttpRequestException or JsonException ||
            e is OperationCanceledException && !token.IsCancellationRequested ||
            e is AccountBridgeHostException { Code: "marketplace.unavailable" or "marketplace.trade_rejected" or "marketplace.listing_rejected" }) { throw new AccountBridgeHostException("marketplace.offline"); }
    }

    /// <summary>The stored line of this item, for a checklist edit that states no quality for it. SCM replaces the
    /// whole checklist, so a line sent without its quality would lose it.</summary>
    internal static JsonElement StoredLine(JsonElement checklist, long item)
    {
        if (!Has(checklist, "itemDetails", out var rows) || rows.ValueKind != JsonValueKind.Array) return default;
        var lines = rows.EnumerateArray().Where(row => Has(row, "itemId", out var id) &&
            long.TryParse(id.ToString(), out var value) && value == item).ToArray();
        // SCM may hold one item at several qualities; which of them the edited line means is unknown.
        return lines.Length switch { 0 => default, 1 => lines[0], _ => throw MarketplaceListingRequest.Invalid() };
    }

    private static string? Word(JsonElement row, string key) =>
        Has(row, key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    private static bool Has(JsonElement row, string key, out JsonElement value)
    {
        value = default;
        return row.ValueKind == JsonValueKind.Object && row.TryGetProperty(key, out value);
    }
}

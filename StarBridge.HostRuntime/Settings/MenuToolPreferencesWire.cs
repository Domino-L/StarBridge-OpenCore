namespace StarBridge.HostRuntime.Settings;

using System.Text.Json;
using System.Text.RegularExpressions;

/// Projects current preferences onto the frozen 0.7.3 file format.
internal static partial class MenuToolPreferencesWire
{
    internal const int Limit = 64;
    private const int LegacyGeometryLimit = 9;
    private static readonly string[] LegacyOrder =
        ["hud", "organizations", "friends", "comms", "rooms", "screenshot", "image", "browser", "execHangar", "marketplace", "officialFleet"];
    private static readonly HashSet<string> KnownTools = [.. LegacyOrder];
    private static readonly HashSet<string> LegacyPanels = [.. LegacyOrder, "settings"];

    [GeneratedRegex(@"\A[a-z][A-Za-z0-9]{0,31}\z", RegexOptions.CultureInvariant)]
    private static partial Regex ToolId();
    internal static bool ValidId(string? id) => id is not null && ToolId().IsMatch(id);

    internal static string[] ReadIds(JsonElement value, bool hidden = false)
    {
        if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > Limit)
            throw new ArgumentException("Invalid menu tool list");
        var ids = new List<string>();
        var seen = new HashSet<string>();
        foreach (var entry in value.EnumerateArray())
        {
            var id = entry.ValueKind == JsonValueKind.String ? entry.GetString() : null;
            if (!ValidId(id) || (hidden && id == "hud") || !seen.Add(id!))
                throw new ArgumentException("Invalid menu tool id");
            ids.Add(id!);
        }
        return [.. ids];
    }

    internal static (JsonElement Layout, JsonElement Settings) Merge(
        JsonElement layout, JsonElement settings, JsonElement? tools, out bool capped)
    {
        if (tools is not { } value) return (layout, MergeToolbar(settings, null, null, out capped));
        if (value.ValueKind != JsonValueKind.Object ||
            !value.TryGetProperty("version", out var version) ||
            version.ValueKind != JsonValueKind.Number || !version.TryGetInt32(out var number) || number != 1)
            throw new ArgumentException("Invalid menu tools version");
        var fields = new HashSet<string>();
        foreach (var field in value.EnumerateObject())
            if (field.Name is not ("version" or "order" or "hidden" or "panels" or "open" or "panelPositions" or "openPositions" or "toolbarPosition" or "browserFavorites") ||
                !fields.Add(field.Name))
                throw new ArgumentException("Invalid menu tools property");

        var panels = MergeList(layout.GetProperty("panels"), value, "panels");
        var open = MergeList(layout.GetProperty("open"), value, "open");
        settings = MergeToolbar(settings,
            value.TryGetProperty("order", out var order) ? ReadIds(order) : null,
            value.TryGetProperty("hidden", out var hidden) ? ReadIds(hidden, hidden: true) : null,
            out capped);
        if (value.TryGetProperty("toolbarPosition", out var position))
            settings = MergePosition(settings, position);
        if (value.TryGetProperty("browserFavorites", out var favorites))
        {
            ValidateFavorites(favorites);
            var withFavorites = Properties(settings);
            withFavorites["browserFavorites"] = favorites;
            settings = JsonSerializer.SerializeToElement(withFavorites);
        }
        return (JsonSerializer.SerializeToElement(new { version = 1, panels, open }), settings);
    }

    private static JsonElement MergeToolbar(JsonElement settings, string[]? order, string[]? hidden, out bool capped)
    {
        capped = false;
        var hasToolbar = settings.TryGetProperty("toolbar", out var existing);
        if (!hasToolbar && order is null && hidden is null) return settings;
        var stored = hasToolbar ? ReadIds(existing.GetProperty("order")) : [];
        var fullOrder = CompleteOrder((order ?? []).Concat(stored), out capped);
        if (!capped && order is null && hidden is null) return settings;

        var updated = Properties(settings);
        var toolbar = hasToolbar ? Properties(existing) : DefaultToolbar();
        if (capped || order is not null) toolbar["order"] = JsonSerializer.SerializeToElement(fullOrder);
        if (hidden is not null) toolbar["hidden"] = JsonSerializer.SerializeToElement(hidden);
        updated["toolbar"] = JsonSerializer.SerializeToElement(toolbar);
        return JsonSerializer.SerializeToElement(updated);
    }

    /// The toolbar position is not in the frozen 0.7.3 toolbar shape, so it
    /// travels in tools and is merged back into the current toolbar.
    private static JsonElement MergePosition(JsonElement settings, JsonElement position)
    {
        if (position.ValueKind != JsonValueKind.String || position.GetString() is not ("bottom" or "top"))
            throw new ArgumentException("Invalid toolbar position");
        var updated = Properties(settings);
        var toolbar = settings.TryGetProperty("toolbar", out var existing) ? Properties(existing) : DefaultToolbar();
        toolbar["position"] = position;
        updated["toolbar"] = JsonSerializer.SerializeToElement(toolbar);
        return JsonSerializer.SerializeToElement(updated);
    }

    internal const int FavoritesLimit = 12;

    /// D344: the in-game browser's favourites bar — at most 12 entries of
    /// {title (1–40), url (http/https, no user info, ≤ 2048)}, no duplicate url.
    internal static void ValidateFavorites(JsonElement favorites)
    {
        if (favorites.ValueKind != JsonValueKind.Array || favorites.GetArrayLength() > FavoritesLimit)
            throw new ArgumentException("Invalid browser favorites");
        var urls = new HashSet<string>(StringComparer.Ordinal);
        foreach (var entry in favorites.EnumerateArray())
        {
            if (entry.ValueKind != JsonValueKind.Object || entry.EnumerateObject().Count() != 2 ||
                !entry.TryGetProperty("title", out var title) || title.ValueKind != JsonValueKind.String ||
                !entry.TryGetProperty("url", out var url) || url.ValueKind != JsonValueKind.String)
                throw new ArgumentException("Invalid browser favorite");
            var text = title.GetString()!;
            var link = url.GetString()!;
            if (string.IsNullOrWhiteSpace(text) || text.Length > 40 || link.Length > 2048 ||
                !Uri.TryCreate(link, UriKind.Absolute, out var uri) ||
                uri.Scheme is not ("http" or "https") || uri.Host.Length == 0 || uri.UserInfo.Length != 0 ||
                !urls.Add(link))
                throw new ArgumentException("Invalid browser favorite");
        }
    }

    private static string[] CompleteOrder(IEnumerable<string> stored, out bool capped)
    {
        var merged = stored.Concat(LegacyOrder).Distinct().ToArray();
        capped = merged.Length > Limit;
        if (!capped) return merged;
        var unknownSlots = Limit - KnownTools.Count;
        return merged.Where(id => KnownTools.Contains(id) || unknownSlots-- > 0).ToArray();
    }

    private static JsonElement[] MergeList(JsonElement legacy, JsonElement tools, string name)
    {
        var first = legacy.EnumerateArray().ToArray();
        var extra = tools.TryGetProperty(name, out var list) ? ReadArray(list) : [];
        var size = first.Length + extra.Length;
        if (size > Limit) throw new ArgumentException("Invalid menu layout size");
        if (!tools.TryGetProperty(name == "panels" ? "panelPositions" : "openPositions", out var rawPositions)) return [.. first, .. extra];

        var positions = ReadArray(rawPositions);
        if (positions.Length != extra.Length) throw new ArgumentException("Invalid menu layout positions");
        var rows = new JsonElement[size];
        for (var i = 0; i < positions.Length; i++)
        {
            if (positions[i].ValueKind != JsonValueKind.Number ||
                !positions[i].TryGetInt32(out var index) || index < 0 || index >= size ||
                rows[index].ValueKind != JsonValueKind.Undefined)
                throw new ArgumentException("Invalid menu layout position");
            rows[index] = extra[i];
        }
        for (int i = 0, j = 0; i < rows.Length; i++)
            if (rows[i].ValueKind == JsonValueKind.Undefined)
                rows[i] = first[j++];
        return rows;
    }

    internal static (JsonElement Layout, JsonElement Settings, JsonElement? Tools) Project(
        JsonElement layout, JsonElement settings)
    {
        var tools = new Dictionary<string, object?> { ["version"] = 1 };
        string[] fullOrder = LegacyOrder;
        string[] fullHidden = [];
        bool hasAdditionalTools = false;
        if (settings.TryGetProperty("toolbar", out var original))
        {
            var updated = Properties(settings);
            var toolbar = Properties(original);
            var order = ReadIds(toolbar["order"]);
            var hidden = ReadIds(toolbar["hidden"], hidden: true);
            fullOrder = CompleteOrder(order, out _);
            var legacyOrder = fullOrder.Where(LegacyOrder.Contains).ToArray();
            var legacyHidden = hidden.Where(LegacyOrder.Contains).ToArray();
            fullHidden = hidden;
            hasAdditionalTools = order.Any(id => !LegacyOrder.Contains(id)) || hidden.Length != legacyHidden.Length;
            if (toolbar.Remove("position", out var position) && position.GetString() == "top")
                tools["toolbarPosition"] = "top";
            toolbar["order"] = JsonSerializer.SerializeToElement(legacyOrder);
            toolbar["hidden"] = JsonSerializer.SerializeToElement(legacyHidden);
            updated["toolbar"] = JsonSerializer.SerializeToElement(toolbar);
            settings = JsonSerializer.SerializeToElement(updated);
        }
        if (settings.TryGetProperty("browserFavorites", out var favorites))
        {
            var withoutFavorites = Properties(settings);
            withoutFavorites.Remove("browserFavorites");
            settings = JsonSerializer.SerializeToElement(withoutFavorites);
            tools["browserFavorites"] = favorites;
        }
        var panels = ProjectList(layout, "panels", row => row.GetProperty("id").GetString()!, tools, LegacyGeometryLimit);
        var open = ProjectList(layout, "open", row => row.GetString()!, tools);
        if (hasAdditionalTools || tools.Count > 1)
        {
            tools["order"] = fullOrder;
            tools["hidden"] = fullHidden;
        }
        return (JsonSerializer.SerializeToElement(new { version = 1, panels, open }), settings,
            tools.Count > 1 ? JsonSerializer.SerializeToElement(tools) : null);
    }

    private static List<JsonElement> ProjectList(
        JsonElement layout, string name, Func<JsonElement, string> id,
        Dictionary<string, object?> tools, int limit = Limit)
    {
        var legacy = new List<JsonElement>();
        var extra = new List<JsonElement>();
        var positions = new List<int>();
        var index = 0;
        foreach (var item in layout.GetProperty(name).EnumerateArray())
        {
            if (legacy.Count < limit && LegacyPanels.Contains(id(item)))
                legacy.Add(item);
            else
            {
                extra.Add(item);
                positions.Add(index);
            }
            index++;
        }
        if (extra.Count != 0)
        {
            tools[name] = extra;
            tools[name == "panels" ? "panelPositions" : "openPositions"] = positions;
        }
        return legacy;
    }

    private static JsonElement[] ReadArray(JsonElement value) =>
        value.ValueKind == JsonValueKind.Array && value.GetArrayLength() <= Limit
            ? value.EnumerateArray().ToArray()
            : throw new ArgumentException("Invalid menu layout list");

    private static Dictionary<string, JsonElement> Properties(JsonElement value) =>
        value.EnumerateObject().ToDictionary(entry => entry.Name, entry => entry.Value);

    private static Dictionary<string, JsonElement> DefaultToolbar() => new()
    {
        ["order"] = JsonSerializer.SerializeToElement(Array.Empty<string>()),
        ["hidden"] = JsonSerializer.SerializeToElement(Array.Empty<string>()),
        ["density"] = JsonSerializer.SerializeToElement("standard"),
        ["labels"] = JsonSerializer.SerializeToElement("auto"),
    };
}

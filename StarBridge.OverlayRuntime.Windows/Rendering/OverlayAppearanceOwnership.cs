using System.Text.Json;
using System.Text.RegularExpressions;

namespace StarBridge.Desktop;

/// <summary>The current account's points ledger snapshot.</summary>
internal interface IOverlayAppearanceOwnershipSource
{
    /// <summary>Item IDs the account owns; null while they cannot be read (signed out, offline, server unavailable).</summary>
    IReadOnlySet<string>? OwnedItemIds { get; }
    bool Pending { get; }
}

/// <summary>Appearance ownership combines the points ledger and earlier SCM entitlements.</summary>
internal static class OverlayAppearanceOwnership
{
    public const string DefaultItemId = "visor.default";
    public const string NightShadowItemId = "visor.nightshade-v2";
    public const string VerdictItemId = "visor.verdict-v2";
    public const string NightfallSignalItemId = "visor.nightfall-signal";

    private sealed class NoOwnership : IOverlayAppearanceOwnershipSource
    {
        public IReadOnlySet<string>? OwnedItemIds => null;
        public bool Pending => false;
    }

    private static IOverlayAppearanceOwnershipSource _source = new NoOwnership();

    /// <summary>The ledger reader installed by the native overlay runtime.</summary>
    internal static IOverlayAppearanceOwnershipSource Source
    {
        get => Volatile.Read(ref _source);
        set => Volatile.Write(ref _source, value ?? new NoOwnership());
    }

    internal static void ClearSource(IOverlayAppearanceOwnershipSource source) =>
        Interlocked.CompareExchange(ref _source, new NoOwnership(), source);

    public static readonly IReadOnlyDictionary<OverlaySkin, string> ItemIds =
        OverlaySkinCatalog.AppearanceTable.ToDictionary(entry => entry.SavedSkin, entry => entry.ItemId);

    public static bool Owns(OverlaySkin skin, IEnumerable<string>? entitlements, Func<IReadOnlySet<string>?>? readPoints = null)
    {
        if (skin == OverlaySkin.Visor || OverlayAppearanceUnlockPolicy.IsFree(skin)) return true;
        var entitlement = OverlaySkinCatalog.AppearanceTable.FirstOrDefault(entry => entry.SavedSkin == skin)?.Entitlement;
        if (entitlement is not null &&
            (entitlements ?? []).Any(value => entitlement.Equals(value?.Trim(), StringComparison.OrdinalIgnoreCase)))
        {
            return true;
        }
        return ItemIds.TryGetValue(skin, out var id) && (readPoints is null ? Source.OwnedItemIds : readPoints())?.Contains(id) == true;
    }

    /// <summary>The merged owned item IDs for the Host (and later the points shop): one answer, the same as <see cref="Owns"/>.</summary>
    public static IReadOnlyList<string> OwnedAppearanceItemIds(IEnumerable<string>? entitlements)
    {
        var granted = entitlements?.ToArray() ?? [];
        var source = Source;
        var points = new Lazy<IReadOnlySet<string>?>(() => source.OwnedItemIds);
        return [.. ItemIds.Where(pair => Owns(pair.Key, granted, () => points.Value))
            .Select(pair => pair.Value).Order(StringComparer.Ordinal)];
    }

    // The ledger's own rule for item IDs (HK V35): the client accepts what the server accepts.
    private static readonly Regex ItemIdPattern = new("^[a-z0-9][a-z0-9._-]{0,99}$", RegexOptions.CultureInvariant);
    private static readonly HashSet<string> Sources = new(StringComparer.Ordinal) { "redeem", "gift", "code", "legacy" };

    /// <summary>
    /// Reads a <c>GET /points/owned</c> body: schemaVersion 1 only (anything else: cannot read, null); per item
    /// itemId and source are checked, acquiredAtUtc and quantity are not needed (quantity counts 1 when absent),
    /// unknown fields are ignored, malformed items are skipped. A damaged body gives null, never an exception.
    /// </summary>
    public static IReadOnlySet<string>? ParseOwned(string? json)
    {
        if (string.IsNullOrWhiteSpace(json) || json.Length > 256 * 1024) return null;
        try
        {
            using var document = JsonDocument.Parse(json);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object ||
                !root.TryGetProperty("schemaVersion", out var version) || version.ValueKind != JsonValueKind.Number ||
                !version.TryGetInt32(out var number) || number != 1 ||
                !root.TryGetProperty("items", out var items) || items.ValueKind != JsonValueKind.Array)
            {
                return null;
            }
            var owned = new HashSet<string>(StringComparer.Ordinal);
            foreach (var item in items.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object ||
                    !item.TryGetProperty("itemId", out var id) || id.ValueKind != JsonValueKind.String ||
                    !item.TryGetProperty("source", out var source) || source.ValueKind != JsonValueKind.String)
                {
                    continue;
                }
                var value = id.GetString()!;
                if (ItemIdPattern.IsMatch(value) && Sources.Contains(source.GetString()!)) owned.Add(value);
            }
            return owned;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}

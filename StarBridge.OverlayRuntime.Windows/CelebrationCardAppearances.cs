namespace StarBridge.OverlayRuntime.Windows;

using System.Collections.Frozen;

internal static class CelebrationCardAppearances
{
    internal const string DefaultId = G1CelebrationCardAppearance.AppearanceId;

    private static readonly FrozenDictionary<string, Func<CelebrationCardContent, ICelebrationCardAppearance>> Appearances =
        new Dictionary<string, Func<CelebrationCardContent, ICelebrationCardAppearance>>(StringComparer.Ordinal)
        {
            [DefaultId] = static content => new G1CelebrationCardAppearance(content)
        }.ToFrozenDictionary(StringComparer.Ordinal);

    internal static ICelebrationCardAppearance Create(string? id, CelebrationCardContent content) =>
        (id is not null && Appearances.TryGetValue(id, out var create) ? create : Appearances[DefaultId])(content);
}

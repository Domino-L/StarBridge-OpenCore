using System.Globalization;
using System.Text;

namespace StarBridge.Core.Achievements;

public readonly record struct ScmAchievementKey(string? Group, string Title)
{
    public const string Daily = "NORMAL|SPECIAL";
    public const string Holiday = "HOLIDAY";
    public const string Limited = "EVENT_LIMITED";
    public const string Hidden = "HIDDEN";

    // Hong Kong CitizenPointsCatalog (b3c3cc7) uses this explicit whitespace set.
    private const string Whitespace =
        "\u0009\u000A\u000B\u000C\u000D\u0020\u0085\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005" +
        "\u2006\u2007\u2008\u2009\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF";

    public static string? DisplayTitle(string? title)
    {
        if (title is null) return null;
        var start = 0;
        var end = 0;
        var offset = 0;
        foreach (var rune in title.EnumerateRunes())
        {
            offset += rune.Utf16SequenceLength;
            if (!IsEdgeMark(rune))
                end = offset;
            else if (end == 0)
                start = offset;
        }
        return end == 0 ? null : title[start..end];
    }

    private static bool IsEdgeMark(Rune rune) =>
        Rune.GetUnicodeCategory(rune) is UnicodeCategory.OtherSymbol or UnicodeCategory.ModifierSymbol ||
        rune.Value == 0xFE0F ||
        (rune.IsBmp && (Whitespace.Contains((char)rune.Value) || "×*·•-–—_~|".Contains((char)rune.Value)));

    public static ScmAchievementKey FromWire(string? type, string? title, string name) =>
        FromDisplayTitle(type, DisplayTitle(title) ?? name);

    public static ScmAchievementKey FromDisplayTitle(string? type, string displayTitle)
    {
        var group = type switch
        {
            "NORMAL" or "SPECIAL" => Daily,
            Holiday or Limited or Hidden => type,
            _ => null,
        };
        var title = displayTitle.AsSpan().Trim(Whitespace.AsSpan()).ToString().Normalize(NormalizationForm.FormKC);
        if (group is Holiday or Limited) title = title.TrimEnd('!', '！');
        return new(group, title);
    }

    public IEnumerable<ScmAchievementKey> Candidates()
    {
        if (Group is null) yield break;
        yield return this;
        if (Group == Holiday) yield return this with { Group = Limited };
    }
}

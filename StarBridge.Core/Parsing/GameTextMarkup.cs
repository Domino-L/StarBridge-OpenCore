// HUD emphasis is presentation only. Keep the plain text parser independent of tag balance.
using System.Text.RegularExpressions;

namespace StarBridge.Core.Parsing;

public static class GameTextMarkup
{
    private static readonly Regex Tag = new(
        @"</?[A-Za-z][A-Za-z0-9]{0,15}>", RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    internal static string Strip(string text) => Tag.Replace(text, string.Empty).Trim();
    public static string? Normalize(string raw)
    {
        if (!raw.Contains("<EM", StringComparison.Ordinal)) return null;
        var stack = new Stack<string>();
        var valid = true;
        var found = false;
        var markup = Tag.Replace(raw, match =>
        {
            var close = match.Value[1] == '/';
            var name = match.Value[(close ? 2 : 1)..^1];
            if (!name.StartsWith("EM", StringComparison.Ordinal) || name.Length == 2 ||
                name.AsSpan(2).ContainsAnyExceptInRange('0', '9')) return "";
            if (!int.TryParse(name.AsSpan(2), out _)) valid = false;
            if (close)
            {
                if (!stack.TryPop(out var open) || open != name) valid = false;
            }
            else { stack.Push(name); found = true; }
            return match.Value;
        }).Trim();
        return valid && found && stack.Count == 0 ? markup : null;
    }

    public static IReadOnlyList<(string Text, int? Emphasis)> Runs(string markup)
    {
        var result = new List<(string Text, int? Emphasis)>();
        var stack = new Stack<int>();
        var offset = 0;
        void Append(int end)
        {
            if (end > offset) result.Add((markup[offset..end], stack.TryPeek(out var n) ? n : null));
        }
        foreach (Match tag in Tag.Matches(markup))
        {
            Append(tag.Index);
            if (tag.Value.StartsWith("</EM", StringComparison.Ordinal)) stack.TryPop(out _);
            else if (tag.Value.StartsWith("<EM", StringComparison.Ordinal) &&
                int.TryParse(tag.Value.AsSpan(3, tag.Length - 4), out var n)) stack.Push(n);
            offset = tag.Index + tag.Length;
        }
        Append(markup.Length);
        return result;
    }
}

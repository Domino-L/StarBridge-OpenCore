using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace StarBridge.HostRuntime.Presence;

internal sealed record BlueprintReceipt(string Name, DateTimeOffset At, string? NotificationId,
    string? MissionId, string? ObjectiveId, string? Definition, string? NameEn = null)
{
    private const RegexOptions Options = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.NonBacktracking;
    private const string Prefix = """\A[ \t]*(?:<[0-9T:.+Z -]+>\s*)?(?:\[Notice\]\s*)?<SHUDEvent_OnNotification>\s+Added\s+notification\s+"\s*""";
    private const string Queue = """\s*(?:\[\s*(?<id>[^\]\r\n]*)\])?\s*to\s+queue\b""";
    private static readonly Regex Added = new(Prefix + @"Received\s+Blueprint\s*:(?<name>[^""\r\n]+)""" + Queue, Options);
    private static readonly Regex Chinese = new(Prefix + @"已收到(?:蓝图|藍圖) *[:：](?<name>[^""\r\n]+)\z", Options);
    private static readonly Regex Trailer = new(
        @"\A *<[0-9T:.+Z -]+> *(?<text>[^""<>\r\n]+)[:：] *""" + Queue, Options);

    // One physical successor only. Never retain the raw HUD line or its attributes.
    internal sealed record Pending(string Name, DateTimeOffset At);

    internal static BlueprintReceipt? Observe(ref Pending? pending, string line, DateTimeOffset? stamp)
    {
        if (stamp is not { } at || at == default) return null;
        if (line.Contains("已收到", StringComparison.Ordinal) && !line.Contains('\r') && !line.Contains('\n'))
        {
            var start = Chinese.Match(line);
            if (start.Success && CleanName(start.Groups["name"].Value) is { } name)
                pending = new(name, at);
        }
        return Parse(line, at);
    }

    internal static BlueprintReceipt? Finish(ref Pending? pending, string line, DateTimeOffset? stamp)
    {
        var previous = pending;
        pending = null;
        if (previous is null) return null;
        if (stamp is { } at && (at < previous.At || at - previous.At > TimeSpan.FromSeconds(2))) return null;
        var tail = stamp is null || line.Contains('\r') || line.Contains('\n') ? null : Trailer.Match(line);
        if (tail is not { Success: true })
            return new(previous.Name, previous.At, null, null, null, null);
        var text = tail.Groups["text"].Value;
        return Create(line, tail, previous.Name, previous.At, CleanName(text));
    }

    // Check raw characters before folding whitespace so tabs and invisible separators cannot disappear.
    internal static string? CleanName(string? text)
    {
        if (text is null || text.Trim().Length > 120) return null;
        foreach (var rune in text.EnumerateRunes())
        {
            if (Rune.GetUnicodeCategory(rune) is System.Globalization.UnicodeCategory.Control
                or System.Globalization.UnicodeCategory.Format or System.Globalization.UnicodeCategory.LineSeparator
                or System.Globalization.UnicodeCategory.ParagraphSeparator ||
                rune.Value is 0xFFFD or 0xFFFE or 0xFFFF or 0x115F or 0x1160 or 0x3164 or 0xFFA0) return null;
        }
        var name = string.Join(" ", text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        if (name.Length == 0) return null;
        var check = name.Normalize(NormalizationForm.FormKC);
        if (check.StartsWith('/') || check.Contains("//") || check.Contains("../") ||
            check.Contains('~') || check.Contains("file:", StringComparison.OrdinalIgnoreCase) ||
            check.EndsWith(".log", StringComparison.OrdinalIgnoreCase) ||
            HasPathShape(check)) return null;

        // A word is a continuous run of letters and numbers. Check the common script blocks.
        var latin = false;
        var greekOrCyrillic = false;
        foreach (var rune in check.EnumerateRunes())
        {
            var c = rune.Value;
            if (Rune.IsLetter(rune))
            {
                latin |= c is <= 0x02AF or >= 0x1E00 and <= 0x1EFF or >= 0x2C60 and <= 0x2C7F
                    or >= 0xA720 and <= 0xA7FF or >= 0xAB30 and <= 0xAB6F;
                greekOrCyrillic |= c is >= 0x0370 and <= 0x052F or >= 0x1C80 and <= 0x1C8F
                    or >= 0x1F00 and <= 0x1FFF or >= 0xA640 and <= 0xA69F;
                if (latin && greekOrCyrillic) return null;
            }
            else if (!Rune.IsNumber(rune))
            {
                if (c is not (' ' or '-' or '\'' or '’' or '(' or ')' or '.' or '/' or '&' or '+' or '#' or '·'))
                    return null;
                latin = greekOrCyrillic = false;
            }
        }
        return name;
    }

    // A path needs at least two separators, or a separator right after an opener/hyphen. A/B, A/ B and A /B stay valid.
    private static bool HasPathShape(string check)
    {
        var slashes = 0;
        for (var i = 0; i < check.Length; i++)
        {
            if (check[i] != '/') continue;
            slashes++;
            if (slashes >= 2 || i > 0 && check[i - 1] is '(' or '-') return true;
        }
        return false;
    }

    private static readonly Regex Fields = new(
        @"\b(?<field>MissionId|ObjectiveId|MissionDefinitionId|DefinitionId)\s*:\s*\[(?<value>[^\]\r\n]+)\]", Options);

    internal static BlueprintReceipt? Parse(string line, DateTimeOffset at)
    {
        if (!line.Contains("Blueprint", StringComparison.OrdinalIgnoreCase) || at == default || line.Contains('\r') || line.Contains('\n')) return null;
        var match = Added.Match(line);
        if (!match.Success) return null;
        var name = CleanName(match.Groups["name"].Value);
        return name is null ? null : Create(line, match, name, at, null);
    }

    private static BlueprintReceipt Create(string line, Match match, string name, DateTimeOffset at, string? nameEn)
    {
        string? mission = null, objective = null, definition = null;
        foreach (Match field in Fields.Matches(line, match.Index + match.Length))
        {
            var value = Identifier(field.Groups["value"].Value);
            switch (field.Groups["field"].Value.ToUpperInvariant())
            {
                case "MISSIONID": mission ??= value; break;
                case "OBJECTIVEID": objective ??= value; break;
                default: definition ??= value; break;
            }
        }
        return new(name, at.ToUniversalTime(), match.Groups["id"].Value.Trim() is { Length: > 0 } id ? id : null, mission, objective, definition, nameEn);
    }

    internal static string? Identifier(string text)
    {
        text = text.Trim();
        return text.Length is > 0 and <= 256 && text.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_' or '.' or '{' or '}')
            ? text : null;
    }

    internal static string Normalize(string name) =>
        string.Join(" ", name.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)).ToUpperInvariant();

    internal string Fingerprint(string key)
    {
        var evidence = NotificationId is null
            ? JsonSerializer.SerializeToUtf8Bytes(new { ticks = At.UtcTicks, key })
            : JsonSerializer.SerializeToUtf8Bytes(new { notificationId = NotificationId, key });
        return Convert.ToHexString(SHA256.HashData(evidence));
    }
}

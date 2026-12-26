using System.Text;

namespace StarBridge.Core.Fleets;

/// <summary>WPF creation validation, shared without a UI or a second membership authority.</summary>
public static class LegacyFleetCreationRules
{
    public const int MinNameLength = 1;
    public const int MaxNameLength = 32;

    // Inclusive weighted totals after width folding: 2 per unified Han ideograph
    // (including extensions), 1 per ASCII letter or digit, as for logo text.
    public const int MinCodeLength = 3;
    public const int MaxCodeLength = 10;

    // Fold full-width ASCII explicitly. FormKC would also accept e.g. circled digits.
    private static string FoldWidth(string text)
    {
        if (text.AsSpan().IndexOfAnyInRange('！', '～') < 0 && !text.Contains('　')) return text;
        return string.Create(text.Length, text, (span, source) =>
        {
            for (var i = 0; i < source.Length; i++)
                span[i] = source[i] switch
                {
                    >= '！' and <= '～' => (char)(source[i] - 0xFEE0),
                    '　' => ' ',
                    _ => source[i]
                };
        });
    }

    public static string NormalizeCode(string? value) => FoldWidth((value ?? "").Trim()).ToUpperInvariant();

    public static bool IsValidName(string value) => !value.Any(char.IsControl) &&
        value.Trim().EnumerateRunes().Count() is >= MinNameLength and <= MaxNameLength;

    // Empty values are valid while editing; ValidateForm enforces required fields on submission.
    public static bool IsNameText(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return value is null || !value.Any(char.IsControl);
        return IsValidName(value);
    }

    public static bool IsCodeText(string? value)
    {
        if (value is null) return true;
        if (value.Any(char.IsControl)) return false;
        var text = FoldWidth(value.Trim());
        if (text.Length == 0) return true;
        var length = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            if (!(rune.IsAscii && char.IsAsciiLetterOrDigit((char)rune.Value)) && !IsUnifiedIdeograph(rune.Value))
                return false;
            length += CommunityProfileEditingRules.TextUnits(rune);
            if (length > MaxCodeLength) return false;
        }
        return length >= MinCodeLength;
    }

    // CJK Unified Ideographs and extensions A–J, excluding compatibility blocks.
    private static bool IsUnifiedIdeograph(int scalar) => scalar is
        >= 0x3400 and <= 0x4DBF or >= 0x4E00 and <= 0x9FFF or
        >= 0x20000 and <= 0x2A6DF or >= 0x2A700 and <= 0x2B73F or
        >= 0x2B740 and <= 0x2B81D or >= 0x2B820 and <= 0x2CEAD or
        >= 0x2CEB0 and <= 0x2EBE0 or >= 0x2EBF0 and <= 0x2EE5D or
        >= 0x30000 and <= 0x3134A or >= 0x31350 and <= 0x33479;

    public static bool IsTime24(string value) => value.Length == 5 && value[2] == ':' &&
        int.TryParse(value[..2], out var hour) && int.TryParse(value[3..], out var minute) &&
        hour is >= 0 and <= 23 && minute is >= 0 and <= 59;

    public static FleetCreationValidation ValidateForm(string? name, string? code, string? from, string? to,
        int tagCount, int systemCount, bool showRequiredErrors = true)
    {
        var nameValid = IsNameText(name);
        var codeValid = IsCodeText(code);
        name = (name ?? "").Trim();
        code = (code ?? "").Trim();
        var timeValid = IsTime24((from ?? "").Trim()) && IsTime24((to ?? "").Trim());
        var error = showRequiredErrors && name.Length == 0 ? FleetCreationError.NameRequired :
            showRequiredErrors && code.Length == 0 ? FleetCreationError.CodeRequired :
            name.Length != 0 && !nameValid ? FleetCreationError.NameInvalid :
            code.Length != 0 && !codeValid ? FleetCreationError.CodeInvalid :
            !timeValid ? FleetCreationError.TimeInvalid :
            tagCount > LegacyFleetTagCatalog.MaxSelection ? FleetCreationError.TooManyTags :
            systemCount == 0 ? FleetCreationError.SystemRequired : FleetCreationError.None;
        return new(error == FleetCreationError.None && name.Length != 0 && code.Length != 0 &&
            nameValid && codeValid && timeValid && tagCount <= LegacyFleetTagCatalog.MaxSelection && systemCount > 0, error);
    }
}

public enum FleetCreationError { None, NameRequired, CodeRequired, NameInvalid, CodeInvalid, TimeInvalid, TooManyTags, SystemRequired }
public sealed record FleetCreationValidation(bool IsValid, FleetCreationError Error);

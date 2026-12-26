namespace StarBridge.Core.Locations;

/// <summary>
/// Star Citizen 5.0 writes a quantum target as a bare entity number that changes between
/// servers. The number is only good for matching lines of one log: it never names a place,
/// is never shown and never leaves this computer.
/// </summary>
public static class QuantumPointNumber
{
    public const string UnknownChinese = "未知地点";
    public const string UnknownEnglish = "Unknown location";

    public static bool Is(string? value)
    {
        var text = value.AsSpan().Trim();
        return text.Length is >= 9 and <= 20 && !text.ContainsAnyExceptInRange('0', '9');
    }

    /// <summary>The value, or null when it is only a number (older clients still send those).</summary>
    public static string? Named(string? value) => Is(value) ? null : value;
}

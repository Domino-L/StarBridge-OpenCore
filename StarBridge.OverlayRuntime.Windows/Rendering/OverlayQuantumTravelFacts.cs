namespace StarBridge.Desktop;

using StarBridge.HostRuntime.Telemetry;

public enum OverlayQuantumTravelPhase { Aligning, Traveling }

/// <summary>Local drive telemetry. Null progress means unknown, zero means just started.</summary>
public sealed record OverlayQuantumTravelFacts(
    OverlayQuantumTravelPhase Phase,
    string? Destination,
    double? Progress,
    double? RemainingSeconds,
    double? RemainingMeters)
{
    /// <summary>What the Host reads from the game's telemetry. Spooling and no travel show nothing (D1482).</summary>
    internal static OverlayQuantumTravelFacts? From(QuantumTravelState? state) => state?.Phase switch
    {
        QuantumTravelPhase.Aligning => new(OverlayQuantumTravelPhase.Aligning, state.Destination, state.Progress, state.RemainingSeconds, state.RemainingKm * 1000),
        QuantumTravelPhase.Traveling => new(OverlayQuantumTravelPhase.Traveling, state.Destination, state.Progress, state.RemainingSeconds, state.RemainingKm * 1000),
        _ => null,
    };

    internal double? Fraction => Progress is double value && double.IsFinite(value) ? Math.Clamp(value, 0, 1) : null;
    internal double? LineProgress => Fraction is double value ? Math.Round(value, 3, MidpointRounding.AwayFromZero) : null;
}

internal static class OverlayQuantumTravelText
{
    internal static string Mark(OverlayQuantumTravelFacts? q, string language)
    {
        var zh = language.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        var hant = language.Contains("TW", StringComparison.OrdinalIgnoreCase) || language.Contains("Hant", StringComparison.OrdinalIgnoreCase);
        if (q?.Phase == OverlayQuantumTravelPhase.Traveling)
        {
            if (q.RemainingSeconds is double seconds && seconds >= 0 && seconds < TimeSpan.MaxValue.TotalSeconds - 1)
                return (zh ? "量子 " : "QT ") + QuantumTimeLeft(seconds);
            return zh ? "量子中" : "QT";
        }
        if (q?.Phase != OverlayQuantumTravelPhase.Aligning) return "";
        var label = !zh ? "ALIGN" : hant ? "對準" : "对准";
        return q.Fraction is double fraction ? $"{label} {fraction * 100:0}%" : label + (zh ? "中" : "");
    }

    internal static string TelemetryOff(string language) =>
        !language.StartsWith("zh", StringComparison.OrdinalIgnoreCase) ? "Telemetry off" :
        language.Contains("TW", StringComparison.OrdinalIgnoreCase) || language.Contains("Hant", StringComparison.OrdinalIgnoreCase)
            ? "遙測未開啟" : "遥测未开启";

    private static string QuantumTimeLeft(double seconds)
    {
        var whole = TimeSpan.FromSeconds(Math.Ceiling(seconds));
        return whole.TotalHours >= 1 ? $"{(int)whole.TotalHours}:{whole.Minutes:00}:{whole.Seconds:00}" : $"{whole.Minutes}:{whole.Seconds:00}";
    }
}

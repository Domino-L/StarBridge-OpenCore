using System.Globalization;
using StarBridge.Core.Events;

namespace StarBridge.HostRuntime.Presence;

internal sealed partial class GameLogSessionTracker
{
    private static readonly TimeSpan CrashWindow = TimeSpan.FromSeconds(3);
    private readonly Dictionary<string, (DateTimeOffset At, FleetEventType Type, bool Awarded)> _crashEvidence = new();

    private void ObserveCrashEvidence(FleetEvent e, string line, string handle)
    {
        // Generic parser events can fall back to wall time. Require the actual log prefix.
        var end = line.IndexOf('>');
        if (e.Vehicle is not { } vehicle || !line.StartsWith('<') || end <= 1 ||
            !DateTimeOffset.TryParseExact(line.AsSpan(1, end - 1), "yyyy-MM-ddTHH:mm:ss.FFFFFFFK", CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal, out var at)) return;
        if (e.Type == FleetEventType.PlayerStoppedDrivingShip &&
            !line.Contains($"releasing control token for '{vehicle}'", StringComparison.Ordinal)) return;

        foreach (var item in _crashEvidence)
            if (at - item.Value.At > CrashWindow) _crashEvidence.Remove(item.Key);

        // A single local pilot cannot crash two different ships at the same instant.
        if (_crashEvidence.Values.Any(x => x.Awarded && (at - x.At).Duration() <= CrashWindow)) return;

        // Vehicle is the raw Model_instance pair. Validate before ClearDriver can revoke
        // occupancy. The second line may arrive after that revocation.
        if (_crashEvidence.TryGetValue(vehicle, out var previous) &&
            (at - previous.At).Duration() <= CrashWindow)
        {
            if (previous.Type == e.Type) return;
            _crashEvidence[vehicle] = (at, e.Type, true);
            FatalCollision?.Invoke(handle);
            return;
        }

        if (MatchesCrashVehicle(e with { Ship = VehicleModel(vehicle), Timestamp = at }))
            _crashEvidence[vehicle] = (at, e.Type, false);
    }
}

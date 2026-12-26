using StarBridge.Core.Events;

namespace StarBridge.HostRuntime.Presence;

internal sealed partial class GameLogSessionTracker
{
    internal event Action<string>? NarrowEscape;
    private InjuryPart _pendingInjuries;
    private readonly HashSet<string> _injuryNotifications = new(StringComparer.Ordinal);

    private void ResetInjuries()
    {
        _pendingInjuries = InjuryPart.None;
        _injuryNotifications.Clear();
    }

    private void ObserveTreatment(FleetEvent evidence)
    {
        if (_localHandle is null || _serverState != "connected") return;
        if (evidence.Type == FleetEventType.TierOneInjury)
        {
            if (evidence.NotificationId is { } id && _injuryNotifications.Add(id))
                _pendingInjuries |= evidence.Parts;
            return;
        }
        if (!evidence.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)) return;
        var treated = _pendingInjuries & evidence.Parts;
        _pendingInjuries &= ~evidence.Parts;
        if (System.Numerics.BitOperations.PopCount((uint)treated) >= 3)
            NarrowEscape?.Invoke(_localHandle);
    }
}

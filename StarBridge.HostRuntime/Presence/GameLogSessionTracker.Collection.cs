using StarBridge.Core.Events;

namespace StarBridge.HostRuntime.Presence;

internal sealed partial class GameLogSessionTracker
{
    internal event Action<string, string?>? Pickup;
    // A harvested item in hand or moved in the inventory: handle and lower-case class.
    internal event Action<string, string>? Harvested;
    // A listed drink reached the local player's hand: item class and log time. No player name leaves the tracker.
    internal event Action<string, DateTimeOffset>? DrinkInHand;

    internal bool MatchesLocalHandle(string? handle) =>
        _localHandle is not null && _localHandle.Equals(handle, StringComparison.OrdinalIgnoreCase);

    private void ObservePickup(FleetEvent evidence)
    {
        if (_localHandle is null || _serverState != "connected" ||
            !evidence.Player.Equals(_localHandle, StringComparison.OrdinalIgnoreCase)) return;
        if (evidence.Harvested is { } harvested)
        {
            foreach (var item in harvested) Harvested?.Invoke(_localHandle, item);
            return;
        }
        if (evidence.Type == FleetEventType.DrinkPickup)
        {
            if (evidence.ItemClass is { } drink && evidence.Timestamp is { } at) DrinkInHand?.Invoke(drink, at);
            return;
        }
        if (evidence.Type == FleetEventType.PearlPickup || evidence.GunClass is not null)
            Pickup?.Invoke(_localHandle, evidence.GunClass);
    }
}

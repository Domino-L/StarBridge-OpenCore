using StarBridge.Core.Events;

namespace StarBridge.Core.State;

public sealed class QuantumTravelContextTracker
{
    private static readonly TimeSpan MaximumContextAge = TimeSpan.FromHours(1);
    private QuantumTravelContext? _activeContext;
    private readonly CancelledQuantumJourneys _cancelled = new();

    public bool IsCancelledArrival(FleetEvent arrival) =>
        arrival.Type == FleetEventType.PlayerLocationChanged && IsQuantumArrivalPlaceholder(arrival.Location) &&
        _cancelled.Rejects(arrival, _activeContext?.ShipInstanceId, _activeContext?.SelectedAt);

    public FleetEvent Resolve(FleetEvent fleetEvent)
    {
        if (fleetEvent.Type == FleetEventType.PlayerNavigationCancelled)
        {
            if (fleetEvent.ShipInstanceId is null || _activeContext is null ||
                fleetEvent.ShipInstanceId == _activeContext.ShipInstanceId)
            {
                _cancelled.Stop(fleetEvent, _activeContext?.ShipInstanceId);
                _activeContext = null;
            }
            return fleetEvent;
        }

        if (fleetEvent.Type == FleetEventType.PlayerNavigationTargetChanged)
        {
            var observedContext = ObserveNavigationTarget(fleetEvent);
            return observedContext is null
                ? fleetEvent
                : fleetEvent with
                {
                    NavigationTargetSelectedAt = observedContext.SelectedAt,
                    NavigationOriginLocation = observedContext.OriginLocation
                };
        }

        if (fleetEvent.Type != FleetEventType.PlayerLocationChanged ||
            !IsQuantumArrivalPlaceholder(fleetEvent.Location))
        {
            return fleetEvent;
        }

        if (IsCancelledArrival(fleetEvent)) return fleetEvent;
        var context = _activeContext;
        _activeContext = null;
        if (context is null ||
            !IsContextCurrent(context, fleetEvent) ||
            !ShipContextMatches(context, fleetEvent))
        {
            return fleetEvent;
        }

        _cancelled.Complete(fleetEvent);
        return fleetEvent with
        {
            NavigationTarget = context.Target,
            NavigationTargetSelectedAt = context.SelectedAt,
            NavigationOriginLocation = context.OriginLocation
        };
    }

    // Leaving a seat revokes navigation proof, not the session's abort history.
    public void ClearActiveRoute() => _activeContext = null;

    public void Reset()
    {
        _cancelled.Clear();
        ClearActiveRoute();
    }

    private QuantumTravelContext? ObserveNavigationTarget(FleetEvent fleetEvent)
    {
        if (!HasKnownTarget(fleetEvent.NavigationTarget))
        {
            return null;
        }

        var target = fleetEvent.NavigationTarget!.Trim();
        if (_activeContext is not null &&
            _activeContext.Target.Equals(target, StringComparison.OrdinalIgnoreCase) &&
            ShipContextMatches(_activeContext, fleetEvent))
        {
            if (string.IsNullOrWhiteSpace(_activeContext.OriginLocation) &&
                HasKnownTarget(fleetEvent.Location))
            {
                _activeContext = _activeContext with { OriginLocation = fleetEvent.Location!.Trim() };
            }

            return _activeContext;
        }

        _activeContext = new QuantumTravelContext(
            target,
            fleetEvent.Timestamp ?? DateTimeOffset.Now,
            fleetEvent.Ship,
            fleetEvent.ShipInstanceId,
            HasKnownTarget(fleetEvent.Location) ? fleetEvent.Location!.Trim() : null);
        return _activeContext;
    }

    private static bool IsContextCurrent(QuantumTravelContext context, FleetEvent arrival)
    {
        var elapsed = (arrival.Timestamp ?? DateTimeOffset.Now) - context.SelectedAt;
        return elapsed >= TimeSpan.FromSeconds(-5) && elapsed <= MaximumContextAge;
    }

    private static bool ShipContextMatches(QuantumTravelContext context, FleetEvent arrival)
    {
        if (!string.IsNullOrWhiteSpace(context.ShipInstanceId) &&
            !string.IsNullOrWhiteSpace(arrival.ShipInstanceId))
        {
            return context.ShipInstanceId.Equals(arrival.ShipInstanceId, StringComparison.OrdinalIgnoreCase);
        }

        if (!string.IsNullOrWhiteSpace(context.Ship) &&
            !string.IsNullOrWhiteSpace(arrival.Ship))
        {
            return context.Ship.Equals(arrival.Ship, StringComparison.OrdinalIgnoreCase);
        }

        return true;
    }

    private static bool IsQuantumArrivalPlaceholder(string? location) =>
        location?.Equals("Arrived - awaiting location confirmation", StringComparison.OrdinalIgnoreCase) == true;

    private static bool HasKnownTarget(string? target) =>
        !string.IsNullOrWhiteSpace(target) &&
        !target.Equals("None", StringComparison.OrdinalIgnoreCase) &&
        !target.Equals("Unknown", StringComparison.OrdinalIgnoreCase);

    private sealed record QuantumTravelContext(
        string Target,
        DateTimeOffset SelectedAt,
        string? Ship,
        string? ShipInstanceId,
        string? OriginLocation);
}

// Arrival has an instance and event time, but no journey ID. After an abort
// require a new selection on that instance without the usual 5s clock skew.
internal sealed class CancelledQuantumJourneys
{
    private readonly Dictionary<string, DateTimeOffset> _stops = new(StringComparer.OrdinalIgnoreCase);

    internal void Stop(FleetEvent stop, string? selectedShip)
    {
        if ((stop.ShipInstanceId ?? selectedShip) is not { } id) return;
        var at = stop.Timestamp ?? DateTimeOffset.Now;
        if (_stops.TryGetValue(id, out var previous) && previous >= at) return;
        if (_stops.Count >= 256 && !_stops.ContainsKey(id))
            _stops.Remove(_stops.MinBy(pair => pair.Value).Key);
        _stops[id] = at;
    }

    internal bool Rejects(FleetEvent arrival, string? selectedShip, DateTimeOffset? selectedAt)
    {
        if (arrival.ShipInstanceId is not { } id || !_stops.TryGetValue(id, out var stoppedAt)) return false;
        return !id.Equals(selectedShip, StringComparison.OrdinalIgnoreCase) ||
               selectedAt is not { } start || start < stoppedAt ||
               arrival.Timestamp is not { } at || at < start || at <= stoppedAt;
    }

    // Only a confirmed replacement journey releases this instance's abort guard.
    internal void Complete(FleetEvent arrival)
    {
        if (arrival.ShipInstanceId is { } id) _stops.Remove(id);
    }

    internal void Clear() => _stops.Clear();
}

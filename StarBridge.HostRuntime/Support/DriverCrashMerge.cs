using System.Text.RegularExpressions;
using StarBridge.Core.Events;
using StarBridge.HostRuntime.Records;

namespace StarBridge.HostRuntime.Support;

// One local pilot. Keep the raw model_instance only as transient evidence,
// never in the presentation queue. The log clock and read clock are independent.
internal sealed class DriverCrashMerge
{
    private static readonly TimeSpan Window = TimeSpan.FromSeconds(10);
    private sealed record Anchor(string Vehicle, DateTimeOffset At);
    private sealed record Collision(string Vehicle, DateTimeOffset At, DateTimeOffset Deadline,
        string Ship, string? Place, long? Trip);
    private sealed record Candidate(LocalGameEventRecord Row, DateTimeOffset? At, bool Release, bool Exit);
    private List<Candidate> _held = [];
    private List<Anchor> _anchors = [];
    private Collision? _collision;
    private DateTimeOffset? _mergedAt;
    private (DateTimeOffset At, string Name)? _location;

    // HUD channels identify a model and owner only. Require a single open
    // local channel with an unambiguous driver instance since that join.
    private long _trip;
    private string? _channel;
    private string? _driver;
    private bool _ambiguous;

    internal DriverCrashMerge Copy()
    {
        var copy = (DriverCrashMerge)MemberwiseClone();
        copy._held = [.. _held];
        copy._anchors = [.. _anchors];
        return copy;
    }

    internal void Drain(Action<LocalGameEventRecord> emit)
    {
        foreach (var item in _held) emit(item.Row);
        _held.Clear();
        _collision = null;
        _mergedAt = null;
    }

    internal void Expire(DateTimeOffset now, Action<LocalGameEventRecord> emit)
    {
        if (_collision is { } c && now >= c.Deadline) Drain(emit);
    }

    private static bool Near(DateTimeOffset? at, DateTimeOffset anchor) =>
        at.HasValue && (at.Value - anchor).Duration() <= Window;

    internal void Start(FleetEvent e, DateTimeOffset at, string ship, DateTimeOffset now,
        Action<LocalGameEventRecord> emit)
    {
        if (e.Vehicle is not { } vehicle) return;
        Expire(now, emit);
        if (_collision is { } prior && prior.Vehicle == vehicle && Near(at, prior.At)) return;
        Drain(emit);
        var place = _location is { } loc && loc.At <= at && Near(loc.At, at) ? loc.Name : null;
        _collision = new(vehicle, at, now + Window, ship, place,
            !_ambiguous && _channel is not null && _driver == vehicle ? _trip : null);
    }

    internal void Destroyed(string line, DateTimeOffset at, string? self, Action<LocalGameEventRecord> emit)
    {
        // Unlike detailed gameplay records, nickname owners cannot qualify.
        if (string.IsNullOrEmpty(self) || !self.All(char.IsAsciiDigit) || self.All(c => c == '0')) return;
        Match match;
        try { match = GameplayLogObservation.Destroyed.Match(line); }
        catch (RegexMatchTimeoutException) { return; }
        if (!match.Success || match.Groups["owner"].Value != self) return;
        var vehicle = match.Groups["model"].Value + "_" + match.Groups["id"].Value;
        // Destruction can precede the pilot signal. Bound the lookback even
        // for non-monotonic logs, and check actual timestamps at merge time.
        if (_anchors.Count == 16) _anchors.RemoveAt(0);
        _anchors.Add(new(vehicle, at));
        TryMerge(emit);
    }

    internal void Record(FleetEvent e, LocalGameEventRecord row, Func<string?, string> location,
        Action<LocalGameEventRecord> emit)
    {
        var localChannel = e.ShipOwner is not null &&
            e.Player.Equals(e.ShipOwner, StringComparison.OrdinalIgnoreCase);
        switch (e.Type)
        {
            case FleetEventType.PlayerLocationChanged:
                _location = e.Timestamp is { } at && e.LocationEvidenceScore >= 90 &&
                    e.Location is not (null or "" or "Unknown" or "None") ? (at, location(e.Location)) : null;
                break;
            case FleetEventType.PlayerEnteredShip:
                _trip++;
                _ambiguous = _channel is not null;
                _channel = localChannel ? e.Ship : null;
                _driver = null;
                break;
            case FleetEventType.PlayerControllingShip:
                if (_channel is not null)
                {
                    if (_channel != e.Ship || (_driver is not null && _driver != e.Vehicle))
                        _ambiguous = true;
                    _driver = e.Vehicle;
                }
                break;
            case FleetEventType.PlayerOffline:
                Drain(emit);
                _anchors.Clear();
                _location = null;
                _channel = _driver = null;
                break;
            case FleetEventType.PlayerRespawned:
                _location = null;
                _channel = _driver = null;
                break;
        }

        var exit = e.Type == FleetEventType.PlayerExitedShip && localChannel && !_ambiguous &&
            _channel == e.Ship && _collision?.Trip == _trip;
        if (e.Type == FleetEventType.PlayerExitedShip && _channel == e.Ship && localChannel)
            _channel = _driver = null;

        if (_collision is not { } crash || e.Type is not (FleetEventType.PlayerStoppedDrivingShip or
            FleetEventType.PlayerExitedShip or FleetEventType.PlayerDied))
        {
            emit(row);
            return;
        }
        // The matching HUD notification can follow all four signals.
        if (_mergedAt is { } merged)
        {
            if (!exit || !Near(e.Timestamp, merged)) emit(row);
            return;
        }
        if (_held.Count >= LocalGameEventJournal.MaximumEntries)
        {
            Drain(emit);
            emit(row);
            return;
        }
        _held.Add(new(row, e.Timestamp,
            e.Type == FleetEventType.PlayerStoppedDrivingShip && e.Vehicle == crash.Vehicle, exit));
        TryMerge(emit);
    }

    private void TryMerge(Action<LocalGameEventRecord> emit)
    {
        if (_collision is not { } crash || _mergedAt is not null) return;
        foreach (var anchor in _anchors)
        {
            if (anchor.Vehicle != crash.Vehicle || !Near(crash.At, anchor.At)) continue;
            var release = _held.FindIndex(x => x.Release && Near(x.At, anchor.At));
            var death = _held.FindIndex(x => x.Row.EventType == nameof(FleetEventType.PlayerDied) &&
                Near(x.At, anchor.At));
            if (release < 0 || death < 0) continue;

            var merged = new FleetEvent(FleetEventType.DriverCrash, "LocalPlayer", crash.Ship, crash.Place);
            for (var i = 0; i < _held.Count; i++)
            {
                var item = _held[i];
                if (i == Math.Min(release, death))
                    emit(new(LocalGameEventJournal.Classify(merged.Type), merged.Type.ToString(),
                        LocalGameEventPresentation.Title(merged, s => s ?? "", s => s ?? ""),
                        LocalGameEventPresentation.Detail(merged), DisplayValue: crash.Ship,
                        DisplayPlayer: item.Row.DisplayPlayer));
                if (i != release && i != death && !(item.Exit && Near(item.At, anchor.At))) emit(item.Row);
            }
            _mergedAt = anchor.At;
            _held.Clear();
            _anchors.Clear();
            return;
        }
    }
}

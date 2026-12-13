using System.Text.Json;

namespace StarBridge.HostRuntime.Communities;

internal sealed record OfficialFleetOverlayAuthor(string Sender, string Callsign, string Display);
internal sealed record OfficialFleetOverlayChat(JsonElement Page, IReadOnlyDictionary<long, OfficialFleetOverlayAuthor>? Authors = null,
    Func<IReadOnlySet<long>>? ReadVisibleAuthors = null);

internal sealed partial class CommunityClient
{
    private sealed record DisplayIdentity(string Callsign, string? AvatarVersion, string IdentityVersion);
    private sealed record DisplayObservation(long Started, DisplayIdentity? Identity);
    private sealed record DisplayScope(long Epoch)
    {
        internal Dictionary<string, DisplayObservation> Observations { get; } = new(StringComparer.Ordinal);
    }

    private readonly object _officialChatDisplayGate = new();
    private readonly Dictionary<string, DisplayScope> _officialChatDisplay = new(StringComparer.Ordinal);
    private long _officialChatDisplayEpoch;

    private long CaptureOfficialChatDisplayEpoch(string scope)
    {
        lock (_officialChatDisplayGate)
        {
            if (!_officialChatDisplay.TryGetValue(scope, out var display))
                _officialChatDisplay.Add(scope, display = new(++_officialChatDisplayEpoch));
            return display.Epoch;
        }
    }

    internal void ClearOfficialChatAuthorDisplay()
    {
        lock (_officialChatDisplayGate)
        {
            _officialChatDisplay.Clear();
        }
    }

    private void RevokeOfficialChatAuthorDisplay(string scope, long epoch)
    {
        lock (_officialChatDisplayGate)
        {
            if (_officialChatDisplay.GetValueOrDefault(scope)?.Epoch == epoch)
                _officialChatDisplay.Remove(scope);
        }
    }

    private void RecordRevokedOfficialChatAuthors(string scope, long epoch, long started,
        IReadOnlyDictionary<string, OfficialAuthorObservation> observations)
    {
        lock (_officialChatDisplayGate)
        {
            if (!_officialChatDisplay.TryGetValue(scope, out var display) || display.Epoch != epoch) return;
            foreach (var (sender, observation) in observations)
                if (observation.RevokesOverlayDisplay) RecordOfficialChatAuthor(display, sender, started, null);
        }
    }

    private static bool RecordOfficialChatAuthor(DisplayScope display, string sender, long started, DisplayIdentity? identity)
    {
        if (display.Observations.TryGetValue(sender, out var old) && old.Started > started) return false;
        // A revocation also fences off an older, still in-flight visible response.
        display.Observations[sender] = new(started, identity);
        return true;
    }

    private IReadOnlyDictionary<long, OfficialFleetOverlayAuthor> UpdateOfficialChatAuthorDisplay(long epoch, string scope, string targetRef,
        long started, IReadOnlyDictionary<string, OfficialAuthorObservation>? observations,
        IEnumerable<(long Sequence, string Sender)> messages, bool overlay)
    {
        var projected = new Dictionary<long, OfficialFleetOverlayAuthor>();
        lock (_officialChatDisplayGate)
        {
            if (!_officialChatDisplay.TryGetValue(scope, out var display) || display.Epoch != epoch) return projected;
            if (!OfficialAuthorProjectionEnabled(targetRef, preview: false))
            {
                _officialChatDisplay.Remove(scope);
                return projected;
            }
            var now = _identityClock.GetUtcNow();
            var current = new HashSet<string>(StringComparer.Ordinal);

            // Remember visible results only while their original deadline is still ahead of the display clock.
            if (observations is not null)
                foreach (var (sender, observation) in observations)
                    if (observation.Current(now) && observation.Until > now &&
                        RecordOfficialChatAuthor(display, sender, started,
                            new(observation.Callsign!, observation.AvatarVersion, observation.IdentityVersion!)))
                        current.Add(sender);
            if (overlay)
                foreach (var (sequence, sender) in messages)
                    if (display.Observations.GetValueOrDefault(sender)?.Identity is { } identity)
                        projected.Add(sequence, new(sender, identity.Callsign, current.Contains(sender) ? "current" : "remembered"));
        }
        return projected;
    }

    private IReadOnlySet<long> ValidateOfficialChatAuthorDisplay(string scope, long epoch,
        string targetRef, IReadOnlyDictionary<long, OfficialFleetOverlayAuthor> authors)
    {
        lock (_officialChatDisplayGate)
        {
            if (!_officialChatDisplay.TryGetValue(scope, out var display) || display.Epoch != epoch)
                return new HashSet<long>();
            if (!OfficialAuthorProjectionEnabled(targetRef, preview: false))
            {
                _officialChatDisplay.Remove(scope);
                return new HashSet<long>();
            }
            return authors.Where(row => display.Observations.GetValueOrDefault(row.Value.Sender)?.Identity?.Callsign == row.Value.Callsign)
                .Select(row => row.Key).ToHashSet();
        }
    }
}

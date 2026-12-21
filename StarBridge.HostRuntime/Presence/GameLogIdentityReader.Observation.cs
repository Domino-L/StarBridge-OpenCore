using System.Globalization;
using StarBridge.Core.Identity;
using StarBridge.Core.Parsing;

namespace StarBridge.HostRuntime.Presence;

public sealed partial class GameLogIdentityReader
{
    private void Observe(string line, GameProcessSession? process, DateTimeOffset now, bool? contractLive = null)
    {
        var recent = process is null;
        if (_session?.SkipBlockedContractLine(line) == true) { _contractNotification = null; return; }
        if (_session?.TracksContracts == true && contractLive is null &&
            ObserveContractNotification(line, process, now))
        {
            // HUD evidence keeps the first timestamp, but the session clock
            // advances through its last valid physical continuation line.
            if (!recent && TryObservationTimestamp(line, process, now, out var physical))
            {
                LastContractTimestamp = physical;
                if (!_following || _lineStart < _liveFrom) ReplayThrough = physical;
            }
            return;
        }
        if (_strictLocalEvidence) { ObserveStrict(line, process!, now, contractLive); return; }
        var containsIdentity = line.Contains("nickname=", StringComparison.Ordinal);
        var containsQuit = line.Contains("SystemQuit", StringComparison.Ordinal);
        var observeSession = _journal is not null || containsIdentity || containsQuit ||
            _session is not null && (_session.TracksContracts || GameLogSessionTracker.MightContainEvidence(line));
        if (!observeSession) return;
        if (!TryObservationTimestamp(line, process, now, out var timestamp)) {
            if (recent && containsIdentity) _invalidIdentityEvidence = true;
            return;
        }
        var live = contractLive ?? (!recent && _following && _lineStart >= _liveFrom);
        if (!recent && _contractFirstTimestamp is null)
        {
            _contractFirstTimestamp = timestamp;
            _contractCoverageFromStart = timestamp <= process!.StartedAt!.Value.AddSeconds(2);
        }
        if (!recent && _session?.TracksContracts == true)
        {
            LastContractTimestamp = timestamp;
            if (!live) ReplayThrough = timestamp;
            if (line.Contains("<Channel Disconnected>", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase))
                ContractSessionEnded?.Invoke(timestamp, live);
        }
        _session?.Observe(line, live: live, stamp: timestamp);
        if (line.Contains("SystemQuit", StringComparison.Ordinal) && line.Contains("CSystem::Quit", StringComparison.Ordinal))
        {
            _quit = true;
            PresenceInvalidated?.Invoke("quit");
            _session?.Reset();
        }
        if (!containsIdentity)
        {
            return;
        }
        var match = Identity.Match(line);
        if (!match.Success || !IdentityBindingPolicy.IsValidGameName(match.Groups["handle"].Value) ||
            match.Groups["id"].Value.All(c => c == '0')) {
            if (recent) _invalidIdentityEvidence = true;
            return;
        }
        if (recent) {
            if (_recentIdentityAt is { } previous && timestamp < previous) return;
            if (_recentIdentityAt != timestamp) _identities.Clear();
            _recentIdentityAt = timestamp;
        }
        // Same timestamp/session and valid nickname/playerGEID rules as the snapshot.
        // Observe even after the snapshot reaches its two-entry limit.
        ObserveHandle(match.Groups["handle"].Value);
        if (_identities.Count < 2)
            _identities.TryAdd((match.Groups["handle"].Value.ToLowerInvariant(), match.Groups["id"].Value),
                match.Groups["handle"].Value);
    }

    private static bool TryObservationTimestamp(string line, GameProcessSession? process, DateTimeOffset now,
        out DateTimeOffset timestamp)
    {
        timestamp = default;
        if (line.Length < 22 || line[0] != '<') return false;
        var end = line.IndexOf('>');
        return end is >= 20 and <= 40 &&
            DateTimeOffset.TryParse(line.AsSpan(1, end - 1), CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out timestamp) &&
            (process is null || timestamp >= process.StartedAt!.Value.AddSeconds(-2)) &&
            timestamp <= now.AddSeconds(5);
    }

    private void ObserveStrict(string line, GameProcessSession process, DateTimeOffset now, bool? contractLive)
    {
        var state = LocalGameIdentityLine.Parse(line, now, out var identity);
        var quit = line.Contains("<SystemQuit>", StringComparison.OrdinalIgnoreCase) &&
            line.Contains("CSystem::Quit", StringComparison.OrdinalIgnoreCase);
        if (!LocalGameIdentityLine.TryTimestamp(line, now, out var at, out var resolution))
        { if (state == LocalGameIdentityLineState.Invalid || quit) _invalidIdentityEvidence = true; return; }
        if (!LocalGameIdentityLine.MeetsSessionTime(new("", "", at) { ResolutionTicks = resolution },
            process!.StartedAt!.Value, process.StartedAt.Value, now)) return;
        if (state == LocalGameIdentityLineState.Invalid) { _invalidIdentityEvidence = true; return; }
        if (quit)
        {
            _quit = true;
            _session?.Reset();
            return;
        }
        // A remote/unrelated nickname must not change the session tracker's
        // local identity while the strict identity observer ignores it.
        if (state == LocalGameIdentityLineState.Unrelated &&
            line.Contains("nickname", StringComparison.OrdinalIgnoreCase)) return;
        var live = contractLive ?? (_following && _lineStart >= _liveFrom);
        _session?.Observe(line, live: live);
        if (identity is not null) ObserveHandle(identity.Handle);
        if (identity is not null && _identities.Count < 2)
            _identities.TryAdd((identity.Handle.ToLowerInvariant(), identity.PlayerId), identity.Handle);
    }
}

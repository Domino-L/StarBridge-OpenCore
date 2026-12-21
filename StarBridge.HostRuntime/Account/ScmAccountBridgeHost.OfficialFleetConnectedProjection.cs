using System.Text.Json;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    internal async Task<JsonElement> ProjectConnectedMembersAsync(BridgeAccountContext owner, long generation,
        string source, Func<OfficialFleetConnectedSnapshot?> snapshot, CancellationToken token,
        Action<DateTimeOffset>? validUntil = null, Action<Action<int>>? continuation = null)
    {
        long epoch;
        lock (_fleetNavigationGate) epoch = _fleetNavigationEpoch;
        var captured = snapshot();
        bool Matches() => ObservedOfficialFleetSource(owner, generation) == source &&
            OfficialFleetConnectedProjection.Matches(captured, owner, generation, source) && snapshot() == captured;
        if (!Matches()) return OfficialFleetConnectedProjection.Unavailable(source);
        void ScopeCurrent()
        {
            RequireFleetNavigationCurrent(owner, generation, source, epoch, OfficialFleetMemberIdentity.Invalid);
            if (!Matches()) throw OfficialFleetMemberIdentity.Invalid();
        }
        void Current() { token.ThrowIfCancellationRequested(); ScopeCurrent(); }
        Current();
        var observations = new Dictionary<long, OfficialFleetMemberIdentityObservation>();
        // The identity endpoint accepts at most 100 IDs per request; the list itself
        // has no 100-member cap. Never query SCM's paged directory for this source.
        foreach (var batch in captured!.Members.Select(row => row.MemberId).Chunk(100))
        {
            var resolved = await ReadConnectedFleetIdentitiesAsync(new(owner, generation), source, batch, token, Current)
                .ConfigureAwait(false);
            Current();
            foreach (var pair in resolved) observations.Add(pair.Key, pair.Value);
        }
        OfficialFleetMemberIdentityObservation.EnsureCurrent(observations.Values, _oauth.OfficialFleetIdentityObservationClock);
        Current();
        // Same dated observations as a directory read: cards can reuse every
        // resolved identity, including members beyond the first directory page.
        ConnectedFleetActivity?.Remember(new(owner, generation), source, observations.Values);
        var result = OfficialFleetConnectedProjection.Build(captured, observations,
            id => OfficialFleetMemberReference(generation, source, id));
        void Continue(int offset)
        {
            ScopeCurrent();
            OfficialFleetMemberIdentityObservation.EnsureCurrent(observations.Values, _oauth.OfficialFleetIdentityObservationClock);
            // Register only the returned frame's entries in the existing bounded profile cache.
            var visible = captured.Members.Where(row => observations.GetValueOrDefault(row.MemberId)?.Identity.CanMatchRealtime == true)
                .Skip(offset).Take(100).Select(row => observations[row.MemberId].Identity).ToDictionary(row => row.MemberId);
            RememberFleetProfileTargets(owner, generation, source, epoch, visible);
            ScopeCurrent();
        }
        Current();
        var dated = observations.Values.Where(row => !row.Identity.IsUnavailable).ToArray();
        validUntil?.Invoke(dated.Length == 0 ? _oauth.OfficialFleetIdentityObservationClock.GetUtcNow().AddSeconds(5) :
            dated.Min(row => row.IdentityValidUntilUtc));
        continuation?.Invoke(Continue);
        return result;
    }
}

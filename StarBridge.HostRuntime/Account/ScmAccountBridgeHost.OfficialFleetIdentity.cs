using StarBridge.HostRuntime.Auth;
using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed record FleetProfileTarget(BridgeAccountContext Owner, long Generation, string SourceRef,
        OfficialFleetMemberIdentity Identity, long NavigationEpoch);
    private readonly object _fleetProfileTargetGate = new();
    private readonly Dictionary<string, FleetProfileTarget> _fleetProfileTargets = new(StringComparer.Ordinal);

    private string? FindActivityAuthorProfileReference(BridgeAccountContext owner, long generation, string scopeId, string subject)
    {
        // Activity names alone do not prove the G1 member linkage or profile-entry permission.
        var source = "officialFleet:" + scopeId;
        lock (_fleetNavigationGate)
        lock (_fleetProfileTargetGate)
        {
            if (_disposed || owner != CurrentContext || generation != Generation ||
                _fleetMembershipKnown && _fleetObservedSource != source) return null;
            foreach (var (reference, target) in _fleetProfileTargets)
                if (target.Owner == owner && target.Generation == generation && target.SourceRef == source &&
                    target.NavigationEpoch == _fleetNavigationEpoch && target.Identity.BusinessSubjectId == subject)
                    return reference;
            return null;
        }
    }

    private void ClearOfficialFleetProfileTargets(BridgeAccountContext? owner = null, long? generation = null)
    {
        lock (_fleetProfileTargetGate)
        {
            if (owner is null) { _fleetProfileTargets.Clear(); return; }
            foreach (var key in _fleetProfileTargets.Where(pair =>
                pair.Value.Owner == owner && pair.Value.Generation == generation).Select(pair => pair.Key).ToArray())
                _fleetProfileTargets.Remove(key);
        }
    }

    private void RememberFleetProfileTargets(BridgeAccountContext owner, long generation, string sourceRef, long epoch,
        IReadOnlyDictionary<long, OfficialFleetMemberIdentity> identities)
    {
        lock (_fleetNavigationGate)
        lock (_fleetProfileTargetGate)
        {
            RequireFleetNavigationCurrent(owner, generation, sourceRef, epoch, OfficialFleetReadModel.Invalid);
            foreach (var identity in identities.Values)
            {
                var reference = OfficialFleetMemberReference(generation, sourceRef, identity.MemberId);
                _fleetProfileTargets.Remove(reference);
                if (!identity.CanOpenProfile) continue;
                while (_fleetProfileTargets.Count >= 500) _fleetProfileTargets.Remove(_fleetProfileTargets.Keys.First());
                _fleetProfileTargets.Add(reference, new(owner, generation, sourceRef, identity, epoch));
            }
        }
    }

    internal Task<IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation>> ReadConnectedFleetIdentitiesAsync(
        OfficialFleetConnectedTarget viewer, string source, long[] ids, CancellationToken token, Action current) =>
        ReadFleetIdentityObservationsAsync(viewer.Owner, viewer.Generation, source, ids, token, current, rememberForActivity: false);

    private async Task<IReadOnlyDictionary<long, OfficialFleetMemberIdentity>> ReadFleetIdentitiesAsync(
        BridgeAccountContext owner, long generation, string sourceRef, IReadOnlyCollection<long> ids, CancellationToken token,
        Action? current = null, bool optionalResource = false)
    {
        try
        {
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.OwnerFence);
            RequireFleetReadOwner(owner, generation);
            current?.Invoke();
            if (ids.Count == 0) return new Dictionary<long, OfficialFleetMemberIdentity>();
            var session = RequireSession(owner);
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.G1Read);
            var result = await _oauth.ReadOfficialFleetMemberIdentitiesAsync(session, sourceRef, ids, token, current, optionalResource);
            AccountReadTiming.Checkpoint(MemberReadCheckpoint.OwnerFence);
            RequireFleetReadOwner(owner, generation);
            current?.Invoke();
            RequireSameSession(session, result.ActiveSession);
            _session = result.ActiveSession;
            ConnectedFleetActivity?.RememberRestrictions(new(owner, generation), sourceRef, result.Result.Values);
            return result.Result;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (ScmApiAuthenticationException error)
        {
            Privacy.OfficialMemberReadObservation.Failure(error);
            AccountReadTiming.G1Failure(error);
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (AccountBridgeHostException error) { AccountReadTiming.G1Failure(error); throw; }
        catch (ScmApiForbiddenException error)
        {
            Privacy.OfficialMemberReadObservation.Failure(error);
            AccountReadTiming.G1Failure(error);
            throw OfficialFleetReadFailures.FromException(error, token);
        }
        catch (Exception error) when (error is HttpRequestException or IOException or InvalidOperationException or
            System.Text.Json.JsonException or KeyNotFoundException or FormatException or OverflowException or
            OperationCanceledException or ArgumentException or TimeoutException)
        {
            // Unknown privacy/linkage must clear former identities, not retain
            // them as a transient public-directory failure or fall back to SCM.
            Privacy.OfficialMemberReadObservation.Failure(error);
            AccountReadTiming.G1Failure(error);
            throw OfficialFleetMemberIdentity.Invalid();
        }
    }

    private async Task<string> ResolveOfficialFleetProfileTargetAsync(AvatarTarget target,
        BridgeAccountContext owner, long generation, CancellationToken token,
        Action<OfficialFleetMemberIdentity>? resolved = null)
    {
        FleetProfileTarget? known;
        static AccountBridgeHostException Forbidden() => new(AccountBridgeStableErrors.OfficialFleetReadForbidden);
        lock (_fleetNavigationGate)
        {
            if (_fleetMembershipKnown && _fleetObservedSource != target.Context) throw Forbidden();
            lock (_fleetProfileTargetGate) _fleetProfileTargets.TryGetValue(target.Reference, out known);
            if (known is null || known.Owner != owner || known.Generation != generation || known.SourceRef != target.Context)
                throw new AccountBridgeHostException("profile.visitor_not_visible");
        }
        void Current() => RequireFleetNavigationCurrent(owner, generation, known.SourceRef, known.NavigationEpoch, Forbidden);
        var identities = await ReadFleetIdentitiesAsync(owner, generation, known.SourceRef, [known.Identity.MemberId], token, Current);
        var fresh = identities[known.Identity.MemberId];
        if (!fresh.CanOpenProfile || fresh.BusinessSubjectId != known.Identity.BusinessSubjectId)
        {
            lock (_fleetProfileTargetGate)
                if (_fleetProfileTargets.TryGetValue(target.Reference, out var current) && ReferenceEquals(current, known))
                    _fleetProfileTargets.Remove(target.Reference);
            throw new AccountBridgeHostException("profile.visitor_not_visible");
        }
        Current();
        resolved?.Invoke(fresh);
        return fresh.BusinessSubjectId!;
    }

    private async Task<string> OfficialFleetSocialViewerAsync(BridgeAccountContext owner, long generation, CancellationToken token)
    {
        RequireFleetReadOwner(owner, generation);
        var session = RequireSession(owner);
        lock (_fleetViewerGate)
            if (_fleetViewer is { } known && known.Generation == generation && known.Subject == session.Subject)
                return known.BusinessSubjectId;
        var identity = await _oauth.LoadBusinessIdentityAsync(session, token, () => RequireFleetReadOwner(owner, generation));
        RequireFleetReadOwner(owner, generation);
        RequireSameSession(session, identity.ActiveSession);
        _session = identity.ActiveSession;
        lock (_fleetViewerGate) _fleetViewer = (generation, session.Subject, identity.BusinessSubjectId);
        return identity.BusinessSubjectId;
    }
}

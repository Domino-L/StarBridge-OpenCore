using StarBridge.HostRuntime.OfficialFleet;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private readonly object _fleetViewerGate = new();
    private (long Generation, string Subject, string BusinessSubjectId)? _fleetViewer;

    // Marks only the viewer's own Java-verified visible row, so the shared board opens
    // the viewer's own page instead of a visitor read. Names never prove self. Any
    // identity-read failure leaves every row as an ordinary member. Such a failure is
    // not membership evidence, so it never revokes navigation or fails the page;
    // a real departure is still caught by the navigation fences around this read.
    private async Task<long?> FindOfficialFleetSelfAsync(BridgeAccountContext owner, long generation,
        IReadOnlyDictionary<long, OfficialFleetMemberIdentity> identities, FleetNavigationRead use, CancellationToken token)
    {
        if (!identities.Values.Any(row => row.HasBusinessIdentity)) return null;
        var viewer = await FindOfficialFleetViewerAsync(owner, generation, use, token);
        return SelectOfficialFleetSelf(identities, viewer);
    }

    private static long? SelectOfficialFleetSelf(IReadOnlyDictionary<long, OfficialFleetMemberIdentity> identities, string? viewer)
    {
        if (viewer is null) return null;
        var self = identities.Values.Where(row => row.HasBusinessIdentity && row.BusinessSubjectId == viewer).ToArray();
        return self.Length == 1 ? self[0].MemberId : null;
    }

    private async Task<string?> FindOfficialFleetViewerAsync(BridgeAccountContext owner, long generation,
        FleetNavigationRead use, CancellationToken token)
    {
        try
        {
            RequireFleetNavigationCurrent(owner, generation, use);
            var session = RequireSession(owner);
            var participant = Volatile.Read(ref _participantIdentity);
            string? viewer = participant is { } verified && verified.Owner == owner && verified.Generation == generation
                ? verified.SubjectId : null;
            lock (_fleetViewerGate)
                if (_fleetViewer is { } known && known.Generation == generation && known.Subject == session.Subject)
                    viewer = known.BusinessSubjectId;
            if (viewer is null)
            {
                using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
                budget.CancelAfter(TimeSpan.FromSeconds(5));
                RequireFleetNavigationCurrent(owner, generation, use);
                var identity = await _oauth.LoadBusinessIdentityAsync(session, budget.Token,
                    () => RequireFleetNavigationCurrent(owner, generation, use));
                RequireFleetNavigationCurrent(owner, generation, use);
                RequireSameSession(session, identity.ActiveSession);
                _session = identity.ActiveSession;
                viewer = identity.BusinessSubjectId;
                lock (_fleetViewerGate) _fleetViewer = (generation, session.Subject, viewer);
            }
            token.ThrowIfCancellationRequested();
            RequireFleetNavigationCurrent(owner, generation, use);
            return viewer;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (AccountBridgeHostException) { throw; }
        catch (Exception error) when (error is HttpRequestException or IOException or InvalidOperationException or
            System.Text.Json.JsonException or OperationCanceledException or TimeoutException)
        {
            RequireFleetNavigationCurrent(owner, generation, use);
            return null;
        }
    }
}

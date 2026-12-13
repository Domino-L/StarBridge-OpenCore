using StarBridge.HostRuntime.Hangar;
using StarBridge.HostRuntime.Privacy;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed record HangarDefaultsBinding(SharingDefaultsInitializer Initializer, LocalPrivacyStore Privacy,
        Func<BridgeAccountContext, long, bool> PublicationAllowed, Action<long> Notify);
    private sealed record HangarDefaultsScan(BridgeAccountContext Owner, long Generation, long Revision);
    private HangarDefaultsBinding? _hangarDefaults;
    private HangarDefaultsScan? _hangarDefaultsScan;

    internal void ConfigureHangarSharingDefaults(SharingDefaultsInitializer defaults, LocalPrivacyStore privacy,
        Func<BridgeAccountContext, long, bool> publicationAllowed, Action<long> notify) =>
        _hangarDefaults = new(defaults, privacy, publicationAllowed, notify);

    private async Task<bool> InitializeHangarSharingDefaultsAsync(BridgeAccountContext owner, long generation, long revision,
        long observed, CancellationToken token)
    {
        if (_hangarDefaults is not { } defaults || _communities is not { } client || _sharingHangarSource is not { } source) return false;
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(TimeSpan.FromSeconds(25));
        token = budget.Token;
        try
        {
            bool Eligible() => !_disposed && Generation == generation && !BusinessStartupDeferred &&
                !_reauthorizationRequired && !_credentialTemporarilyUnavailable &&
                defaults.Privacy.PublicationGeneration(owner) == observed && defaults.PublicationAllowed(owner, generation);
            if (token.IsCancellationRequested || !Eligible()) return false;
            CheckScan(source(owner));
            var scan = new HangarDefaultsScan(owner, generation, revision);
            if (Interlocked.Exchange(ref _hangarDefaultsScan, scan) == scan) return false;
            var session = RequireRelaySession(owner);
            // Keep automatic editors isolated from the user's open or pending editor.
            var scope = "hangar-default:" + FriendScope(owner, generation);
            // Regular community audiences are saved per membership by the join
            // flow. The account-wide initializer cannot distinguish new joins,
            // missing choices and an explicitly declined membership.
            return await defaults.Initializer.InitializeHangarAsync(owner, generation, Eligible,
                community: null,
                (current, complete, guard, ct) => Run(current, ct, (bearer, check, local, prepare, activeToken) =>
                    client.InitializeOfficialHangarAsync(bearer, scope, check, local, complete, activeToken, prepare, guard,
                        inventoryCurrent => (send, sendToken) =>
                            SendWithSharingConsentAsync(owner, generation, inventoryCurrent, send, sendToken, observed))),
                () => defaults.Notify(generation), token);

            async Task<T> Run<T>(Action eligible, CancellationToken ct,
                Func<string, Action, Func<LocalHangarSnapshot>, Func<CancellationToken, Task>, CancellationToken, Task<T>> apply)
            {
                Current();
                CheckScan(source(owner));
                var result = await SendRelayRequestAsync<T>(session, (active, requestToken) =>
                    apply(active.AccessToken, Current, Local, Prepare, requestToken), ct);
                Current();
                CommitSharingSession(session, result.ActiveSession);
                session = RequireRelaySession(owner);
                return result.Result;

                void Current()
                {
                    ct.ThrowIfCancellationRequested();
                    eligible();
                    RequireSameRelaySession(RequireRelaySession(owner), session);
                }

                async Task Prepare(CancellationToken requestToken)
                {
                    Current();
                    // Plan 乙: no ship key is needed to publish to Japan (local IDs). The other "do not write
                    // this time" cases stay: eligibility (consent, session, generation) and a complete saved scan.
                    CheckScan(source(owner));
                    await Task.CompletedTask;
                    Current();
                }

                LocalHangarSnapshot Local()
                {
                    Current();
                    var scan = source(owner);
                    CheckScan(scan);
                    return ShipKeyGate.Publishable(ShipKeyGate.Choice.LocalIds, scan);
                }
            }

            void CheckScan(LocalHangarSnapshot scan)
            {
                if (scan.Revision < 1 || scan.Revision != revision || scan.Partial || scan.SavedAt is null)
                    throw new LocalHangarStoreException("hangar.complete_scan_required", "A saved complete hangar is required.");
            }
        }
        catch (Exception error) when (error is AccountBridgeHostException or LocalHangarStoreException or LocalPrivacyException or
            BridgeStaleGenerationException or IOException or UnauthorizedAccessException or OperationCanceledException) { return false; }
    }
}

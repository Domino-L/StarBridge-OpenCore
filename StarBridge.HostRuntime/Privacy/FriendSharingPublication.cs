using StarBridge.Core.Friends;
using StarBridge.Core.Presence;

namespace StarBridge.HostRuntime.Privacy;

internal sealed record FriendSharingPublicationSnapshot(PrivacyPublicationInput Input,
    long Revision, FriendSharedFields Fields, bool Consent, PlayerPresenceVisibilityMode Visibility)
{
    internal bool Enabled => Consent && Input.IdentityConfirmed && Revision > 0 &&
        Fields != FriendSharedFields.None && !RequiresOffline(Visibility);

    internal static bool RequiresOffline(PlayerPresenceVisibilityMode visibility) =>
        visibility is not (PlayerPresenceVisibilityMode.Online or PlayerPresenceVisibilityMode.InGame);
}

/// <summary>Uses the existing Game.log snapshot and scoped app inactivity; never creates a second game listener.</summary>
internal static class FriendSharingPublicationSource
{
    internal static FriendSharingSource Build(FriendSharingPublicationSnapshot state)
    {
        new FriendSharingPreferences(state.Fields).Validate();
        if (!state.Enabled) throw new InvalidOperationException("Friend publication is not authorized.");
        var game = state.Input.Game;
        var playing = state.Input.GameVersion is not null;
        var connected = playing && game.Server.State == "connected";
        bool Has(FriendSharedFields fields) => (state.Fields & fields) != 0;
        var needsServer = Has(FriendSharedFields.ServerRelation | FriendSharedFields.ServerDetails | FriendSharedFields.Location);
        var ship = playing && Has(FriendSharedFields.Ship) && game.Ship.State == "confirmed";
        var location = connected && Has(FriendSharedFields.Location) && game.Location.CanSynchronize && game.Location.State == "confirmed";
        // Neither timestamp is client-authored. Transport must omit both; Relay
        // stamps receipt time and maintains last-online evidence independently.
        return new(default, playing ? "InGame" : state.Input.AppAway ? "Away" : "AppOnline",
            connected && needsServer ? game.Server.Shard : null,
            connected && Has(FriendSharedFields.ServerDetails) ? game.Server.Region : null,
            ship ? game.Ship.EnglishName : null, location ? game.Location.EnglishName : null,
            connected && needsServer, ship, location, null);
    }
}

/// <summary>
/// Serialized session lifecycle, driven by the owning runtime's existing tick.
/// Delegates must authenticate the captured Input owner/generation, not a later
/// login. No persisted source queue and no replay of uncertain publications.
/// </summary>
internal sealed class FriendSharingPublication(
    Func<FriendSharingPublicationSnapshot?> current,
    Func<FriendSharingPublicationSnapshot, CancellationToken, Task<string>> start,
    Func<FriendSharingPublicationSnapshot, string, long, FriendSharingSource, CancellationToken, Task> publish,
    Func<FriendSharingPublicationSnapshot, string, bool, CancellationToken, Task<bool>> withdraw,
    Func<PrivacyPublicationInput?> currentOwner,
    TimeProvider timeProvider)
{
    // Matches StarBridge.Server/FriendSharingLiveDirectory.StopGrace.
    private static readonly TimeSpan StopGrace = TimeSpan.FromSeconds(20);
    private sealed record RetiredSession(FriendSharingPublicationSnapshot Snapshot, string Id, DateTimeOffset ExpiresAt);

    private readonly SemaphoreSlim _gate = new(1, 1);
    private FriendSharingPublicationSnapshot? _active;
    private string? _session;
    private RetiredSession? _retired;
    private long _sequence;
    private bool _withdrawOnly;
    private bool _withdrawOffline;

    internal async Task TickAsync(CancellationToken cancellation = default)
    {
        if (!await _gate.WaitAsync(0, cancellation).ConfigureAwait(false)) return;
        var publishing = false;
        try
        {
            DiscardStaleRetirement();
            var next = current();
            if ((_session is not null && (_withdrawOnly || !Same(_active!, next))) ||
                (_retired is not null && (_withdrawOffline || RequiresOffline(next))))
            {
                await WithdrawAsync(cancellation, RequiresOffline(next)).ConfigureAwait(false);
                next = current();
            }
            if (_retired is not null && RequiresOffline(next))
                await WithdrawAsync(cancellation, offline: true).ConfigureAwait(false);
            if (next is null || !next.Enabled) return;
            new FriendSharingPreferences(next.Fields).Validate();
            if (_session is null)
            {
                var session = await start(next, cancellation).ConfigureAwait(false);
                if (!Guid.TryParseExact(session, "N", out _)) throw new InvalidOperationException("Invalid friend session.");
                _retired = null;
                _active = next; _session = session; _sequence = 0;
            }
            // Settings, visibility or account may have changed during start.
            next = current();
            if (!Same(_active!, next))
            {
                await WithdrawAsync(cancellation, RequiresOffline(next)).ConfigureAwait(false);
                return;
            }
            var sequence = checked(++_sequence);
            publishing = true;
            var captured = next!;
            var state = FriendSharingPublicationSource.Build(captured);
            var guarded = captured with { Input = captured.Input with {
                RequireCurrentGame = () => captured.Input.RequireSameGameEvidence(current()?.Input)
            } };
            await publish(guarded, _session!, sequence, state, cancellation).ConfigureAwait(false);
            Support.IdentityGateJournal.Changed("publication-friends-live",
                next!.Input.GameVersion is not null ? "state=inGame" : next.Input.AppAway ? "state=away" : "state=online");
            publishing = false;
            var latest = current();
            if (!Same(next!, latest)) await WithdrawAsync(cancellation, RequiresOffline(latest)).ConfigureAwait(false);
        }
        catch (GamePublicationSupersededException)
        {
            if (publishing && RequiresOffline(current()))
                await WithdrawAsync(cancellation, offline: true).ConfigureAwait(false);
            // If still visible, the next tick can reuse the session with a fresh source.
        }
        catch (Exception error)
        {
            var transientPublish = publishing && IsTransient(error, cancellation);
            var latest = transientPublish ? current() : null;
            if (transientPublish && RequiresOffline(latest))
            {
                try { await WithdrawAsync(cancellation, offline: true).ConfigureAwait(false); }
                catch { /* Preserve the publish error and retry the latched offline intent. */ }
            }
            else if (!(transientPublish && _active is not null && Same(_active, latest)))
                _withdrawOnly = _session is not null;
            throw;
        }
        finally { _gate.Release(); }
    }

    internal static bool IsTransient(Exception error, CancellationToken cancellation) =>
        !cancellation.IsCancellationRequested && (error is HttpRequestException { StatusCode: null } or
            OperationCanceledException or Account.AccountBridgeHostException { Code: "events.temporarily_unavailable" });

    // The owner must revoke/disable the current snapshot before calling this;
    // this class owns sessions, not the account's durable consent choice.
    internal async Task StopAsync(CancellationToken cancellation = default, bool offline = false)
    {
        await _gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            _withdrawOnly = _session is not null;
            await WithdrawAsync(cancellation, offline).ConfigureAwait(false);
        }
        finally { _gate.Release(); }
    }

    private async Task WithdrawAsync(CancellationToken cancellation, bool offline)
    {
        if (_session is null)
        {
            DiscardStaleRetirement();
            if (_retired is not { } retired || !(_withdrawOffline || offline)) return;
            _withdrawOffline = true;
            await withdraw(retired.Snapshot, retired.Id, true, cancellation).ConfigureAwait(false);
            _retired = null;
            _withdrawOffline = false;
            return;
        }
        _withdrawOnly = true;
        _withdrawOffline |= offline;
        var sentOffline = await withdraw(_active!, _session, _withdrawOffline, cancellation).ConfigureAwait(false);
        if (!sentOffline) _retired = new(_active!, _session, timeProvider.GetUtcNow() + StopGrace);
        Support.IdentityGateJournal.Changed("publication-friends-live", "state=offline");
        _session = null; _active = null; _sequence = 0; _withdrawOnly = false; _withdrawOffline = false;
    }

    private void DiscardStaleRetirement()
    {
        if (_retired is not { } retired) return;
        var input = currentOwner();
        if (timeProvider.GetUtcNow() < retired.ExpiresAt && input is not null &&
            input.Owner == retired.Snapshot.Input.Owner && input.Generation == retired.Snapshot.Input.Generation) return;
        _retired = null;
        _withdrawOffline = false;
    }

    private static bool RequiresOffline(FriendSharingPublicationSnapshot? state) =>
        state is not null && FriendSharingPublicationSnapshot.RequiresOffline(state.Visibility);

    private static bool Same(FriendSharingPublicationSnapshot previous, FriendSharingPublicationSnapshot? next) =>
        next is not null && next.Enabled && previous.Input.Owner == next.Input.Owner &&
        previous.Input.Generation == next.Input.Generation && previous.Input.Handle == next.Input.Handle &&
        previous.Revision == next.Revision && previous.Fields == next.Fields;
}

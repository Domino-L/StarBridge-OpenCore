using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Updates;

namespace StarBridge.HostRuntime;

// One installed host per process. Never attach this handler to SCM, public media or updates.
internal sealed partial class RelayServicePolicy
{
    internal static RelayServicePolicy Current { get; } = new();
    private sealed record Snapshot(Dictionary<RelayFeature,ServiceMode> Modes, CancellationTokenSource Changed);
    private volatile Snapshot _snapshot = new([], new());

    internal void Apply(FlutterServiceStatus? status)
    {
        if (status is null) return;
        var modes = status.Modes();
        var previous = _snapshot;
        if (modes.All(p => previous.Modes.GetValueOrDefault(p.Key) == p.Value)) return;
        _snapshot = new(modes, new());
        previous.Changed.Cancel();
    }

    internal IReadOnlyDictionary<string, string> Modes
    {
        get
        {
            var snapshot = _snapshot;
            var names = System.Text.Json.JsonNamingPolicy.CamelCase;
            return Enum.GetValues<RelayFeature>().ToDictionary(
                feature => names.ConvertName(feature.ToString()),
                feature => names.ConvertName(snapshot.Modes.GetValueOrDefault(feature).ToString()));
        }
    }

    internal CancellationToken Changed => _snapshot.Changed.Token;
    internal bool GatewayBlocked => Blocked(RelayFeature.Friends) || Blocked(RelayFeature.Organizations) || Blocked(RelayFeature.OfficialFleet)
        || Blocked(RelayFeature.Presence) || Blocked(RelayFeature.Notifications);
    internal bool Blocked(RelayFeature feature) => _snapshot.Modes.GetValueOrDefault(feature) != ServiceMode.Normal;
    internal bool AllBlocked => Closed(_snapshot);
    private static bool Closed(Snapshot snapshot) =>
        Enum.GetValues<RelayFeature>().Where(f => f != RelayFeature.Account)
            .All(f => snapshot.Modes.GetValueOrDefault(f) != ServiceMode.Normal);

    internal static bool IsUnavailable(string code) =>
        code is "service.paused" or "service.retired";

    internal void Require(RelayFeature feature) => Require(_snapshot, feature);

    private static void Require(Snapshot snapshot, RelayFeature feature)
    {
        var mode = snapshot.Modes.GetValueOrDefault(feature);
        if (mode != ServiceMode.Normal)
            throw new AccountBridgeHostException(mode == ServiceMode.Paused ? "service.paused" : "service.retired");
    }

    internal static RelayFeature[] Features(string path)
    {
        var p = path.TrimEnd('/');
        bool Under(string root) => p == root || p.StartsWith(root + "/", StringComparison.Ordinal);
        if (Under("/api/chat/features") || Under("/api/party-rooms")) return [RelayFeature.Organizations];
        if (Under("/api/realtime")) return [RelayFeature.Presence];
        // Sign-in, session and account support must not follow the presence switch.
        if (Under("/api/auth") || Under("/api/session") || Under("/api/trust-safety") ||
            Under("/api/appeals") || Under("/api/support/daily") || Under("/api/achievements/ideas") ||
            Under("/api/profiles")) return [RelayFeature.Account];
        if (Under("/api/notifications")) return [RelayFeature.Notifications];
        if (Under("/api/ship-media")) return [RelayFeature.ShipImages];
        if (Under("/api/friends/live") || Under("/api/friends/sharing")) return [RelayFeature.Friends, RelayFeature.Presence];
        if (Under("/api/friends") || Under("/api/social")) return [RelayFeature.Friends];
        if (Under("/api/privacy/community-members") || Under("/api/privacy/community-scopes"))
            return [RelayFeature.Presence, RelayFeature.Organizations];
        // Player lists and realtime publishes are the presence stream itself.
        if (Under("/api/players") || Under("/api/privacy")) return [RelayFeature.Presence];
        if (Under("/api/official-fleets/realtime")) return [RelayFeature.OfficialFleet, RelayFeature.Presence];
        if (Under("/api/official-fleets/ship-images")) return [RelayFeature.OfficialFleet, RelayFeature.ShipImages];
        if (Under("/api/official-fleets") || Under("/api/profile/me/hangar-snapshot")) return [RelayFeature.OfficialFleet];
        if (Under("/api/profile")) return [RelayFeature.Account];
        if (Under("/api/fleets/ships/image")) return [RelayFeature.Organizations, RelayFeature.ShipImages];
        if (Under("/api/fleets/notification-sources")) return [RelayFeature.Organizations, RelayFeature.Notifications];
        if (Under("/api/fleets") || Under("/api/organizations") || Under("/api/communities")) return [RelayFeature.Organizations];
        return [];
    }

    internal sealed class Guard(HttpMessageHandler inner, RelayServicePolicy? policy = null, bool community = false,
        bool unavailableAsNetworkError = false, Uri? relayOrigin = null, string? unavailableCode = null) : DelegatingHandler(inner)
    {
        private readonly RelayServicePolicy _policy = policy ?? Current;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var uri = request.RequestUri!;
            var ticket = default(MigrationTicket);
            var guarded = relayOrigin is null || (uri.Scheme == relayOrigin.Scheme && uri.Host == relayOrigin.Host &&
                uri.Port == relayOrigin.Port && uri.AbsolutePath.StartsWith("/api/", StringComparison.Ordinal));
            if (guarded)
            {
                try { _policy.RequirePath(uri.AbsolutePath, community); ticket = _policy.EnterMigrated(uri.AbsolutePath); }
                catch (AccountBridgeHostException e) when (unavailableCode is not null && IsUnavailable(e.Code))
                {
                    throw new AccountBridgeHostException(unavailableCode);
                }
                catch (AccountBridgeHostException e) when (unavailableAsNetworkError && IsUnavailable(e.Code))
                {
                    // These clients already map transport failure to their own unavailable result.
                    throw new HttpRequestException(e.Code);
                }
            }
            // Only signed modes and the agreed migration reply gate requests. Retry loops own their backoff.
            var response = await base.SendAsync(request, token).ConfigureAwait(false);
            var moved = false;
            try { moved = guarded && await _policy.ObserveMigrationAsync(uri.AbsolutePath, ticket, response, token).ConfigureAwait(false); }
            catch { response.Dispose(); throw; }
            if (!moved) return response;
            response.Dispose();
            throw unavailableCode is null && unavailableAsNetworkError
                ? new HttpRequestException("service.retired")
                : new AccountBridgeHostException(unavailableCode ?? "service.retired");
        }
    }

    internal bool PathBlocked(string path, bool community = false)
    {
        try { RequirePath(path, community); return false; }
        catch (AccountBridgeHostException e) when (IsUnavailable(e.Code)) { return true; }
    }

    internal void RequirePath(string path, bool community)
    {
        var snapshot = _snapshot;
        if (community && (path == "/api/auth/session" || path.StartsWith("/api/friends/", StringComparison.Ordinal)))
        {
            Require(snapshot, RelayFeature.Organizations);
        }
        var features = Features(path);
        foreach (var feature in features) Require(snapshot, feature);
        if (!Closed(snapshot)) return;
        // Whole-service retirement also closes account routes that carry no signed entry.
        if (features is [RelayFeature.Account] && !snapshot.Modes.ContainsValue(ServiceMode.Paused))
            throw new AccountBridgeHostException("service.retired");
        if (features.Length != 0) return;
        // Stats and health stop at full suspension. Unknown routes stop at full retirement.
        if (!snapshot.Modes.ContainsValue(ServiceMode.Paused))
            throw new AccountBridgeHostException("service.retired");
        if (path is "/health" or "/api/app-stats" || path.StartsWith("/api/app-stats/", StringComparison.Ordinal))
            throw new AccountBridgeHostException("service.paused");
    }
}

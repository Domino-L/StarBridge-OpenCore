using System.Net;
using System.Net.Http.Json;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.OfficialFleet;

namespace StarBridge.HostRuntime.Auth;

// r54 connected members on HK: user bearer, profile.read + organizations.read
// (the same pair as official-fleet/member-identities). Routes and statuses
// follow contracts/official-fleet/connected-members-v1.json.
public sealed partial class OAuthPkceClient
{
    private const string ConnectedRoute = "app-api/starbridge/v1/official-fleet/connected";

    private static void RequireConnectedScopes(ScmOAuthSession session)
    {
        if (!session.Capabilities.Contains("profile.read", StringComparer.Ordinal) ||
            !session.Capabilities.Contains("organizations.read", StringComparer.Ordinal))
            throw new AccountBridgeHostException("official_fleet.connected_unavailable");
    }

    private Uri ConnectedUri(string suffix) => new(options.ResourceServerBaseUri, ConnectedRoute + suffix);

    private static TimeSpan? ConnectedRetryAfter(HttpResponseMessage response) =>
        response.Headers.RetryAfter is not { } retry ? null :
        retry.Delta ?? (retry.Date is { } date ? date - DateTimeOffset.UtcNow : null);

    // 401 goes through the shared refresh path; every other status is classified here.
    private static OfficialFleetConnectedResult? ClassifyConnected(HttpResponseMessage response)
    {
        if (response.StatusCode == HttpStatusCode.Unauthorized)
            throw new ScmApiAuthenticationException("Connected members authorization rejected.");
        return OfficialFleetConnectedResult.FromStatus((int)response.StatusCode, ConnectedRetryAfter(response));
    }

    internal Task<(OfficialFleetConnectedResult Result, ScmOAuthSession ActiveSession)> ReportOfficialFleetConnectedAsync(
        ScmOAuthSession session, OfficialFleetConnectedReport report, CancellationToken token, Func<string, long?>? sending = null)
    {
        RequireConnectedScopes(session);
        if (!OfficialFleetConnectedContract.IsSourceRef(report.SourceRef) ||
            !OfficialFleetConnectedContract.WirePresence.Contains(report.Presence, StringComparer.Ordinal))
            throw new AccountBridgeHostException("official_fleet.connected_unavailable");
        return SendResourceRequestWithRefreshAndSessionAsync(session, async (active, ct) =>
        {
            // Checked again right before this send (also the one after a refresh or
            // 401 retry), and a fresh seq is taken for it: a seq is never replayed,
            // not after a 401 and not after a timeout (rev3 latePut). The bearer of
            // the last PUT is the one a later DELETE of this account may use.
            long? seq = 0;
            if (sending is not null && (seq = sending(active.AccessToken)) is null)
                return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.NotSent);
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(ct);
            budget.CancelAfter(OfficialFleetConnectedPutTimeout);
            using var request = new HttpRequestMessage(HttpMethod.Put, ConnectedUri("/self"))
            { Content = JsonContent.Create(report.ToWire(seq)) };
            request.Headers.CacheControl = new() { NoCache = true, NoStore = true };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, budget.Token,
                OfficialFleetConnectedPutTimeout, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            if (ClassifyConnected(response) is { } failure) return failure;
            if (response.StatusCode != HttpStatusCode.OK) return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Failed, (int)response.StatusCode);
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, budget.Token, 4096).ConfigureAwait(false);
            var root = json.RootElement;
            if (root.GetProperty("schemaVersion").GetInt32() != OfficialFleetConnectedContract.SchemaVersion)
                throw OfficialFleetConnectedList.Invalid();
            if (!root.GetProperty("accepted").GetBoolean())
                return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Refused, 200);
            var next = root.TryGetProperty("nextReportSeconds", out var seconds) && seconds.TryGetInt32(out var value)
                ? value : (int)OfficialFleetConnectedContract.ReportInterval.TotalSeconds;
            return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, 200, NextReportSeconds: next);
        }, token);
    }

    // rev3 latePut: a PUT times out after 30 s and is never replayed with its seq.
    internal TimeSpan OfficialFleetConnectedPutTimeout { get; init; } = TimeSpan.FromSeconds(30);

    private Uri WithdrawUri(long seq) =>
        ConnectedUri("/self?seq=" + seq.ToString(System.Globalization.CultureInfo.InvariantCulture));

    // A bearer of an account that is no longer current (sign-out, switch): no
    // body, no refresh, no retry; it must not rotate or revive that credential.
    internal async Task<int> WithdrawOfficialFleetConnectedAsync(string bearer, long seq, CancellationToken token)
    {
        if (!OfficialFleetConnectedSeq.IsSeq(seq)) throw new AccountBridgeHostException("official_fleet.connected_unavailable");
        using var request = new HttpRequestMessage(HttpMethod.Delete, WithdrawUri(seq));
        request.Headers.CacheControl = new() { NoCache = true, NoStore = true };
        using var response = await scmHttpClient.SendAsync(request, bearer, token, TimeSpan.FromSeconds(8),
            HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
        return (int)response.StatusCode;
    }

    // The current account: the freshest installed credential; a 401 refreshes
    // and retries exactly once with the same seq (rev3 deleteRetry).
    internal async Task<(int Status, ScmOAuthSession ActiveSession)> WithdrawOfficialFleetConnectedAsync(
        ScmOAuthSession session, long seq, CancellationToken token)
    {
        var installed = Volatile.Read(ref _currentSession);
        var active = installed is not null && SameOwner(installed, session) ? installed : session;
        active = await EnsureActiveSessionAsync(active, token).ConfigureAwait(false);
        var status = await WithdrawOfficialFleetConnectedAsync(active.AccessToken, seq, token).ConfigureAwait(false);
        if (status != (int)HttpStatusCode.Unauthorized) return (status, active);
        active = await RefreshSessionAfterUnauthorizedAsync(active, token).ConfigureAwait(false);
        return (await WithdrawOfficialFleetConnectedAsync(active.AccessToken, seq, token).ConfigureAwait(false), active);
    }

    internal Task<(OfficialFleetConnectedResult Result, ScmOAuthSession ActiveSession)> ReadOfficialFleetConnectedListAsync(
        ScmOAuthSession session, string sourceRef, CancellationToken token)
    {
        RequireConnectedScopes(session);
        if (!OfficialFleetConnectedContract.IsSourceRef(sourceRef)) throw new AccountBridgeHostException("official_fleet.connected_unavailable");
        return SendResourceRequestWithRefreshAndSessionAsync(session, async (active, ct) =>
        {
            using var budget = CancellationTokenSource.CreateLinkedTokenSource(ct);
            budget.CancelAfter(TimeSpan.FromSeconds(12));
            using var request = new HttpRequestMessage(HttpMethod.Get, ConnectedUri("?sourceRef=" + Uri.EscapeDataString(sourceRef)));
            request.Headers.CacheControl = new() { NoCache = true, NoStore = true };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, budget.Token,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            if (ClassifyConnected(response) is { } failure) return failure;
            if (response.StatusCode != HttpStatusCode.OK) return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Failed, (int)response.StatusCode);
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, budget.Token, 2 * 1024 * 1024).ConfigureAwait(false);
            var list = OfficialFleetConnectedList.Parse(json.RootElement, sourceRef);
            return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, 200, Version: list.Version, List: list);
        }, token);
    }

    internal Task<(OfficialFleetConnectedResult Result, ScmOAuthSession ActiveSession)> WaitOfficialFleetConnectedActivityAsync(
        ScmOAuthSession session, string sourceRef, long after, int waitSeconds, CancellationToken token, Action<string>? reopening = null)
    {
        RequireConnectedScopes(session);
        if (!OfficialFleetConnectedContract.IsSourceRef(sourceRef) || after < 0 ||
            waitSeconds is < 0 or > OfficialFleetConnectedContract.MaximumWaitSeconds)
            throw new AccountBridgeHostException("official_fleet.connected_unavailable");
        // Retry only the GET, never a session refresh. Keep one allowance across auth replays.
        var retry = new Realtime.LongPollRetry(reopening ?? (reason =>
            Support.IdentityGateJournal.Event("official-connected", "retry=1 reason=" + reason)));
        var budgetTime = TimeSpan.FromSeconds(waitSeconds + 15);
        return SendResourceRequestWithRefreshAndSessionAsync(session, (active, ct) =>
            retry.ReadAsync(async readToken =>
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, ConnectedUri("/activity?sourceRef=" + Uri.EscapeDataString(sourceRef) +
                    "&after=" + after.ToString(System.Globalization.CultureInfo.InvariantCulture) +
                    "&waitSeconds=" + waitSeconds.ToString(System.Globalization.CultureInfo.InvariantCulture)));
                request.Headers.CacheControl = new() { NoCache = true, NoStore = true };
                using var response = await scmHttpClient.SendAsync(request, active.AccessToken, readToken, budgetTime,
                    HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
                if (ClassifyConnected(response) is { } failure) return failure;
                if (response.StatusCode != HttpStatusCode.OK) return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Failed, (int)response.StatusCode);
                using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, readToken, 4096).ConfigureAwait(false);
                var version = OfficialFleetConnectedList.ParseActivity(json.RootElement, sourceRef);
                return new OfficialFleetConnectedResult(OfficialFleetConnectedStatus.Accepted, 200, Version: version);
            }, ct, budgetTime), token);
    }
}

using System.Net;
using System.Net.Http;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal Uri HallRealtimeEndpoint => new UriBuilder(ChatEndpoint)
    {
        Scheme = "wss", Path = "/infra/ws/realtime", Query = "", Fragment = ""
    }.Uri;

    private Func<IScmChatTransport> _hallRealtimeTransport = () => new ClientWebSocketChatTransport(hall: true);
    private bool _hallRealtimeTransportInjected;

    internal Func<IScmChatTransport> HallRealtimeTransport
    {
        get => _hallRealtimeTransport;
        set
        {
            _hallRealtimeTransport = value;
            _hallRealtimeTransportInjected = true;
        }
    }

    // Same rule as the account socket (CreateRealtimeClient): OAuth-only harnesses
    // without a device provider start no sockets and issue no ticket requests.
    // A harness that injects its own hall transport opts in explicitly.
    internal bool HallRealtimeConfigured => deviceIdProvider is not null || _hallRealtimeTransportInjected;

    internal static bool CanReadHallInbox(ScmOAuthSession session) =>
        session.Capabilities.Contains("profile.read", StringComparer.Ordinal);

    internal static bool CanReadHallTrades(ScmOAuthSession session) =>
        session.Capabilities.Contains("trade.read", StringComparer.Ordinal);

    internal bool HallReviewerBlocked(ScmOAuthSession session, long reviewer) =>
        IsCachedBlocked(ChatOwner(session), reviewer);

    internal async Task<(string Ticket, ScmOAuthSession ActiveSession)> IssueHallTicketAsync(
        ScmOAuthSession session, bool inbox, bool trades, CancellationToken token)
    {
        try
        {
            return await SendResourceRequestWithRefreshAndSessionAsync(session, async (active, ct) =>
            {
                if (inbox && !CanReadHallInbox(active) || trades && !CanReadHallTrades(active))
                    throw new AccountBridgeHostException("marketplace.reauthorize_required");
                using var request = new HttpRequestMessage(HttpMethod.Post,
                    new Uri(options.ResourceServerBaseUri, "app-api/member/websocket/ticket"));
                using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct);
                if (response.StatusCode == HttpStatusCode.Unauthorized)
                    throw new ScmApiAuthenticationException("marketplace.sign_in_required");
                if (response.StatusCode == HttpStatusCode.Forbidden)
                    throw new AccountBridgeHostException("marketplace.forbidden", httpStatus: HttpStatusCode.Forbidden);
                if (!response.IsSuccessStatusCode)
                    throw new AccountBridgeHostException("marketplace.unavailable");
                var envelope = await scmHttpClient.ReadJsonAsync<JsonElement>(response, "hall-websocket-ticket", ct);
                var code = ScmHallProjection.Number(envelope, "code");
                return code switch
                {
                    // HTTP 200 with SCM's own refusal code: logged as status=200 with the reason.
                    401 => throw new AccountBridgeHostException("marketplace.sign_in_required", httpStatus: HttpStatusCode.OK),
                    403 => throw new AccountBridgeHostException("marketplace.forbidden", httpStatus: HttpStatusCode.OK),
                    0 when ScmHallRealtimeConnection.Text(envelope, "data") is { Length: > 0 and <= 512 } ticket => ticket,
                    _ => throw new AccountBridgeHostException("marketplace.unavailable")
                };
            }, token).ConfigureAwait(false);
        }
        catch (ScmApiForbiddenException)
        {
            throw new AccountBridgeHostException("marketplace.forbidden", httpStatus: HttpStatusCode.Forbidden);
        }
        catch (ScmApiAuthenticationException)
        {
            throw new AccountBridgeHostException("marketplace.sign_in_required", httpStatus: HttpStatusCode.Unauthorized);
        }
        catch (HttpRequestException error) when (error.StatusCode == HttpStatusCode.Unauthorized)
        {
            throw new AccountBridgeHostException("marketplace.sign_in_required", httpStatus: HttpStatusCode.Unauthorized);
        }
    }
}

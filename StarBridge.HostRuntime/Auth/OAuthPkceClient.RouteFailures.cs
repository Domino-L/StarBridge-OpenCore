using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text.Json;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private sealed class LoginRouteResponseException(HttpStatusCode status)
        : HttpRequestException("Sign-in route unavailable.", null, status);

    private static bool IsLoginGateway(HttpStatusCode? status) => status is
        HttpStatusCode.ProxyAuthenticationRequired or HttpStatusCode.BadGateway or HttpStatusCode.GatewayTimeout;

    internal static bool IsLoginTransportTimeout(Exception error) => error is
        SocketException { SocketErrorCode: SocketError.TimedOut } or
        HttpRequestException { StatusCode: null, InnerException: OperationCanceledException or TimeoutException or
            SocketException { SocketErrorCode: SocketError.TimedOut } };

    // Only the interactive sign-in path checks for interception. Do not parse a
    // proxy challenge as an OAuth error or an SCM business response.
    private static void CheckLoginHeaders(HttpResponseMessage response)
    {
        var status = response.StatusCode;
        if (IsLoginGateway(status) ||
            status == HttpStatusCode.Forbidden && response.Headers.Contains("cf-mitigated") ||
            status is HttpStatusCode.OK or HttpStatusCode.Forbidden &&
                string.Equals(response.Content.Headers.ContentType?.MediaType, "text/html", StringComparison.OrdinalIgnoreCase))
            throw new LoginRouteResponseException(status);
    }

    private bool DomesticNameUnavailable(Exception error)
    {
        if (error is HttpRequestException { StatusCode: null, InnerException: SocketException socket })
            error = socket;
        return RouteState?.IsDomestic == true &&
            error is SocketException { SocketErrorCode: SocketError.HostNotFound or SocketError.NoData };
    }

    // Refresh and identity linking retain their domestic-only token observation.
    // Interactive sign-in records the final result once in the account bridge.
    // Callers validate the complete token contract before any vault mutation.
    private async Task<HttpResponseMessage> SendRouteTokenRequestAsync(Func<Task<HttpResponseMessage>> sendHeaders,
        CancellationToken token, CancellationToken callerToken, bool interactiveLogin = false)
    {
        HttpResponseMessage? response = null;
        try
        {
            response = await sendHeaders();
            if (!interactiveLogin && !callerToken.IsCancellationRequested && (int)response.StatusCode >= 500 &&
                RouteState?.IsDomestic == true) RouteState.LoginNetworkFailed();
            await BoundTokenResponseAsync(response, token);
            // Detect domestic HTML/gateway bodies on both success and error statuses.
            // The overseas token parser and its exception behavior remain unchanged.
            if (RouteState?.IsDomestic == true)
            {
                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(token));
            }
            return response;
        }
        catch (Exception exception)
        {
            response?.Dispose();
            if (!interactiveLogin && RouteState?.IsDomestic == true && !callerToken.IsCancellationRequested &&
                (exception is JsonException or IOException or AuthenticationException ||
                exception is HttpRequestException http && (http.StatusCode is null || (int)http.StatusCode >= 500) ||
                exception is OperationCanceledException))
                RouteState.LoginNetworkFailed();
            throw;
        }
    }
}

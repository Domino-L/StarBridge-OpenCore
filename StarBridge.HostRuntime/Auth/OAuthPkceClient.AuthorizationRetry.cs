using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Security.Authentication;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private static async Task WaitForAuthorizationRetryAsync(string correlationId, string step, CancellationToken token)
    {
        await Task.Delay(TimeSpan.FromSeconds(1), token);
        token.ThrowIfCancellationRequested();
        ScmAuthDiagnostics.Write(correlationId, step + "-retry", "started");
    }

    private static bool RetryResourceStatus(HttpStatusCode status) => status is
        HttpStatusCode.ProxyAuthenticationRequired or HttpStatusCode.BadGateway or
        HttpStatusCode.ServiceUnavailable or HttpStatusCode.GatewayTimeout;

    private static bool RetryResourceFailure(Exception error, HttpStatusCode? received)
    {
        // Buffering may fail after headers. Never turn e.g. a 403 into a transport retry.
        if (received is >= HttpStatusCode.BadRequest && !RetryResourceStatus(received.Value)) return false;
        return error switch
        {
            // The brake is closed now; a second attempt would only fail locally.
            ScmApiRateLimitException or ScmUpstreamBlockedException => false,
            _ when IsLoginTransportTimeout(error) => false,
            HttpRequestException http => http.StatusCode is null || RetryResourceStatus(http.StatusCode.Value),
            IOException or SocketException or AuthenticationException => true,
            _ => false
        };
    }

    private async Task<HttpResponseMessage> SendAuthorizationResourceAsync(string correlationId, string step,
        Func<HttpRequestMessage> createRequest, string accessToken, Action? responseReceived, bool interactiveLogin,
        CancellationToken token)
    {
        for (var attempt = 0; ; attempt++)
        {
            if (attempt != 0) await WaitForAuthorizationRetryAsync(correlationId, step, token);
            var canRetry = interactiveLogin && attempt == 0;
            using var request = createRequest();
            request.Headers.TryAddWithoutValidation(ScmAuthDiagnostics.CorrelationHeader, correlationId);
            HttpStatusCode? received = null;
            request.Options.Set(ScmHttpHandler.ResponseReceivedOption, headers =>
            {
                received = headers.StatusCode;
                if (responseReceived is not null && (!canRetry || !RetryResourceStatus(headers.StatusCode)))
                    CheckLoginHeaders(headers);
            });
            HttpResponseMessage response;
            try
            {
                response = await scmHttpClient.SendAsync(request, accessToken, token, requestTimeout: ResourceRequestTimeout);
            }
            catch (Exception error) when (canRetry && !token.IsCancellationRequested &&
                (responseReceived is null || !DomesticNameUnavailable(error)) && RetryResourceFailure(error, received))
            {
                continue;
            }
            catch
            {
                if (received.HasValue) responseReceived?.Invoke();
                throw;
            }

            if (canRetry && RetryResourceStatus(response.StatusCode))
            {
                response.Dispose();
                continue;
            }
            // Only the final attempt determines whether a route failed before headers.
            responseReceived?.Invoke();
            return response;
        }
    }

    private Task<HttpResponseMessage> SendTokenHeadersAsync(HttpRequestMessage request, CancellationToken token) =>
        scmHttpClient.SendAsync(request, cancellationToken: token,
            requestTimeout: TokenRequestTimeout, completionOption: HttpCompletionOption.ResponseHeadersRead);

    private static bool FailedBeforeExchange(HttpRequestException error) => error switch
    {
        { StatusCode: not null } => false,
        { HttpRequestError: HttpRequestError.ConnectionError or HttpRequestError.NameResolutionError or HttpRequestError.Unknown,
          InnerException: SocketException { SocketErrorCode: SocketError.ConnectionRefused or SocketError.HostUnreachable
              or SocketError.NetworkUnreachable or SocketError.HostNotFound or SocketError.TryAgain
              or SocketError.NoRecovery or SocketError.NoData } } => true,
        { HttpRequestError: HttpRequestError.SecureConnectionError or HttpRequestError.Unknown,
          InnerException: AuthenticationException } => true,
        _ => false
    };

    // Track the first possible write of the grant, even if no response ever arrives.
    private sealed class ExchangeContent(Dictionary<string, string> form) : FormUrlEncodedContent(form)
    {
        internal bool WriteStarted { get; private set; }

        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context)
        {
            WriteStarted = true;
            return base.SerializeToStreamAsync(stream, context);
        }

        protected override Task SerializeToStreamAsync(Stream stream, TransportContext? context, CancellationToken cancellationToken)
        {
            WriteStarted = true;
            return base.SerializeToStreamAsync(stream, context, cancellationToken);
        }
    }

    // Only the authorization-code POST can retry here. Refresh and all response
    // reads stay outside this loop, under the original token deadline.
    private async Task<HttpResponseMessage> SendExchangeHeadersAsync(Uri endpoint, string correlationId,
        Dictionary<string, string> form, Action? responseReceived, CancellationToken token)
    {
        for (var attempt = 0; ; attempt++)
        {
            if (attempt != 0) await WaitForAuthorizationRetryAsync(correlationId, "token-exchange", token);
            var content = new ExchangeContent(form);
            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint) { Content = content };
            request.Headers.TryAddWithoutValidation(ScmAuthDiagnostics.CorrelationHeader, correlationId);
            var received = false;
            request.Options.Set(ScmHttpHandler.ResponseReceivedOption, headers =>
            {
                received = true;
                responseReceived?.Invoke();
                if (responseReceived is not null) CheckLoginHeaders(headers);
            });
            try
            {
                return await SendTokenHeadersAsync(request, token);
            }
            catch (HttpRequestException error) when (attempt == 0 && !token.IsCancellationRequested &&
                !received && !content.WriteStarted && (responseReceived is null || !DomesticNameUnavailable(error)) &&
                FailedBeforeExchange(error))
            {
                // A reset, timeout or ambiguous disconnect must never replay the code.
            }
        }
    }
}

using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private static readonly TimeSpan DailySignTimeout = TimeSpan.FromSeconds(10);

    internal async Task<(DailySignReply Result, ScmOAuthSession ActiveSession)> SendDailySignAsync(
        ScmOAuthSession session, DailySignRequest call, CancellationToken token, Action<ScmOAuthSession> sessionReady)
    {
        var rejected = false;
        try
        {
            return await SendResourceRequestAsync(session, async (active, ct) =>
            {
                if (!active.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                    return new DailySignReply("failed", "ACTIVITIES_SCOPE_REQUIRED");

                using var budget = CancellationTokenSource.CreateLinkedTokenSource(ct);
                budget.CancelAfter(DailySignTimeout);
                using var request = new HttpRequestMessage(HttpMethod.Post,
                    new Uri(options.ResourceServerBaseUri, "app-api/starbridge/v1/daily-sign/" + call.Route))
                {
                    Content = JsonContent.Create(call.Body)
                };
                request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true, NoStore = true };
                try
                {
                    using var response = await scmHttpClient.SendAsync(request, active.AccessToken, budget.Token,
                        requestTimeout: DailySignTimeout, completionOption: HttpCompletionOption.ResponseHeadersRead)
                        .ConfigureAwait(false);
                    if (response.StatusCode == HttpStatusCode.Unauthorized)
                    {
                        rejected = true;
                        throw new ScmApiAuthenticationException("Daily sign authorization rejected.");
                    }
                    return await ReadDailySignReplyAsync(response, call, budget.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return call.TransportFailure(); }
                catch (HttpRequestException error) when (error is not ScmApiAuthenticationException)
                { return call.TransportFailure(); }
                catch (IOException) { return call.TransportFailure(); }
                // A 2xx write whose body is empty or cut short may already be committed: treat it like a lost reply.
                catch (JsonException) when (call.OperationId is not null) { return call.TransportFailure(); }
                catch (JsonException) { return new DailySignReply("failed", "DAILY_SIGN_INVALID_RESPONSE"); }
            }, token, sessionReady).ConfigureAwait(false);
        }
        catch (ScmRefreshTemporarilyUnavailableException) when (rejected)
        {
            throw new ScmApiAuthenticationException("Daily sign authorization unavailable.");
        }
    }

    private static async Task<DailySignReply> ReadDailySignReplyAsync(
        HttpResponseMessage response, DailySignRequest call, CancellationToken token)
    {
        if (response.StatusCode == HttpStatusCode.OK)
        {
            using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
                response.Content, token, 64 * 1024).ConfigureAwait(false);
            return DailySignReply.Parse(document.RootElement, call);
        }

        string? code = null;
        try
        {
            using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(
                response.Content, token, 4096).ConfigureAwait(false);
            code = DailySignReply.ErrorCode(document.RootElement);
        }
        catch (JsonException) { /* Route-level errors may have no JSON body. */ }

        return response.StatusCode switch
        {
            HttpStatusCode.NotFound when code != "DAILY_SIGN_NOT_FOUND" => new("unsupported", code),
            HttpStatusCode.ServiceUnavailable => new("unavailable", code),
            HttpStatusCode.Conflict => new("failed", code, Conflict: true),
            HttpStatusCode.BadRequest => new("failed", code, BadRequest: true),
            _ => new("failed", code)
        };
    }
}

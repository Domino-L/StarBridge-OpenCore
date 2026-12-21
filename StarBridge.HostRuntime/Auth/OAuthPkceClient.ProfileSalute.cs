using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal async Task<bool> SaluteAsync(ScmOAuthSession session, string businessSubjectId, CancellationToken token)
    {
        if (!ValidVisitorSubject(businessSubjectId))
            throw new ArgumentException("Invalid visitor target.", nameof(businessSubjectId));

        var endpoint = new Uri(options.PersonalProfileEndpoint.AbsoluteUri.TrimEnd('/') +
            "/visitor/" + Uri.EscapeDataString(businessSubjectId) + "/salute");
        // A POST may already have succeeded when the response is lost. Never refresh and replay it.
        using var request = new HttpRequestMessage(HttpMethod.Post, endpoint);
        using var response = await scmHttpClient.SendAsync(request, session.AccessToken, token);
        if (response.StatusCode != HttpStatusCode.OK)
            throw new HttpRequestException("Profile salute failed.", null, response.StatusCode);

        using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, token);
        if (!json.RootElement.TryGetProperty("alreadyToday", out var value) ||
            value.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
            throw new JsonException("Invalid salute result.");
        return value.GetBoolean();
    }
}

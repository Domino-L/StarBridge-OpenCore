using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    internal const int MaximumScmMemberAvatars = 100;

    internal Task<(Dictionary<long, string?> Result, ScmOAuthSession ActiveSession)> ReadScmMemberAvatarsAsync(
        ScmOAuthSession session, long[] ids, CancellationToken token)
    {
        if (!session.Capabilities.Contains("profile.read", StringComparer.Ordinal))
            throw new ScmApiForbiddenException("Member avatars require profile.read.");
        if (ids.Length is < 1 or > MaximumScmMemberAvatars || ids.Any(id => id <= 0) ||
            ids.Distinct().Count() != ids.Length)
            throw new ArgumentException("Invalid member avatar batch.", nameof(ids));

        var endpoint = new Uri(options.PersonalProfileEndpoint.AbsoluteUri.TrimEnd('/') + "/scm-member-avatars");
        return SendResourceRequestWithRefreshAndSessionAsync(session, async (active, ct) =>
        {
            if (!active.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                throw new ScmApiForbiddenException("Member avatars require profile.read.");
            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
            {
                Content = JsonContent.Create(new { schemaVersion = 1, scmUserIds = ids })
            };
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            if (response.StatusCode != HttpStatusCode.OK)
                throw new HttpRequestException("Member avatars unavailable.", null, response.StatusCode);

            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, ct, 64 * 1024)
                .ConfigureAwait(false);
            var root = json.RootElement;
            if (root.EnumerateObject().Count() != 2 ||
                !root.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var version) || version != 1 ||
                !root.TryGetProperty("avatars", out var avatars) || avatars.ValueKind != JsonValueKind.Object)
                throw new JsonException("Invalid member avatar response.");

            var remaining = ids.ToDictionary(id => id.ToString(CultureInfo.InvariantCulture), StringComparer.Ordinal);
            var result = new Dictionary<long, string?>();
            foreach (var entry in avatars.EnumerateObject())
            {
                if (!remaining.Remove(entry.Name, out var id) ||
                    entry.Value.ValueKind is not (JsonValueKind.Null or JsonValueKind.String))
                    throw new JsonException("Invalid member avatar entry.");
                result.Add(id, RsiAvatarImage.Validate(entry.Value.GetString())?.AbsoluteUri);
            }
            if (remaining.Count != 0) throw new JsonException("Incomplete member avatar response.");
            return result;
        }, token, optionalResource: true); // Refresh on expiry, but an optional 401 must not retire the roster session.
    }
}

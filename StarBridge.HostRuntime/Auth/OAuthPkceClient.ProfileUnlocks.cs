using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

internal sealed record ProfileUnlockedItem(string ItemId, string UnlockedAt);

public sealed partial class OAuthPkceClient
{
    private long _profileUnlockRefreshRevision;
    internal long ProfileUnlockRefreshRevision => Interlocked.Read(ref _profileUnlockRefreshRevision);
    internal Task<(ProfileUnlockedItem[]? Result, ScmOAuthSession ActiveSession)> ReadProfileUnlocksAsync(
        ScmOAuthSession session, CancellationToken token, Action<ScmOAuthSession>? sessionReady = null) =>
        SendResourceRequestAsync(session, async (active, ct) =>
        {
            if (!active.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                throw new ScmApiForbiddenException("Profile unlocks require profile.read.");
            using var request = new HttpRequestMessage(HttpMethod.Get,
                new Uri(options.PersonalProfileEndpoint.AbsoluteUri.TrimEnd('/') + "/unlocks"));
            using var response = await scmHttpClient.SendAsync(request, active.AccessToken, ct,
                completionOption: HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.NotFound) return null;
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException("Profile unlocks request failed.", null, response.StatusCode);

            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, ct, 256 * 1024)
                .ConfigureAwait(false);
            var root = json.RootElement;
            if (!root.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var version) || version != 1 ||
                !root.TryGetProperty("unlocked", out var unlocked) || unlocked.ValueKind != JsonValueKind.Array)
                throw new ScmApiProtocolException("Invalid profile unlocks response.");

            var items = new List<ProfileUnlockedItem>();
            var ids = new HashSet<string>(StringComparer.Ordinal);
            foreach (var row in unlocked.EnumerateArray())
            {
                if (row.ValueKind != JsonValueKind.Object ||
                    !row.TryGetProperty("itemId", out var item) || item.ValueKind != JsonValueKind.String ||
                    item.GetString() is not { } id || !ProfileUnlockId().IsMatch(id) || !ids.Add(id) ||
                    !row.TryGetProperty("unlockedAt", out var time) || time.ValueKind != JsonValueKind.String ||
                    !time.TryGetDateTimeOffset(out _))
                    throw new ScmApiProtocolException("Invalid profile unlock entry.");
                items.Add(new(id, time.GetString()!));
            }
            return items.ToArray();
        }, token, sessionReady, optionalResource: true);

    [GeneratedRegex(@"\A[a-z0-9][a-z0-9-]{0,79}\z", RegexOptions.CultureInvariant)]
    private static partial Regex ProfileUnlockId();

    private static async Task RequireUnlockedWallpaperAsync(HttpResponseMessage response, CancellationToken token)
    {
        if (response.StatusCode != HttpStatusCode.Conflict) return;
        try
        {
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, token, 16 * 1024)
                .ConfigureAwait(false);
            if (json.RootElement.TryGetProperty("code", out var code) && code.ValueKind == JsonValueKind.String &&
                code.GetString() == "PERSONAL_PROFILE_BACKGROUND_LOCKED")
                throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileBackgroundLocked);
        }
        catch (JsonException)
        {
            token.ThrowIfCancellationRequested();
        }
        throw new HttpRequestException("Profile update conflicted.", null, HttpStatusCode.Conflict);
    }
}

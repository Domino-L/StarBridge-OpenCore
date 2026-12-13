using System.IO;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    /// <summary>The server's refusal of a favourite showcase past what the owner bought (0.7.4, D187).</summary>
    internal const string FavoriteLimitReachedCode = "PERSONAL_PROFILE_FAVORITE_LIMIT_REACHED";

    /// <summary>
    /// The full-page writer's 400: the body is read once. The favourite showcase limit becomes the stable error
    /// the profile page explains; any other 400 throws what EnsureSuccessAsync threw before (the server's
    /// message when it sent one).
    /// </summary>
    private static async Task ThrowFullPageBadRequestAsync(HttpResponseMessage response, string operation,
        CancellationToken token)
    {
        string? message = null;
        try
        {
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, token, 16 * 1024)
                .ConfigureAwait(false);
            var body = json.RootElement;
            if (body.ValueKind == JsonValueKind.Object)
            {
                if (body.TryGetProperty("code", out var code) && code.ValueKind == JsonValueKind.String &&
                    code.GetString() == FavoriteLimitReachedCode)
                    throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileFavoriteLimitReached);
                if (body.TryGetProperty("message", out var text) && text.ValueKind == JsonValueKind.String)
                    message = text.GetString();
            }
        }
        catch (Exception error) when (error is JsonException or IOException or HttpRequestException
            or InvalidOperationException or NotSupportedException)
        {
            token.ThrowIfCancellationRequested();
        }
        throw new HttpRequestException(string.IsNullOrWhiteSpace(message)
            ? $"SCM {operation} 请求失败（HTTP {(int)response.StatusCode}）。"
            : message, null, response.StatusCode);
    }
}

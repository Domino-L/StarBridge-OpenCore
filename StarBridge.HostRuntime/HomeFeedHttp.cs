using System.Text.Json;

namespace StarBridge.HostRuntime;

internal static class HomeFeedHttp
{
    internal static HttpClient Create(HttpMessageHandler? handler) => new(handler ?? new HttpClientHandler
    {
        AllowAutoRedirect = false, UseCookies = false
    })
    {
        Timeout = TimeSpan.FromSeconds(8),
        MaxResponseContentBufferSize = 256 * 1024
    };

    internal static async Task<JsonDocument> GetAsync(HttpClient http, Uri apiBase, string path, CancellationToken token)
    {
        var uri = new Uri(apiBase, "public-api/starbridge/v1/home/" + path);
        using var response = await http.GetAsync(uri, token).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        return JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(token).ConfigureAwait(false));
    }

    internal static string? Field(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var value) &&
        value.ValueKind == JsonValueKind.String ? value.GetString() : null;
}

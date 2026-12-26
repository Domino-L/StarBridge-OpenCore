using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Realtime;

internal static class ActivityWaitRead
{
    // Shared transport bound only. Domain readers validate their own cursors.
    internal static Task<JsonElement> JsonAsync(HttpClient http, Uri origin, string bearer,
        string path, Func<HttpStatusCode, AccountBridgeHostException> failure,
        Func<AccountBridgeHostException> invalid, CancellationToken token, LongPollRetry retry,
        TimeSpan? timeout = null, Func<TimeSpan>? remaining = null)
        => retry.ReadAsync(ct => ReadOnceAsync(http, origin, bearer, path, failure, invalid, ct),
            token, timeout ?? TimeSpan.FromSeconds(12), remaining);

    private static async Task<JsonElement> ReadOnceAsync(HttpClient http, Uri origin, string bearer,
        string path, Func<HttpStatusCode, AccountBridgeHostException> failure,
        Func<AccountBridgeHostException> invalid, CancellationToken token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(origin, path));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
        if (!response.IsSuccessStatusCode) throw failure(response.StatusCode);
        if (response.Content.Headers.ContentLength > 4096) throw invalid();
        using var stream = await response.Content.ReadAsStreamAsync(token);
        using var buffer = new MemoryStream();
        var bytes = new byte[1024];
        int count;
        while ((count = await stream.ReadAsync(bytes, token)) > 0) {
            if (buffer.Length + count > 4096) throw invalid();
            buffer.Write(bytes, 0, count);
        }
        using var json = JsonDocument.Parse(buffer.ToArray());
        return json.RootElement.Clone();
    }
}

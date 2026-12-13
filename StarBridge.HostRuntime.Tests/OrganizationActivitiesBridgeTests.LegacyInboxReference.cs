// Reference implementation from activities-074-rollback-ref (de78b9e6). Keep the copied methods unchanged.
namespace StarBridge.HostRuntime.Tests.Legacy073.Account;

using System.Net;
using System.Net.Http.Headers;
using StarBridge.HostRuntime.Account;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal sealed partial class AccountSafetyClient : IDisposable
{
    internal async Task<NotificationInboxContract> ReadInboxAsync(string bearer, CancellationToken token)
    {
        var bytes = await GetAsync("/api/notifications", bearer, token);
        using var document = Document(bytes);
        var inbox = document.RootElement.Deserialize<NotificationInboxContract>(Json)
            ?? throw Invalid();
        if (inbox.Items is null || inbox.Items.Length > 5000 ||
            inbox.Items.Any(x => x is null || string.IsNullOrWhiteSpace(x.NotificationId) ||
                x.NotificationId.Length > 1024 || x.Title is null || x.Title.Length > 2000 ||
                x.Body is null || x.Body.Length > 20000 || x.Category is null ||
                x.Priority is null || x.ActionTarget is null || x.ActionLabel is null) ||
            inbox.Items.Select(x => x.NotificationId).Distinct(StringComparer.Ordinal).Count() != inbox.Items.Length)
            throw Invalid();
        return inbox;
    }

    internal async Task MarkInboxReadAsync(string bearer, string[] ids, Action current, CancellationToken token)
    {
        current();
        using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(_origin, "/api/notifications/read"));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        request.Content = JsonContent.Create(new NotificationReadRequestContract(ids));
        // Never replay a write after an uncertain response.
        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
        current();
        if (!response.IsSuccessStatusCode) throw new AccountBridgeHostException("notificationInbox.write_unavailable");
        await response.Content.LoadIntoBufferAsync(4096);
        var receipt = await response.Content.ReadFromJsonAsync<NotificationReadResponseContract>(Json, token);
        current();
        if (receipt is null || receipt.UpdatedCount < 0 || receipt.UpdatedCount > ids.Length || receipt.ReadAt == default)
            throw new AccountBridgeHostException("notificationInbox.write_unavailable");
    }

    internal static object Project(BridgeAccountContext context, NotificationInboxContract inbox,
        NotificationItemContract[] scmItems, bool scmPushHealthy)
    {
        var ids = new Dictionary<string, string>();
        var items = inbox.Items.Concat(scmItems).Where(x => x.ActionTarget != "friend_chat")
            .OrderByDescending(x => x.CreatedAt).Select(x => {
                var reference = Guid.NewGuid().ToString("N");
                ids.Add(reference, x.NotificationId);
                var eventKey = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                    System.Text.Encoding.UTF8.GetBytes(JsonSerializer.Serialize(context) + "\n" + x.NotificationId))).ToLowerInvariant();
                return new { reference, eventKey, x.Category, x.Priority, x.Title, x.Body, x.CreatedAt,
                    read = x.ReadAt is not null, x.ActionTarget, x.ActionLabel, x.IsAvailable, x.GroupCount };
            }).ToArray();
        // The fixture does not publish a notification reference lease.
        return new { schemaVersion = 1, items, unreadCount = items.Count(x => !x.read), inbox.UpdatedAt,
            scmPushHealthy };
    }

    internal const int MaximumBytes = 2 * 1024 * 1024;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly Uri _origin;
    private readonly HttpClient _http;

    internal AccountSafetyClient(Uri origin, HttpMessageHandler? handler = null)
    {
        if (!origin.IsAbsoluteUri || origin.UserInfo.Length != 0 || origin.Query.Length != 0 ||
            origin.Fragment.Length != 0 || (origin.Scheme != "https" && !(origin.Scheme == "http" && origin.IsLoopback)))
            throw new ArgumentException("A trusted Relay origin is required.", nameof(origin));
        _origin = origin;
        _http = new(handler ?? new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(12) };
        StarBridge.HostRuntime.Support.RelayClientVersion.Apply(_http);
    }

    private async Task<byte[]> GetAsync(string path, string bearer, CancellationToken token)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, path));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        try
        {
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if (response.StatusCode == HttpStatusCode.Unauthorized) throw new AccountBridgeHostException("accountSafety.identity_unavailable");
            if (response.StatusCode == HttpStatusCode.Forbidden) throw new AccountBridgeHostException("accountSafety.forbidden");
            if (!response.IsSuccessStatusCode) throw new AccountBridgeHostException("accountSafety.read_unavailable", true);
            if (response.Content.Headers.ContentLength > MaximumBytes) throw Invalid();
            using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream();
            var chunk = new byte[8192];
            int count;
            while ((count = await stream.ReadAsync(chunk, deadline.Token)) != 0)
            {
                if (buffer.Length + count > MaximumBytes) throw Invalid();
                buffer.Write(chunk, 0, count);
            }
            return buffer.ToArray();
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested)
        { throw new AccountBridgeHostException("accountSafety.read_unavailable", true); }
        catch (Exception error) when (error is HttpRequestException or IOException)
        { throw new AccountBridgeHostException("accountSafety.read_unavailable", true); }
    }

    private static JsonDocument Document(byte[] bytes)
    {
        if (bytes.Length > MaximumBytes) throw Invalid();
        var document = JsonDocument.Parse(bytes);
        try { RejectDuplicates(document.RootElement); return document; }
        catch { document.Dispose(); throw; }
    }

    private static void RejectDuplicates(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw Invalid();
                RejectDuplicates(property.Value);
            }
        }
        else if (value.ValueKind == JsonValueKind.Array)
            foreach (var item in value.EnumerateArray()) RejectDuplicates(item);
    }

    private static AccountBridgeHostException Invalid() => new("accountSafety.data_invalid");
    public void Dispose() => _http.Dispose();
}

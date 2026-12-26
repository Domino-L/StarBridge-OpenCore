namespace StarBridge.HostRuntime.Account;

using System.Net;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal readonly record struct ActivityNoticeKind(string Kind, string? EventId, string? NoticeKey = null)
{
    internal bool IsEvent => Kind is "EventCreated" or "EventRescheduled" or "EventCancelled";
    internal bool IsKnown => IsEvent || Kind == "PollCreated";
}

internal sealed partial class AccountSafetyClient
{
    internal static NotificationInboxContract EmptyInbox() => new([], 0, 0, DateTimeOffset.UtcNow);

    internal async Task<NotificationInboxContract> ReadActivitiesInboxAsync(string bearer, CancellationToken token,
        ActivityRequestFence? activityFence = null, Dictionary<string, ActivityNoticeKind>? kinds = null,
        BridgeAccountContext? owner = null,
        Func<(object Attachment, long Revision, long Connection)>? activityAuthority = null)
    {
        if (ActivityRoute is not null) await ActivityRoute.WaitAsync(token).ConfigureAwait(false);
        kinds?.Clear();
        var inbox = RelayServicePolicy.Current.Blocked(Updates.RelayFeature.Notifications)
            ? EmptyInbox()
            : await ReadRelayActivitiesAsync(bearer, token, activityFence, kinds);
        if (ActivityResourceBaseUri is null) return inbox;
        kinds?.Clear();
        var ordinary = inbox.Items.Where(item => item.Category != "activities").ToArray();
        var activities = activityFence is null || owner is null
            ? [] : await ReadNativeActivityInboxAsync(bearer, owner, activityFence, kinds, token, activityAuthority);
        return inbox with { Items = [.. ordinary, .. activities] };
    }

    private async Task<NotificationInboxContract> ReadRelayActivitiesAsync(string bearer, CancellationToken token,
        ActivityRequestFence? activityFence, Dictionary<string, ActivityNoticeKind>? kinds)
    {
        var bytes = await GetActivitiesInboxAsync("/api/notifications", bearer, token,
            ActivityResourceBaseUri is null ? activityFence : null);
        using var document = Document(bytes);
        var inbox = document.RootElement.Deserialize<NotificationInboxContract>(Json)
            ?? throw Invalid();
        if (kinds is not null) ReadActivityKinds(document.RootElement, kinds);
        if (inbox.Items is null || inbox.Items.Length > 5000 ||
            inbox.Items.Any(x => x is null || string.IsNullOrWhiteSpace(x.NotificationId) ||
                x.NotificationId.Length > 1024 || x.Title is null || x.Title.Length > 2000 ||
                x.Body is null || x.Body.Length > 20000 || x.Category is null ||
                x.Priority is null || x.ActionTarget is null || x.ActionLabel is null) ||
            inbox.Items.Select(x => x.NotificationId).Distinct(StringComparer.Ordinal).Count() != inbox.Items.Length)
            throw Invalid();
        return inbox;
    }

    // The shared inbox contract has no activity kind. Schedule rows carry it beside the ordinary fields.
    private static void ReadActivityKinds(JsonElement root, Dictionary<string, ActivityNoticeKind> kinds)
    {
        if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("items", out var items) ||
            items.ValueKind != JsonValueKind.Array) return;
        foreach (var item in items.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object ||
                !item.TryGetProperty("notificationId", out var id) || id.ValueKind != JsonValueKind.String ||
                !item.TryGetProperty("activityKind", out var kind) || kind.ValueKind == JsonValueKind.Null) continue;
            var eventId = item.TryGetProperty("eventId", out var value) && value.ValueKind == JsonValueKind.String
                ? value.GetString() : null;
            // An unreadable kind stays unknown, so the projection can drop the row instead of guessing its target.
            kinds[id.GetString()!] = new(kind.ValueKind == JsonValueKind.String ? kind.GetString()! : "", eventId);
        }
    }

    internal async Task<int> MarkActivityInboxReadAsync(string bearer, string[] ids, Action current, CancellationToken token,
        ActivityRequestFence activityFence, BridgeAccountContext? owner = null,
        IReadOnlyDictionary<string, string>? noticeKeysById = null,
        (object Attachment, long Revision, long Connection)? activityAuthority = null,
        Action? confirmOwner = null)
    {
        if (ActivityRoute is not null) await ActivityRoute.WaitAsync(token).ConfigureAwait(false);
        if (ActivityResourceBaseUri is not null)
        {
            if (owner is null) throw new AccountBridgeHostException("notificationInbox.write_unavailable");
            await MarkNativeActivityFactsReadAsync(bearer, owner, ids, noticeKeysById,
                activityAuthority ?? (this, 0L, 0L), current, confirmOwner ?? current, activityFence, token);
            return ids.Length;
        }
        using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(_origin, "/api/organizations/activities/notifications/read"));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        Communities.CommunityClient.RequestActivitiesVersion(request);
        Communities.CommunityClient.RequestActivityEvents(request);
        request.Content = JsonContent.Create(new NotificationReadRequestContract(ids));
        // Never replay a write after an uncertain response.
        using var response = await activityFence.SendAsync(_http, request, token);
        if (!response.IsSuccessStatusCode)
        {
            // The caller revalidates the owning session before
            // retaining endpoint failures, even if this organization was revoked.
            var code = response.StatusCode switch
            {
                HttpStatusCode.NotFound => "activities.upgradeRequired",
                HttpStatusCode.Unauthorized => "activities.unauthenticated",
                HttpStatusCode.Forbidden => "activities.scopeRequired",
                HttpStatusCode.ServiceUnavailable => "ACTIVITIES_UNAVAILABLE",
                _ => "notificationInbox.write_unavailable"
            };
            throw new AccountBridgeHostException(code, httpStatus: response.StatusCode);
        }
        var confirm = confirmOwner ?? current;
        confirm();
        await response.Content.LoadIntoBufferAsync(4096);
        var receipt = await response.Content.ReadFromJsonAsync<NotificationReadResponseContract>(Json, token);
        confirm();
        if (receipt is null || receipt.UpdatedCount < 0 || receipt.UpdatedCount > ids.Length || receipt.ReadAt == default)
            throw new AccountBridgeHostException("notificationInbox.write_unavailable");
        return receipt.UpdatedCount;
    }

    // A missing route is the compatibility signal. Other failures leave the rows unread.
    private async Task<bool> SendNativeActivityNoticeMarkAsync(string bearer, string[] noticeKeys,
        ActivityRequestFence fence, CancellationToken token)
    {
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        using var request = new HttpRequestMessage(HttpMethod.Post,
            new Uri(ActivityResourceBaseUri!, Communities.CommunityClient.NativeActivitiesPath + "/notifications/mark-read"));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        request.Content = JsonContent.Create(new { schemaVersion = 1, noticeKeys });
        try
        {
            using var response = await fence.SendAsync(_http, request, budget.Token);
            if (response.StatusCode == HttpStatusCode.NotFound) return false;
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new AccountBridgeHostException("activities.unauthenticated", httpStatus: response.StatusCode);
            if (response.StatusCode == HttpStatusCode.Forbidden)
                throw new AccountBridgeHostException("activities.scopeRequired", httpStatus: response.StatusCode);
            if (!response.IsSuccessStatusCode)
                throw new AccountBridgeHostException("notificationInbox.write_unavailable",
                    retryable: (int)response.StatusCode >= 500, httpStatus: response.StatusCode);
            using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, budget.Token, 4096);
            var body = document.RootElement;
            var marked = body.GetProperty("marked").GetInt32();
            if (body.GetProperty("schemaVersion").GetInt32() != 1 || marked != noticeKeys.Length)
                throw new AccountBridgeHostException("notificationInbox.write_unavailable", true);
            return true;
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested)
        { throw new AccountBridgeHostException("notificationInbox.write_unavailable", true); }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException or
            InvalidOperationException or FormatException or KeyNotFoundException)
        { throw new AccountBridgeHostException("notificationInbox.write_unavailable", true); }
    }

    private async Task<byte[]> GetActivitiesInboxAsync(string path, string bearer, CancellationToken token,
        ActivityRequestFence? activityFence = null)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(_origin, path));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        try
        {
            using var response = await (activityFence is null
                ? _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token)
                : activityFence.SendAsync(_http, request, deadline.Token));
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new AccountBridgeHostException("accountSafety.identity_unavailable", httpStatus: activityFence is null ? null : response.StatusCode);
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

}

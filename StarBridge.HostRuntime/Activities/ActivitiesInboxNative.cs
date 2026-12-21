using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.Core.TrustSafety;
using StarBridge.HostRuntime.Communities;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class AccountSafetyClient
{
    internal Auth.ScmRouteState? ActivityRoute { get; init; }
    private readonly Uri? _activityRoot;
    internal bool UsesNativeActivities => ActivityRoute is not null || _activityRoot is not null;
    internal Uri? ActivityResourceBaseUri { get => ActivityRoute?.Resolved.Options.ResourceServerBaseUri ?? _activityRoot; init => _activityRoot = value; }
    private const int NativeFactsRequestVersion = 3;
    private const int LegacyNativeFactsRequestVersion = 2;
    private static readonly TimeSpan NativeNoticeProbeInterval = TimeSpan.FromMinutes(10);
    internal TimeProvider NativeNoticeClock { get; init; } = TimeProvider.System;
    private (object Attachment, long Connection, DateTimeOffset RetryAt)? _nativeNoticeCompatibility;
    private readonly SemaphoreSlim _nativeNoticeProbe = new(1, 1);

    private sealed record NativeActivityFact(NotificationItemContract Item, ActivityNoticeKind Kind);
    private sealed class NativeActivityRead(BridgeAccountContext owner, object attachment, long connection)
    {
        internal BridgeAccountContext Owner { get; } = owner;
        internal object Attachment { get; } = attachment;
        internal long Connection { get; } = connection;
        internal Dictionary<string, (string Key, DateTimeOffset At)> Confirmed { get; } = new(StringComparer.Ordinal);
    }
    private enum NativeActivityFactsStatus { Complete, Partial, Denied, Unsupported }
    private sealed record NativeActivitySnapshot(BridgeAccountContext Owner,
        (object Attachment, long Revision, long Connection) Authority, NativeActivityFact[] Facts);
    private readonly object _nativeActivitySnapshotGate = new();
    private readonly HashSet<NativeActivityRead> _nativeActivityReads = [];
    private NativeActivitySnapshot? _nativeActivitySnapshot;
    private long _nativeActivitySnapshotSequence;
    private long _nativeActivitySequence;

    // Older servers only publish notification facts. Keep their read acknowledgements in memory.
    private readonly ConcurrentDictionary<(BridgeAccountContext Owner, string Id), DateTimeOffset> _nativeActivityRead = new();

    private void MarkNativeActivityFactsRead(BridgeAccountContext owner, string[] ids, Action current, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        current();
        var now = NativeNoticeClock.GetUtcNow();
        foreach (var item in _nativeActivityRead)
            if (item.Value < now.AddDays(-7)) _nativeActivityRead.TryRemove(item.Key, out _);
        foreach (var id in ids) _nativeActivityRead.TryAdd((owner, id), now);
        current();
    }

    private async Task MarkNativeActivityFactsReadAsync(string bearer, BridgeAccountContext owner, string[] ids,
        IReadOnlyDictionary<string, string>? noticeKeysById, (object Attachment, long Revision, long Connection) authority,
        Action current, Action confirmOwner, ActivityRequestFence fence, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        current();
        var noticeKeys = ids.Select(id => noticeKeysById?.GetValueOrDefault(id)).OfType<string>()
            .Distinct(StringComparer.Ordinal).ToArray();
        if (noticeKeys.Length == 0 || UseNativeNoticeCompatibility(authority))
        {
            MarkNativeActivityFactsRead(owner, ids, current, token);
            return;
        }
        if (noticeKeys.Length > 100) throw new AccountBridgeHostException("notificationInbox.write_unavailable");
        var marked = await SendNativeActivityNoticeMarkAsync(bearer, noticeKeys, fence, token);
        token.ThrowIfCancellationRequested();
        confirmOwner();
        if (!marked)
        {
            RememberNativeNoticeCompatibility(authority);
            MarkNativeActivityFactsRead(owner, ids, confirmOwner, token);
            return;
        }

        var localIds = ids.Where(id => noticeKeysById!.GetValueOrDefault(id) is null).ToArray();
        if (localIds.Length > 0) MarkNativeActivityFactsRead(owner, localIds, confirmOwner, token);

        // Keep an acknowledged write visible if the next facts read needs the last complete snapshot.
        var now = NativeNoticeClock.GetUtcNow();
        var confirmed = new Dictionary<string, (string Key, DateTimeOffset At)>(StringComparer.Ordinal);
        foreach (var id in ids)
            if (noticeKeysById!.GetValueOrDefault(id) is { } key) confirmed.TryAdd(id, (key, now));
        lock (_nativeActivitySnapshotGate)
        {
            foreach (var read in _nativeActivityReads)
                if (read.Owner == owner && ReferenceEquals(read.Attachment, authority.Attachment) &&
                    read.Connection == authority.Connection)
                    foreach (var (id, mark) in confirmed) read.Confirmed.TryAdd(id, mark);

            if (_nativeActivitySnapshot is { } snapshot && snapshot.Owner == owner && snapshot.Authority == authority)
            {
                _nativeActivitySnapshotSequence = ++_nativeActivitySequence;
                _nativeActivitySnapshot = snapshot with
                {
                    Facts = ApplyConfirmedNativeNoticeReads(snapshot.Facts, confirmed)
                };
            }
        }
    }

    private static NativeActivityFact[] ApplyConfirmedNativeNoticeReads(NativeActivityFact[] facts,
        Dictionary<string, (string Key, DateTimeOffset At)> confirmed) =>
        confirmed.Count == 0 ? facts : facts.Select(fact => fact.Item.ReadAt is null &&
            confirmed.TryGetValue(fact.Item.NotificationId, out var mark) &&
            (fact.Kind.NoticeKey is null || fact.Kind.NoticeKey == mark.Key)
                ? fact with { Item = fact.Item with { ReadAt = mark.At } } : fact).ToArray();

    private (long Connection, DateTimeOffset RetryAt)? NativeNoticeCompatibility(object attachment)
    {
        lock (_nativeActivitySnapshotGate)
            return _nativeNoticeCompatibility is { } compatibility &&
                ReferenceEquals(compatibility.Attachment, attachment)
                ? (compatibility.Connection, compatibility.RetryAt) : null;
    }

    private bool UseNativeNoticeCompatibility((object Attachment, long Revision, long Connection) authority) =>
        IsNativeNoticeCompatibilityActive(NativeNoticeCompatibility(authority.Attachment), authority.Connection);

    private bool IsNativeNoticeCompatibilityActive((long Connection, DateTimeOffset RetryAt)? evidence, long connection) =>
        evidence is { } prior && prior.Connection == connection && prior.RetryAt > NativeNoticeClock.GetUtcNow();

    private void RememberNativeNoticeCompatibility((object Attachment, long Revision, long Connection) authority)
    {
        lock (_nativeActivitySnapshotGate)
            _nativeNoticeCompatibility = (authority.Attachment, authority.Connection,
                NativeNoticeClock.GetUtcNow() + NativeNoticeProbeInterval);
    }

    private async Task<NotificationItemContract[]> ReadNativeActivityInboxAsync(string bearer, BridgeAccountContext owner,
        ActivityRequestFence fence, Dictionary<string, ActivityNoticeKind>? kinds, CancellationToken token,
        Func<(object Attachment, long Revision, long Connection)>? activityAuthority)
    {
        var authority = activityAuthority?.Invoke() ?? (this, 0L, 0L);
        var read = new NativeActivityRead(owner, authority.Attachment, authority.Connection);
        long sequence;
        lock (_nativeActivitySnapshotGate)
        {
            sequence = ++_nativeActivitySequence;
            _nativeActivityReads.Add(read);
        }
        try
        {
            var (result, compatibility) = await ReadNativeActivityFactsWithCompatibilityAsync(bearer, fence, token, authority);
            token.ThrowIfCancellationRequested();
            authority = activityAuthority?.Invoke() ?? authority;
            var facts = ResolveNativeActivityFacts(result, read, authority, sequence);
            return facts.Select(fact =>
            {
                var useMemory = compatibility || fact.Kind.NoticeKey is null;
                if (kinds is not null)
                    kinds[fact.Item.NotificationId] = useMemory ? fact.Kind with { NoticeKey = null } : fact.Kind;
                if (useMemory && _nativeActivityRead.TryGetValue((owner, fact.Item.NotificationId), out var mark))
                    return fact.Item with { ReadAt = fact.Item.ReadAt ?? mark };
                return fact.Item;
            }).ToArray();
        }
        finally
        {
            lock (_nativeActivitySnapshotGate) _nativeActivityReads.Remove(read);
        }
    }

    private async Task<((NativeActivityFactsStatus Status, NativeActivityFact[] Facts)? Result, bool Compatibility)>
        ReadNativeActivityFactsWithCompatibilityAsync(string bearer, ActivityRequestFence fence, CancellationToken token,
            (object Attachment, long Revision, long Connection) authority)
    {
        var evidence = NativeNoticeCompatibility(authority.Attachment);
        if (IsNativeNoticeCompatibilityActive(evidence, authority.Connection))
            return (await ReadNativeActivityFactsAsync(bearer, fence, token, LegacyNativeFactsRequestVersion), true);

        // On reconnect the previous deadline is stale, but its compatibility evidence still applies.
        var probing = evidence is not null;
        if (probing) await _nativeNoticeProbe.WaitAsync(token);
        try
        {
            if (probing) evidence = NativeNoticeCompatibility(authority.Attachment);
            if (!IsNativeNoticeCompatibilityActive(evidence, authority.Connection))
            {
                var result = await ReadNativeActivityFactsAsync(bearer, fence, token, NativeFactsRequestVersion);
                token.ThrowIfCancellationRequested();
                if (result?.Status != NativeActivityFactsStatus.Unsupported && (result is not null || evidence is null))
                {
                    if (evidence is { } prior &&
                        result?.Status is NativeActivityFactsStatus.Complete or NativeActivityFactsStatus.Partial)
                        lock (_nativeActivitySnapshotGate)
                            if (_nativeNoticeCompatibility == (authority.Attachment, prior.Connection, prior.RetryAt))
                                _nativeNoticeCompatibility = null;
                    return (result, false);
                }
                RememberNativeNoticeCompatibility(authority);
            }
        }
        finally
        {
            if (probing) _nativeNoticeProbe.Release();
        }
        return (await ReadNativeActivityFactsAsync(bearer, fence, token, LegacyNativeFactsRequestVersion), true);
    }

    private NativeActivityFact[] ResolveNativeActivityFacts(
        (NativeActivityFactsStatus Status, NativeActivityFact[] Facts)? result, NativeActivityRead read,
        (object Attachment, long Revision, long Connection) authority, long sequence)
    {
        lock (_nativeActivitySnapshotGate)
        {
            var facts = ApplyConfirmedNativeNoticeReads(result?.Facts ?? [], read.Confirmed);
            if (result?.Status is NativeActivityFactsStatus.Complete or NativeActivityFactsStatus.Denied)
            {
                if (sequence > _nativeActivitySnapshotSequence)
                {
                    _nativeActivitySnapshotSequence = sequence;
                    _nativeActivitySnapshot = result.Value.Status == NativeActivityFactsStatus.Complete
                        ? new(read.Owner, authority, facts) : null;
                }
            }
            else if (_nativeActivitySnapshot is { } snapshot && snapshot.Owner == read.Owner && snapshot.Authority == authority)
            {
                var cutoff = DateTimeOffset.UtcNow.AddDays(-7);
                var updates = facts.Where(fact => fact.Kind.NoticeKey is not null)
                    .ToDictionary(fact => fact.Item.NotificationId, StringComparer.Ordinal);
                facts = snapshot.Facts.Where(fact => fact.Item.CreatedAt >= cutoff)
                    .Select(fact => updates.TryGetValue(fact.Item.NotificationId, out var update) ? fact with
                    {
                        Item = fact.Item with { ReadAt = update.Item.ReadAt },
                        Kind = fact.Kind with { NoticeKey = update.Kind.NoticeKey }
                    } : fact).ToArray();
                facts = ApplyConfirmedNativeNoticeReads(facts, read.Confirmed);
                if (updates.Count > 0 && sequence > _nativeActivitySnapshotSequence)
                {
                    _nativeActivitySnapshotSequence = sequence;
                    _nativeActivitySnapshot = snapshot with { Facts = facts };
                }
            }
            return facts;
        }
    }

    // A failed read has no result. Only a complete response can supply a new snapshot.
    private async Task<(NativeActivityFactsStatus Status, NativeActivityFact[] Facts)?> ReadNativeActivityFactsAsync(
        string bearer, ActivityRequestFence fence,
        CancellationToken token, int requestVersion)
    {
        var includesReadState = requestVersion == NativeFactsRequestVersion;
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(TimeSpan.FromSeconds(10));
        using var request = new HttpRequestMessage(HttpMethod.Post,
            new Uri(ActivityResourceBaseUri!, CommunityClient.NativeActivitiesPath + "/notifications/read-facts"));
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        request.Headers.CacheControl = new CacheControlHeaderValue { NoCache = true, NoStore = true };
        request.Content = JsonContent.Create(new { schemaVersion = requestVersion, includePrimaryFleet = true });
        try
        {
            using var response = await fence.SendAsync(_http, request, budget.Token);
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new AccountBridgeHostException("activities.unauthenticated", httpStatus: response.StatusCode);
            // A scope denial invalidates the cached rows for this authority.
            if (response.StatusCode == HttpStatusCode.Forbidden) return (NativeActivityFactsStatus.Denied, []);
            if (includesReadState && response.StatusCode == HttpStatusCode.BadRequest)
                return (NativeActivityFactsStatus.Unsupported, []);
            if (!response.IsSuccessStatusCode) return null;
            using var document = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, budget.Token, MaximumBytes);
            var body = document.RootElement;
            if (body.ValueKind != JsonValueKind.Object) return null;
            if (!body.TryGetProperty("schemaVersion", out var schema) ||
                schema.ValueKind != JsonValueKind.Number ||
                !schema.TryGetInt32(out var responseVersion) ||
                responseVersion != (includesReadState ? 2 : 1))
                return includesReadState ? (NativeActivityFactsStatus.Unsupported, []) : null;
            var complete = body.GetProperty("complete");
            if (complete.ValueKind is not (JsonValueKind.True or JsonValueKind.False) ||
                body.GetProperty("facts") is not { ValueKind: JsonValueKind.Array } facts || facts.GetArrayLength() > 100)
                return null;
            var result = new Dictionary<string, NativeActivityFact>(StringComparer.Ordinal);
            foreach (var fact in facts.EnumerateArray())
            {
                var scope = fact.GetProperty("scope");
                if (!scope.GetProperty("scopeType").ValueEquals("OFFICIAL_FLEET")) continue;
                var fleet = scope.GetProperty("scopeId").GetString();
                var activity = fact.GetProperty("activityId").GetString();
                var kind = fact.GetProperty("type").GetString();
                if (kind is not ("PollCreated" or "EventCreated" or "EventRescheduled" or "EventCancelled")) continue;
                if (fleet is not { Length: > 0 and <= 256 } || fleet.Any(char.IsControl) ||
                    activity is null || !(kind == "PollCreated" ? CommunityClient.ActivityPollId(activity) :
                        CommunityClient.ActivityEventId(activity))) return null;
                if (kind is "EventRescheduled" or "EventCancelled" &&
                    (!fact.TryGetProperty("registeredAtChange", out var registered) || registered.ValueKind != JsonValueKind.True))
                    continue;
                var timestamp = fact.GetProperty("createdAt").GetDateTimeOffset();
                if (!fact.GetProperty("creationVersion").TryGetInt64(out var version) || version < 1) return null;
                var id = "activity:" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
                    JsonSerializer.Serialize(new { fleet, activity, kind, version }))));
                var title = kind switch
                {
                    "PollCreated" => "组织发起了新投票",
                    "EventCreated" => "组织发布了新日程",
                    "EventRescheduled" => "你报名的日程已改期",
                    _ => "你报名的日程已取消"
                };
                string? noticeKey = null;
                DateTimeOffset? readAt = null;
                if (includesReadState)
                {
                    noticeKey = fact.GetProperty("noticeKey").GetString();
                    if (noticeKey is not { Length: 64 } ||
                        noticeKey.Any(c => c is not (>= '0' and <= '9' or >= 'a' and <= 'f'))) return null;
                    var value = fact.GetProperty("readAt");
                    if (value.ValueKind != JsonValueKind.Null) readAt = value.GetDateTimeOffset();
                }
                // Newer resource servers name the poll or schedule; older ones
                // and unusable names keep the generic line.
                var detail = fact.TryGetProperty("title", out var named) && named.ValueKind == JsonValueKind.String &&
                    named.GetString()?.Trim() is { Length: > 0 } name && !name.Any(char.IsControl)
                        ? name.Length > 120 ? name[..119] + "…" : name
                        : "前往活动查看详情。";
                var item = new NotificationItemContract(id, "activities", "normal", title, detail,
                    timestamp, readAt, "查看活动", "organization_activities", "OFFICIAL_FLEET:" + fleet,
                    "organization_activity", activity, true, 1);
                result[id] = new(item, new(kind, kind == "PollCreated" ? null : activity, noticeKey));
            }
            return (complete.GetBoolean() ? NativeActivityFactsStatus.Complete : NativeActivityFactsStatus.Partial,
                result.Values.ToArray());
        }
        catch (OperationCanceledException) when (!token.IsCancellationRequested) { return null; }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException or
            InvalidOperationException or FormatException or KeyNotFoundException) { return null; }
    }
}

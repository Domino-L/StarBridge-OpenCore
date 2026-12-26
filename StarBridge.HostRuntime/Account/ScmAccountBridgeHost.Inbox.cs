namespace StarBridge.HostRuntime.Account;

using System.Text.Json;
using System.Net.Http;
using StarBridge.HostRuntime.Auth;
using StarBridge.Core.TrustSafety;
using StarBridge.NativeBridge;

internal sealed partial class ScmAccountBridgeHost
{
    private sealed record InboxLease(BridgeAccountContext Owner, long Generation, DateTimeOffset Expires, Dictionary<string, string> Ids);
    private InboxLease? _inboxLease;

    private static bool InboxScmFailure(Exception e) => e is HttpRequestException or
        OperationCanceledException or ScmApiProtocolException or JsonException or IOException or
        AccountBridgeHostException;

    private static string? InboxTradeReference(NotificationItemContract item, bool fromScm) =>
        fromScm && item.SourceType == "scm" && item.ActionTarget == "marketplace_trade" &&
        item.ActionEntityId is { Length: 32 } reference &&
        reference.All(c => char.IsAsciiDigit(c) || c is >= 'a' and <= 'f') ? reference : null;

    private const int InboxHistoryPageLimit = 98;
    private sealed record InboxSourceStatus(bool Ok, int Count, bool HasMore,
        bool? HistoryLimit = null, int? Page = null, string? Snapshot = null, string? Mode = null);
    private sealed record InboxHistory(BridgeAccountContext Owner, long Generation, string Id,
        (string Boundary, long? Total)[] Pages);
    private InboxHistory? _inboxHistory;
    private sealed record InboxSources(InboxSourceStatus Relay, InboxSourceStatus Scm);
    private sealed record MergedInbox((NotificationItemContract Item, bool FromScm)[] Rows, InboxSources Sources);

    private static bool NotificationsBlocked => RelayServicePolicy.Current.Blocked(Updates.RelayFeature.Notifications);

    private async Task<MergedInbox> MergeInboxAsync(NotificationItemContract[] relayItems, ScmOAuthSession? scm,
        JsonElement request, int throughPage, BridgeAccountContext owner, long generation, Func<bool> current,
        bool allowScmCache, CancellationToken token)
    {
        var scmItems = new List<NotificationItemContract>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var skipped = 0;
        var ok = scm is null;
        var includeSources = AccountSafetyRequest.RequestsInboxSources(request);
        var requestedId = request.TryGetProperty("scmSnapshot", out var snapshot) ? snapshot.GetString() : null;
        var history = Volatile.Read(ref _inboxHistory);
        var page = 1;
        var hasMore = false;
        string? snapshotId = null;
        if (scm is not null && scm.Capabilities.Contains("profile.read", StringComparer.Ordinal))
        {
            try
            {
                var revision = Interlocked.Read(ref _inboxScmRevision);
                var first = await ReadScmInboxPageAsync(scm, 1, current, allowScmCache && throughPage == 1, token);
                var pages = new List<OAuthPkceClient.NotificationMessagePage> { first };
                if (includeSources && throughPage > 1 && history is not null && history.Owner == owner &&
                    history.Generation == generation && history.Id == requestedId &&
                    (throughPage == history.Pages.Length || throughPage == history.Pages.Length + 1) && first.HasMore && Fingerprint(first) == history.Pages[0])
                {
                    // Read the candidate tail first, then verify the displayed prefix
                    // against its pinned order and total before emitting any extension.
                    var tail = await ReadScmInboxPageAsync(scm, throughPage, current, false, token);
                    var matches = tail.Total == first.Total &&
                        (throughPage > history.Pages.Length || Fingerprint(tail) == history.Pages[throughPage - 1]);
                    for (var index = 2; matches && index < throughPage; index++)
                    {
                        var previous = await ReadScmInboxPageAsync(scm, index, current, false, token);
                        matches = previous.HasMore && Fingerprint(previous) == history.Pages[index - 1];
                        pages.Add(previous);
                    }
                    // A head insertion during an offset fetch can shift every boundary.
                    var head = await _oauth.ReadNotificationMessagePageAsync(scm, 1, current, token,
                        _realtimeGate, observeFirstPage: false);
                    matches &= Fingerprint(head) == Fingerprint(first) &&
                        revision == Interlocked.Read(ref _inboxScmRevision);
                    if (matches)
                    {
                        pages[0] = head;
                        pages.Add(tail);
                        // Reject crossed boundaries, including cases where offsets drift
                        // while SCM leaves the total unchanged.
                        var ids = new HashSet<string>(StringComparer.Ordinal);
                        matches = pages.SelectMany(value => value.Items).All(item => ids.Add(item.NotificationId));
                    }
                    if (!matches)
                    {
                        pages.Clear();
                        pages.Add(head);
                    }
                }
                page = pages.Count;
                hasMore = pages[^1].HasMore;
                if (includeSources && current())
                {
                    snapshotId = page > 1 ? history!.Id : Guid.NewGuid().ToString("N");
                    Volatile.Write(ref _inboxHistory, new(owner, generation, snapshotId,
                        pages.Select(Fingerprint).ToArray()));
                }
                foreach (var next in pages)
                {
                    skipped += next.Skipped;
                    foreach (var item in next.Items)
                    {
                        if (seen.Add(item.NotificationId)) scmItems.Add(item);
                        else skipped++;
                    }
                }
                ok = true;
            }
            catch (Exception error) when (InboxScmFailure(error) && !token.IsCancellationRequested)
            {
                // An incomplete upstream read publishes no mixed-version SCM rows.
            }
        }
        static (string Boundary, long? Total) Fingerprint(OAuthPkceClient.NotificationMessagePage value) =>
            (value.Boundary, value.Total);
        token.ThrowIfCancellationRequested();
        var rows = relayItems.Select(item => (Item: item, FromScm: false))
            .Concat(scmItems.Select(item => (Item: item, FromScm: true)))
            .Where(row => row.Item.ActionTarget != "friend_chat")
            .OrderByDescending(row => row.Item.CreatedAt).ToArray();
        var scmStatus = new InboxSourceStatus(ok, rows.Count(row => row.FromScm),
            hasMore && page < InboxHistoryPageLimit, hasMore && page == InboxHistoryPageLimit ? true : null,
            page, snapshotId);
        var relayStatus = NotificationsBlocked
            ? new InboxSourceStatus(false, 0, false, Mode: RelayServicePolicy.Current.Modes["notifications"])
            : new InboxSourceStatus(true, rows.Length - scmStatus.Count, false);
        if (current())
        {
            var categories = string.Join(",", rows.GroupBy(row => row.Item.Category switch
            {
                "activities" or "fleet" or "room" or "safety" or "social" or "system" or "trade" or "tradeChat" => row.Item.Category,
                _ => "other"
            }).OrderBy(group => group.Key, StringComparer.Ordinal).Select(group => $"{group.Key}={group.Count()}"));
            ScmAuthDiagnostics.Write("notification-inbox", "notification-inbox", "observation",
                $"relay={relayStatus.Count} scm={scmStatus.Count} skipped={skipped} categories={categories}");
        }
        return new(rows, new(relayStatus, scmStatus));
    }

    public async Task<object> ReadNotificationInboxAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var allowScmCache = AccountSafetyRequest.InboxRead(payload, out var scmPage);
        if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
        if (_reauthorizationRequired)
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        var session = RequireRelaySession(context);
        var generation = Generation;
        var client = _accountSafety ?? throw new AccountBridgeHostException("notificationInbox.unavailable");
        var result = NotificationsBlocked
            ? (Result: AccountSafetyClient.EmptyInbox(), ActiveSession: session)
            : await SendRelayRequestAsync(session, (active, ct) => client.ReadInboxAsync(active.AccessToken, ct), token);
        token.ThrowIfCancellationRequested();
        if (_disposed || generation != Generation) throw new BridgeStaleGenerationException(generation, Generation);
        RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
        _session = result.ActiveSession.Scm;
        bool Current() => !_disposed && generation == Generation && CurrentContext == context &&
            !_reauthorizationRequired && !_credentialTemporarilyUnavailable;
        var hallInbox = HallInboxConnection;
        var includeSources = AccountSafetyRequest.RequestsInboxSources(payload);
        var merged = await MergeInboxAsync(result.Result.Items.ToArray(), result.ActiveSession.Scm,
            payload, scmPage, context, generation, Current, allowScmCache, token);
        token.ThrowIfCancellationRequested();
        if (!Current()) throw new BridgeStaleGenerationException(generation, Generation);
        RequireSameRelaySession(RequireRelaySession(context), result.ActiveSession);
        var ids = new Dictionary<string, string>();
        var items = merged.Rows.Select(row => {
                var (x, fromScm) = row;
                var reference = Guid.NewGuid().ToString("N");
                ids.Add(reference, x.NotificationId);
                var eventKey = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
                    System.Text.Encoding.UTF8.GetBytes(JsonSerializer.Serialize(context) + "\n" + x.NotificationId))).ToLowerInvariant();
                return new { reference, eventKey, x.Category, x.Priority, x.Title, x.Body, x.CreatedAt,
                    read = x.ReadAt is not null, x.ActionTarget, x.ActionLabel, x.IsAvailable, x.GroupCount,
                    ActionEntityId = InboxTradeReference(x, fromScm) };
            }).ToArray();
        _inboxLease = new(context, generation, DateTimeOffset.UtcNow.AddMinutes(10), ids);
        return new { schemaVersion = 1, items, unreadCount = items.Count(x => !x.read), result.Result.UpdatedAt,
            scmPushHealthy = InboxPushHealthy, sources = includeSources ? merged.Sources : null,
            // Flutter treats a missing hall readiness flag as false. Bridge JSON omits nulls.
            hallInboxReady = includeSources ? HallInboxReady(hallInbox, result.ActiveSession.Scm, merged) : null };
    }

    public async Task<object> MarkNotificationInboxReadAsync(BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        var (refs, detailed) = InboxMarkRequest(payload);
        var lease = _inboxLease;
        var session = await ReadDirectRelaySessionAsync(context, token).ConfigureAwait(false);
        void Current() {
            token.ThrowIfCancellationRequested();
            if (_credentialTemporarilyUnavailable && !_reauthorizationRequired)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.CredentialTemporarilyUnavailable, retryable: true);
            if (_reauthorizationRequired)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
            if (_disposed || lease is null || lease.Owner != context || lease.Generation != Generation ||
                lease.Expires <= DateTimeOffset.UtcNow || !ReferenceEquals(lease, _inboxLease))
                throw new AccountBridgeHostException("notificationInbox.stale");
            RequireSameRelaySession(RequireRelaySession(context), session);
        }
        Current();
        if (refs.Any(x => !lease!.Ids.ContainsKey(x)))
            throw new AccountBridgeHostException("notificationInbox.invalid_request");
        var client = _accountSafety ?? throw new AccountBridgeHostException("notificationInbox.unavailable");
        var sources = refs.Select(reference => (Reference: reference, Id: lease!.Ids[reference])).ToArray();
        var anyConfirmed = false;
        var confirmed = new HashSet<string>(StringComparer.Ordinal);
        var localOnly = new HashSet<string>(StringComparer.Ordinal);
        try
        {
            await MarkOrdinaryInboxAsync(client, session, sources, Current, token, detailed, confirmed, localOnly,
                () => anyConfirmed = true);
            Current();
            return InboxMarkResult(refs, confirmed, localOnly, detailed);
        }
        finally
        {
            // A successful prefix is permanent, even when a later write fails or the caller exits.
            // The single event wakes the existing readers; its revision forbids healthy-cache reuse.
            if (anyConfirmed) ObserveInboxReadChanged(lease!.Generation);
        }
    }

    private static (string[] References, bool Detailed) InboxMarkRequest(JsonElement payload)
    {
        if (payload.ValueKind != JsonValueKind.Object ||
            !payload.TryGetProperty("schemaVersion", out var schema) || schema.ValueKind != JsonValueKind.Number ||
            !schema.TryGetInt32(out var version) || version != 1 ||
            !payload.TryGetProperty("references", out var rows) || rows.ValueKind != JsonValueKind.Array ||
            rows.GetArrayLength() is < 1 or > 5000)
            throw new AccountBridgeHostException("notificationInbox.invalid_request");
        var hasDetails = payload.TryGetProperty("includeResults", out var details);
        if (payload.EnumerateObject().Count() != (hasDetails ? 3 : 2) ||
            (hasDetails && details.ValueKind is not (JsonValueKind.True or JsonValueKind.False)))
            throw new AccountBridgeHostException("notificationInbox.invalid_request");
        var references = rows.EnumerateArray().Select(row => row.ValueKind == JsonValueKind.String
            ? row.GetString()! : "").ToArray();
        if (references.Any(string.IsNullOrEmpty) || references.Distinct(StringComparer.Ordinal).Count() != references.Length)
            throw new AccountBridgeHostException("notificationInbox.invalid_request");
        return (references, details.ValueKind == JsonValueKind.True);
    }

    private static object InboxMarkResult(string[] references, HashSet<string> confirmed,
        HashSet<string> localOnly, bool detailed) =>
        new { schemaVersion = 1, confirmed = references.All(r => confirmed.Contains(r) || localOnly.Contains(r)),
            results = detailed ? references.Select(reference => new {
                reference, confirmed = confirmed.Contains(reference),
                localOnly = localOnly.Contains(reference) ? true : (bool?)null
            }).ToArray() : null };

    private static HashSet<string> InboxReadIds(NotificationInboxContract inbox) => inbox.Items
        .Where(item => item.ReadAt is not null).Select(item => item.NotificationId).ToHashSet(StringComparer.Ordinal);

    private async Task<bool> MarkOrdinaryInboxAsync(AccountSafetyClient client, RelayRequestSession session,
        (string Reference, string Id)[] sources, Action current, CancellationToken token, bool detailed,
        HashSet<string> confirmed, HashSet<string> localOnly, Action anyConfirmed)
    {
        var relay = sources.Where(row => !row.Id.StartsWith("scm:", StringComparison.Ordinal)).ToArray();
        if (NotificationsBlocked)
        {
            // A lease can predate suspension. Keep these reads local to its
            // owner, without emitting a remote change or replaying the write.
            current();
            foreach (var row in relay) localOnly.Add(row.Reference);
        }
        else if (relay.Length > 0)
        {
            try
            {
                var updated = await client.MarkInboxReadAsync(session.AccessToken,
                    relay.Select(row => row.Id).ToArray(), current, token);
                if (updated > 0 || !detailed) anyConfirmed();
                HashSet<string>? readIds = null;
                if (detailed && updated != relay.Length)
                {
                    // A short Relay receipt gives a count only. Reconcile the
                    // selected IDs without replaying any write.
                    var inbox = await client.ReadInboxAsync(session.AccessToken, token);
                    current();
                    readIds = InboxReadIds(inbox);
                }
                foreach (var row in relay)
                    if (readIds is null || readIds.Contains(row.Id)) confirmed.Add(row.Reference);
            }
            catch (Exception error) when (detailed && InboxScmFailure(error) && !token.IsCancellationRequested)
            {
                current();
            }
        }
        foreach (var row in sources.Where(row => row.Id.StartsWith("scm:", StringComparison.Ordinal)))
        {
            current();
            if (session.Scm is not { } scm || !scm.Capabilities.Contains("profile.write", StringComparer.Ordinal))
                return false;
            try
            {
                var result = await _oauth.MarketplaceNoticesAsync(scm, BridgePayload.From(new {
                    schemaVersion = 1, operation = "read",
                    id = long.Parse(row.Id.AsSpan(4), System.Globalization.CultureInfo.InvariantCulture)
                }), () => { current(); return true; }, token, _realtimeGate, onReadConfirmed: anyConfirmed);
                var accepted = BridgePayload.From(result.Data).GetProperty("confirmed").GetBoolean();
                current();
                RequireSameSession(scm, result.ActiveSession);
                _session = result.ActiveSession;
                if (accepted) confirmed.Add(row.Reference);
                else if (!detailed) return false;
            }
            catch (Exception error) when (InboxScmFailure(error) && !token.IsCancellationRequested)
            {
                current();
                if (!detailed) return false;
            }
        }
        return true;
    }
}

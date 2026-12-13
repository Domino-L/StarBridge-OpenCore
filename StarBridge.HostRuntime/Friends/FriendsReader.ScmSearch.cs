using System.Diagnostics;
using System.Text.Json;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Friends;

internal sealed partial class FriendsReader
{
    private const int SearchAvatarCacheCapacity = 64;
    private static readonly TimeSpan SearchAvatarCacheAge = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan SearchAvatarDownloadTimeout = TimeSpan.FromSeconds(15);
    // 0.7.4 stopgap. Use a unified client deadline in 0.8.0 (BACKLOG-080).
    private static readonly TimeSpan ScmSearchCutoff = TimeSpan.FromSeconds(6);
    private static readonly TimeSpan ScmSearchDirectoryCutoff = TimeSpan.FromSeconds(12);
    // The 15 s client timeout also covers dispatch queueing before the host read,
    // and core chat enrichment, paging and response delivery after avatar work.
    private static readonly TimeSpan SearchAvatarBudget = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan SearchAvatarCutoff = TimeSpan.FromSeconds(8);
    internal readonly Func<Uri, CancellationToken, Task<byte[]?>> _rsiAvatarDownload;
    private readonly Dictionary<(string Owner, string AccountId, string Source), (string ImageData, DateTimeOffset CachedAt)> _searchAvatars = new();
    private long _searchAvatarCacheVersion;

    internal void ClearSearchAvatars()
    {
        lock (_targetGate) {
            _searchAvatars.Clear();
            _searchAvatarCacheVersion++;
        }
    }

    internal static bool IsScmBusinessId(string? id) => id is { Length: 71 } && id.StartsWith("scm-v1:", StringComparison.Ordinal)
        && id.Skip(7).All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');

    private static void RequireValidScmDirectoryIds(FriendsView directory)
    {
        if (All(directory).Any(row => row.AccountId.StartsWith("scm-", StringComparison.OrdinalIgnoreCase) &&
            !IsScmBusinessId(row.AccountId))) throw Invalid();
    }

    internal static FriendView ParseScmFriendIdentity(byte[] bytes, string expectedId)
    {
        try {
            if (bytes.Length > 64 * 1024) throw Invalid();
            using var document = JsonDocument.Parse(bytes);
            var root = document.RootElement;
            RejectDuplicates(root);
            if (root.EnumerateObject().Count() != 4 || root.GetProperty("schemaVersion").GetInt32() != 1 ||
                Text(root, "businessSubjectId", 71) != expectedId || !IsScmBusinessId(expectedId)) throw Invalid();
            var name = Text(root, "callSign", 128);
            if (string.IsNullOrWhiteSpace(name)) throw Invalid();
            return new(name, Text(root, "handle", 128), "friend", null, DateTimeOffset.UtcNow) { AccountId = expectedId };
        } catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException) {
            throw Invalid();
        }
    }
    internal static FriendsView ParseScmSearch(byte[] bytes, string query)
    {
        try {
            if (bytes.Length > 64 * 1024) throw Invalid();
            using var document = JsonDocument.Parse(bytes);
            var root = document.RootElement;
            RejectDuplicates(root);
            var schemaVersion = root.GetProperty("schemaVersion").GetInt32();
            if (root.EnumerateObject().Count() != 2 || schemaVersion is not (1 or 2)) throw Invalid();
            var users = root.GetProperty("users");
            if (users.GetArrayLength() > 20) throw Invalid();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var rows = users.EnumerateArray().Select(user => {
                var fieldCount = user.EnumerateObject().Count();
                string? avatarSourceUrl = null;
                if (schemaVersion == 2 && fieldCount == 4) {
                    if (!user.TryGetProperty("avatarUrl", out var avatar) ||
                        avatar.ValueKind is not (JsonValueKind.String or JsonValueKind.Null)) throw Invalid();
                    avatarSourceUrl = Account.RsiAvatarImage.Validate(avatar.GetString())?.AbsoluteUri;
                } else if (fieldCount != 3) throw Invalid();
                var id = Text(user, "businessSubjectId", 71);
                var name = Text(user, "callSign", 128);
                var handle = Text(user, "handle", 128);
                if (!IsScmBusinessId(id) || !seen.Add(id) || string.IsNullOrWhiteSpace(name)) throw Invalid();
                return new FriendView(name, handle, "none", null, DateTimeOffset.UtcNow) {
                    AccountId = id, AvatarSourceUrl = avatarSourceUrl
                };
            }).ToArray();
            return new(query, null, [], [], [], [], rows);
        } catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or OverflowException) {
            throw Invalid();
        }
    }

    internal async Task<FriendsView> ReadScmSearchAsync(string bearer, string query,
        Func<string, CancellationToken, Task<FriendsView>> search, CancellationToken token, string scope, Action ensureCurrent,
        bool includeAvatars = true, long? searchStartedAt = null,
        bool issueTargets = true)
    {
        var started = searchStartedAt ?? Stopwatch.GetTimestamp();
        var owner = Owner(bearer, scope);
        var found = await ReadBeforeAsync(ScmSearchCutoff, ct => search(query, ct));
        // Relay owns relationships, Java owns searchable identity/Handle. Do not merge Relay identity fields.
        var (directory, current) = await ReadBeforeAsync(ScmSearchDirectoryCutoff, async ct => {
            var snapshot = await ReadAsync(bearer, null, ct, scope, issueTargets: false);
            RequireValidScmDirectoryIds(snapshot);
            ct.ThrowIfCancellationRequested();
            // Linked accounts are listed under a legacy identity that search never returns.
            var relationships = await ReadScmRelationshipsAsync(bearer, found.Results.Select(row => row.AccountId).ToArray(), ct);
            return (snapshot, relationships);
        });
        var relations = All(directory).ToDictionary(row => row.AccountId, row => row.Relationship, StringComparer.Ordinal);
        var results = found.Results.Select(row => {
            if (relations.TryGetValue(row.AccountId, out var relation)) return row with { Relationship = relation };
            if (current is null || !current.TryGetValue(row.AccountId, out var state)) return row;
            return row with { Relationship = state.Relationship, Addable = state.Addable, Blockable = state.Blockable,
                ChatAvailable = state.Relationship != "friend" };
        }).Where(row => row.Relationship != "blocked").ToArray();
        var friends = MatchListedFriends(directory, results, query, owner);
        var projected = found with { Friends = friends, Results = results
            .Where(row => friends.All(friend => friend.AccountId != row.AccountId))
            // Only against a friend who is shown: otherwise the person would be in neither group.
            .Where(row => row.Relationship != "friend" || !friends.Any(friend => SamePerson(friend, row))).ToArray() };
        if (includeAvatars && projected.Results.Any(row => row.AvatarSourceUrl is not null)) {
            var remaining = SearchAvatarCutoff - Stopwatch.GetElapsedTime(started);
            if (remaining > TimeSpan.Zero) {
                var budget = remaining < SearchAvatarBudget ? remaining : SearchAvatarBudget;
                projected = projected with { Results = await AttachAvatarsAsync(projected.Results, owner, budget, token, ensureCurrent) };
            }
        }
        token.ThrowIfCancellationRequested();
        ensureCurrent();
        // A profile's relationship read must not replace the targets the open search list still uses.
        return issueTargets ? IssueTargets(projected, bearer, scope) : projected;

        async Task<T> ReadBeforeAsync<T>(TimeSpan cutoff, Func<CancellationToken, Task<T>> read)
        {
            token.ThrowIfCancellationRequested();
            var remaining = cutoff - Stopwatch.GetElapsedTime(started);
            if (remaining <= TimeSpan.Zero)
                throw new Account.AccountBridgeHostException("friends.read_transient", retryable: true);

            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
            deadline.CancelAfter(remaining);
            try {
                deadline.Token.ThrowIfCancellationRequested();
                var result = await read(deadline.Token);
                deadline.Token.ThrowIfCancellationRequested();
                return result;
            } catch (OperationCanceledException) when (!token.IsCancellationRequested && deadline.IsCancellationRequested) {
                throw new Account.AccountBridgeHostException("friends.read_transient", retryable: true);
            }
        }
    }

    private async Task<FriendView[]> AttachAvatarsAsync(FriendView[] rows, string owner, TimeSpan avatarBudget,
        CancellationToken token, Action ensureCurrent)
    {
        long cacheVersion;
        lock (_targetGate) cacheVersion = _searchAvatarCacheVersion;
        ensureCurrent();
        using var downloads = new SemaphoreSlim(4);
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(avatarBudget);
        return await Task.WhenAll(rows.Select(AttachAsync));

        async Task<FriendView> AttachAsync(FriendView row)
        {
            if (row.AvatarSourceUrl is not { } source) return row;
            try { await downloads.WaitAsync(budget.Token); }
            catch (OperationCanceledException) { token.ThrowIfCancellationRequested(); return row; }
            try {
                var key = (owner, row.AccountId, source);
                string? cachedImage = null;
                lock (_targetGate) {
                    if (_searchAvatarCacheVersion != cacheVersion) return row;
                    if (_searchAvatars.TryGetValue(key, out var cached) &&
                        DateTimeOffset.UtcNow - cached.CachedAt < SearchAvatarCacheAge)
                        cachedImage = cached.ImageData;
                }

                var data = cachedImage;
                if (data is null) {
                    using var deadline = CancellationTokenSource.CreateLinkedTokenSource(budget.Token);
                    deadline.CancelAfter(SearchAvatarDownloadTimeout);
                    var bytes = await _rsiAvatarDownload(new Uri(source), deadline.Token);
                    deadline.Token.ThrowIfCancellationRequested();
                    data = Account.RsiAvatarImage.ToImageData(bytes);
                }
                if (data is null) return row;

                var withAvatar = row with { AvatarImageData = data };
                if (JsonSerializer.SerializeToUtf8Bytes(withAvatar, BridgeProtocol.JsonOptions).Length >
                    BridgeProtocol.MaximumFrameBytes / 2) return row;
                budget.Token.ThrowIfCancellationRequested();
                if (cachedImage is not null) return withAvatar;

                ensureCurrent();
                lock (_targetGate) {
                    if (_searchAvatarCacheVersion != cacheVersion) return row;
                    if (_searchAvatars.Count == SearchAvatarCacheCapacity && !_searchAvatars.ContainsKey(key))
                        _searchAvatars.Remove(_searchAvatars.MinBy(entry => entry.Value.CachedAt).Key);
                    _searchAvatars[key] = (data, DateTimeOffset.UtcNow);
                }
                return withAvatar;
            } catch (Exception) {
                token.ThrowIfCancellationRequested();
                // An unavailable image (including an individual download timeout) does not fail the search.
                return row;
            } finally {
                downloads.Release();
            }
        }
    }

    private sealed record ListedFriends(string Owner, DateTimeOffset ReadAt, FriendView[] Rows);
    private ListedFriends? _listedFriends;
    // The list is refreshed while open, so what it last showed goes stale quickly once a search replaces it.
    private static readonly TimeSpan ListedSharedAge = TimeSpan.FromMinutes(2);

    /// <summary>
    /// Friends this search also applies to, from what the list already shows: no extra request, and a Handle the
    /// friend keeps hidden is blank here too. A friend the search itself returned counts whatever matched them.
    /// </summary>
    private FriendView[] MatchListedFriends(FriendsView directory, FriendView[] results, string query, string owner)
    {
        ListedFriends? listed;
        lock (_targetGate) listed = _listedFriends;
        var shown = listed is not null && listed.Owner == owner
            ? listed.Rows.ToDictionary(row => row.AccountId, StringComparer.Ordinal)
            : new Dictionary<string, FriendView>(StringComparer.Ordinal);
        var currentShared = listed is not null && DateTimeOffset.UtcNow - listed.ReadAt < ListedSharedAge;
        var found = results.Select(row => row.AccountId).ToHashSet(StringComparer.Ordinal);
        return directory.Friends.Select(row => shown.TryGetValue(row.AccountId, out var known)
                ? row with { Callsign = known.Callsign, GameId = known.GameId, Shared = currentShared ? known.Shared : null }
                // The Relay copy of an SCM identity is never displayed.
                : IsScmBusinessId(row.AccountId) ? null : row)
            .OfType<FriendView>()
            .Where(row => found.Contains(row.AccountId) || Contains(row.Callsign, query) || Contains(row.GameId, query))
            .ToArray();
    }

    private static bool Contains(string value, string query) => value.Contains(query, StringComparison.OrdinalIgnoreCase);
    private static bool SamePerson(FriendView friend, FriendView result)
    {
        static bool Same(string left, string right) => left.Length != 0 && left.Equals(right, StringComparison.OrdinalIgnoreCase);
        return Same(friend.GameId, result.GameId) || Same(friend.Callsign, result.Callsign) ||
            Same(friend.GameId, result.Callsign) || Same(friend.Callsign, result.GameId);
    }

    /// <summary>
    /// Relay's answer for these search results, or null when it has none: relays before this route answer 404, and
    /// any failure keeps the plain search result, where Relay still rejects what it cannot deliver.
    /// </summary>
    internal async Task<IReadOnlyDictionary<string, ScmRelationship>?> ReadScmRelationshipsAsync(
        string bearer, string[] ids, CancellationToken token)
    {
        if (ids.Length == 0) return null;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(5));
        using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(_origin, "/api/friends/relationships"));
        request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", bearer);
        request.Content = System.Net.Http.Json.JsonContent.Create(new { schemaVersion = 1, ids });
        try {
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            return response.IsSuccessStatusCode ? ParseScmRelationships(await CommandBody(response, deadline.Token), ids) : null;
        } catch (Exception error) when (!token.IsCancellationRequested && error is HttpRequestException or IOException or
            OperationCanceledException or JsonException or InvalidOperationException or Account.AccountBridgeHostException) {
            return null;
        }
    }

    internal sealed record ScmRelationship(string Relationship, bool Addable, bool Blockable);

    internal static IReadOnlyDictionary<string, ScmRelationship>? ParseScmRelationships(byte[] bytes, string[] ids)
    {
        try {
            using var document = JsonDocument.Parse(bytes);
            var root = document.RootElement;
            RejectDuplicates(root);
            if (root.EnumerateObject().Count() != 2 || root.GetProperty("schemaVersion").GetInt32() != 1) return null;
            var rows = new Dictionary<string, ScmRelationship>(StringComparer.Ordinal);
            foreach (var row in root.GetProperty("rows").EnumerateArray()) {
                var relationship = row.GetProperty("relationship").GetString();
                if (row.EnumerateObject().Count() != 4 || row.GetProperty("id").GetString() is not { } id || !ids.Contains(id, StringComparer.Ordinal) ||
                    relationship is not ("none" or "friend" or "incoming" or "outgoing" or "blocked") ||
                    !rows.TryAdd(id, new(relationship, row.GetProperty("addable").GetBoolean(), row.GetProperty("blockable").GetBoolean()))) return null;
            }
            return rows.Count == ids.Length ? rows : null;
        } catch (Exception error) when (error is JsonException or InvalidOperationException or KeyNotFoundException or FormatException or Account.AccountBridgeHostException) {
            return null;
        }
    }

    internal async Task<FriendsView> ReadScmDirectoryAsync(string bearer,
        Func<string, CancellationToken, Task<FriendView>> identity, CancellationToken token, string scope, bool observe, Action ensureCurrent)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
        deadline.CancelAfter(TimeSpan.FromSeconds(12));
        var started = System.Diagnostics.Stopwatch.GetTimestamp();
        var friendCount = 0;
        var probePhase = FriendsProbePhase.DirectoryInitial;
        try {
            var initial = await ReadAsync(bearer, null, deadline.Token, scope, observe, sharing: true, issueTargets: false);
            RequireValidScmDirectoryIds(initial);
            var projected = new System.Collections.Concurrent.ConcurrentDictionary<string, FriendView>(StringComparer.Ordinal);
            probePhase = FriendsProbePhase.ScmIdentity;
            friendCount = initial.Friends.Length;
            // A separate identity budget leaves time for the relationship recheck.
            using var identities = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token);
            identities.CancelAfter(TimeSpan.FromSeconds(6));
            try
            {
                await Parallel.ForEachAsync(initial.Friends, new ParallelOptions { MaxDegreeOfParallelism = 4, CancellationToken = identities.Token },
                    async (row, cancellation) => {
                        if (!IsScmBusinessId(row.AccountId)) return;
                        try
                        {
                            var current = await identity(row.AccountId, cancellation);
                            if (current.AccountId != row.AccountId) throw Invalid();
                            projected[row.AccountId] = current;
                        }
                        catch (Exception error) when (!cancellation.IsCancellationRequested &&
                            (error is Account.AccountBridgeHostException
                                { Code: "friends.forbidden" or "friends.data_invalid" or "friends.read_unavailable" or "friends.read_transient" } ||
                             error is HttpRequestException or IOException))
                        {
                            FriendsReadProbeDiagnostics.RecordResult(FriendsProbePhase.ScmIdentity,
                                System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount, error);
                        }
                    });
            }
            catch (OperationCanceledException) when (!deadline.IsCancellationRequested && identities.IsCancellationRequested)
            {
                // Unverified rows are projected without identity-linked data below.
                FriendsReadProbeDiagnostics.RecordResult(probePhase,
                    System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount,
                    new Account.AccountBridgeHostException("friends.read_transient", true));
            }
            // A newly blocked or removed friend must not be restored from the pre-await list.
            probePhase = FriendsProbePhase.RelationshipRecheck;
            var latest = initial.Friends.Length == 0 ? initial :
                await ReadAsync(bearer, null, deadline.Token, scope, observe, sharing: true, issueTargets: false);
            probePhase = FriendsProbePhase.DirectoryProjection;
            RequireValidScmDirectoryIds(latest);
            FriendView[] Hidden(FriendView[] rows) => rows.Select(row => row with { GameId = "" }).ToArray();
            latest = latest with {
                // When both sides hide this friend's game ID, keep the Relay's label ("成员"
                // or an independent callsign): Hong Kong's name can be the hidden Handle.
                Friends = latest.Friends.Select(row => projected.TryGetValue(row.AccountId, out var scmIdentity)
                    ? string.IsNullOrEmpty(row.GameId) && string.IsNullOrEmpty(scmIdentity.GameId)
                        ? row with { GameId = "" }
                        : row with { Callsign = scmIdentity.Callsign, GameId = scmIdentity.GameId }
                    : row.AccountId.StartsWith("scm-", StringComparison.OrdinalIgnoreCase)
                        ? new FriendView("—", "", "friend", null, row.UpdatedAt)
                            { AccountId = row.AccountId, IdentityUnavailable = true }
                        : row).ToArray(),
                Incoming = Hidden(latest.Incoming), Outgoing = Hidden(latest.Outgoing), Blocked = Hidden(latest.Blocked), Results = []
            };
            token.ThrowIfCancellationRequested(); ensureCurrent();
            FriendsReadProbeDiagnostics.RecordResult(probePhase,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount);
            lock (_targetGate) _listedFriends = new(Owner(bearer, scope), DateTimeOffset.UtcNow, latest.Friends.Where(row => !row.IdentityUnavailable).ToArray());
            return IssueTargets(latest, bearer, scope);
        } catch (Exception error) when (probePhase == FriendsProbePhase.RelationshipRecheck && !token.IsCancellationRequested &&
            (error is not Account.AccountBridgeHostException ||
                error is Account.AccountBridgeHostException { Code: "friends.read_transient", Retryable: true })) {
            // The pre-await directory may now contain a removed or blocked friend.
            // A retry is safe, but retaining that unconfirmed cached display is not.
            // Preserve classified rejections; they already prohibit cache retention.
            var failure = new Account.AccountBridgeHostException("friends.read_unavailable", true,
                httpStatus: (error as Account.AccountBridgeHostException)?.HttpStatus);
            FriendsReadProbeDiagnostics.RecordResult(probePhase,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount, failure);
            throw failure;
        } catch (OperationCanceledException error) when (!token.IsCancellationRequested) {
            FriendsReadProbeDiagnostics.RecordResult(probePhase,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount, error);
            throw FriendsReadFailures.FromTransport(error, token);
        } catch (Exception error) {
            FriendsReadProbeDiagnostics.RecordResult(probePhase,
                System.Diagnostics.Stopwatch.GetElapsedTime(started), friendCount, error);
            throw;
        }
    }
}

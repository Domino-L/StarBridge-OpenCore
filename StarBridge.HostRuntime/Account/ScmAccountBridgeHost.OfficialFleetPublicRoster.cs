using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using StarBridge.NativeBridge;
using StarBridge.HostRuntime.OfficialFleet;
using Roster = StarBridge.HostRuntime.OfficialFleet.OfficialFleetPublicRosterDecoder;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    // Internal source-fact reader only. No Dispatcher registration, identity joins or Bridge row references.
    internal async Task<Roster.Response> ReadOfficialFleetPublicRosterAsync(
        BridgeAccountContext context, JsonElement payload, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        Roster.Query query = ParsePublicRosterQuery(payload); // Reject malformed input before bootstrap or public IO.
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        long started = Stopwatch.GetTimestamp();
        budget.CancelAfter(TimeSpan.FromSeconds(12));
        long generation = Generation;
        FleetPublicSource? descriptor = Volatile.Read(ref _fleetPublicSource);
        void Owner()
        {
            RequireFleetReadOwner(context, generation);
            if (descriptor != Volatile.Read(ref _fleetPublicSource)) throw OfficialFleetReadModel.Invalid();
        }
        void Current()
        {
            token.ThrowIfCancellationRequested();
            budget.Token.ThrowIfCancellationRequested();
            if (Stopwatch.GetElapsedTime(started) >= TimeSpan.FromSeconds(12))
                throw new OperationCanceledException(budget.Token);
            Owner();
        }
        try {
            Current();
            var session = RequireSession(context);
            var bootstrap = await _oauth.LoadBootstrapAsync(session, budget.Token).ConfigureAwait(false);
            Roster.Request request;
            lock (_realtimeGate) {
                Current();
                RequireSameSession(session, bootstrap.ActiveSession);
                var fleet = ProjectOfficialFleet(bootstrap.Snapshot, DateTimeOffset.UtcNow).Fleet;
                if (fleet is null) {
                    _session = bootstrap.ActiveSession;
                    Volatile.Write(ref _fleetPublicSource, null); // Retire other in-flight pages after observed departure.
                    throw OfficialFleetReadModel.Invalid();
                }
                // ProjectOfficialFleet's legacy trimming must not silently repair the new strict source contract.
                var raw = bootstrap.Snapshot.PrimaryFleet ?? bootstrap.Snapshot.Fleets.SingleOrDefault();
                if (raw is null || raw.Sid != fleet.Sid) throw OfficialFleetReadModel.Invalid();
                request = Roster.Bind(query with { SourceRef = fleet.SourceRef }, raw.Sid);
                _session = bootstrap.ActiveSession;
                descriptor = new(context, generation, fleet.SourceRef, raw.Sid);
                Volatile.Write(ref _fleetPublicSource, descriptor);
                if (fleet.SourceRef != query.SourceRef) throw OfficialFleetReadModel.Invalid();
                Current();
            }
            using var data = await _oauth.ReadPublicOrganizationAsync(PublicRosterUrl(request), budget.Token)
                .ConfigureAwait(false);
            Current();
            Roster.Response response = Roster.Decode(data.RootElement, request);
            Current();
            return response;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (AccountBridgeHostException) { throw; }
        catch (Auth.ScmApiAuthenticationException) {
            token.ThrowIfCancellationRequested(); Owner();
            throw new AccountBridgeHostException(AccountBridgeStableErrors.ReauthorizationRequired);
        }
        catch (Exception error) when (error is HttpRequestException or IOException or InvalidOperationException or
            JsonException or InvalidDataException or KeyNotFoundException or FormatException or
            OperationCanceledException or OverflowException or TimeoutException or ArgumentException) {
            token.ThrowIfCancellationRequested(); Owner();
            throw OfficialFleetReadFailures.FromException(error, token);
        }
    }

    private static string PublicRosterUrl(Roster.Request request)
    {
        string url = "roster/page?sid=" + Uri.EscapeDataString(request.Sid)
            + "&query=" + Uri.EscapeDataString(request.Search)
            + "&page=" + request.PageNumber.ToString(CultureInfo.InvariantCulture)
            + "&pageSize=" + request.PageSize.ToString(CultureInfo.InvariantCulture);
        if (request.SnapshotPin is { } pin)
            url += "&generation=" + Uri.EscapeDataString(pin.Generation) + "&revision=" + Uri.EscapeDataString(pin.Revision);
        return url;
    }

    private sealed record CommunityRosterCache(string SourceRef, CommunityRosterPages Pages, DateTimeOffset Expires);
    private readonly SemaphoreSlim _communityRosterRead = new(1, 1);
    private readonly Dictionary<(BridgeAccountContext Owner, long Generation, string Sid), CommunityRosterCache> _communityRosterCache = [];
    private DateTimeOffset _communityRosterNextRead;

    // A validated community reference provides the SID. The SCM public profile
    // verifies that SID independently of the user's bound official-fleet source.
    private async Task<IReadOnlyDictionary<string, string>?> ReadCommunityRosterHandleCasesAsync(
        BridgeAccountContext context, long generation, string code, CancellationToken token)
    {
        string sid = code.ToUpperInvariant();
        if (sid.Length is < 2 or > 32 || sid.Any(c => !char.IsAsciiLetterOrDigit(c) && c != '-'))
            return null;
        if (!await _communityRosterRead.WaitAsync(0, token)) return null;
        var key = (context, generation, sid);
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
        budget.CancelAfter(TimeSpan.FromSeconds(2));
        try
        {
            RequireFleetReadOwner(context, generation);
            var now = DateTimeOffset.UtcNow;
            foreach (var old in _communityRosterCache.Where(entry =>
                entry.Key.Generation != generation || entry.Value.Expires <= now).ToArray())
                _communityRosterCache.Remove(old.Key);
            _communityRosterCache.TryGetValue(key, out var cached);
            if (cached?.Pages.Complete == true || now < _communityRosterNextRead)
                return cached?.Pages.Cases;
            _communityRosterNextRead = now.AddSeconds(2);
            if (cached is null)
            {
                using var profile = await _oauth.ReadPublicOrganizationAsync(
                    "get?sid=" + Uri.EscapeDataString(sid), budget.Token).ConfigureAwait(false);
                var sourceRef = OfficialFleetConnectedContract.SourceRef(
                    OfficialFleetPublicId.Read(profile.RootElement.GetProperty("id")));
                _ = OfficialFleetReadModel.Profile(profile.RootElement, sourceRef, sid);
                RequireFleetReadOwner(context, generation);
                if (_communityRosterCache.Count >= 8)
                    _communityRosterCache.Remove(_communityRosterCache.MinBy(entry => entry.Value.Expires).Key);
                _communityRosterCache[key] = cached = new(sourceRef, new(), now.AddMinutes(2));
            }
            for (var i = 0; i < 4 && !cached.Pages.Complete; i++)
            {
                var request = Roster.Bind(new(cached.SourceRef, "", cached.Pages.Next, 100, cached.Pages.Pin), sid);
                using var data = await _oauth.ReadPublicOrganizationAsync(PublicRosterUrl(request), budget.Token)
                    .ConfigureAwait(false);
                RequireFleetReadOwner(context, generation);
                if (!cached.Pages.Add(Roster.Decode(data.RootElement, request).Page))
                {
                    _communityRosterCache.Remove(key);
                    return null;
                }
            }
            return cached.Pages.Cases;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { throw; }
        catch (Exception error) when (error is AccountBridgeHostException or HttpRequestException or IOException or
            JsonException or InvalidOperationException or OperationCanceledException or ArgumentException or TimeoutException or
            KeyNotFoundException or FormatException or OverflowException)
        {
            if (error is OperationCanceledException && generation == Generation &&
                _communityRosterCache.TryGetValue(key, out var partial)) return partial.Pages.Cases;
            _communityRosterCache.Remove(key);
            return null;
        }
        finally { _communityRosterRead.Release(); }
    }

    internal sealed class CommunityRosterPages
    {
        private readonly Dictionary<string, string> _cases = new(StringComparer.OrdinalIgnoreCase);
        private readonly HashSet<string> _ambiguous = new(StringComparer.OrdinalIgnoreCase);
        internal int Next { get; private set; } = 1;
        internal Roster.Pin? Pin { get; private set; }
        internal bool Complete { get; private set; }
        internal IReadOnlyDictionary<string, string> Cases =>
            new Dictionary<string, string>(_cases, StringComparer.OrdinalIgnoreCase);

        internal bool Add(Roster.Page? page)
        {
            if (page is null || page.Snapshot.Freshness != Roster.Freshness.Fresh ||
                page.Query.PageNumber != Next || (Pin is not null && Pin != page.Snapshot.Pin)) return false;
            Pin = page.Snapshot.Pin;
            foreach (var row in page.Members.Where(row => row.Visibility == Roster.Visibility.Visible &&
                         !string.IsNullOrEmpty(row.Handle)))
            {
                var handle = row.Handle!;
                if (_ambiguous.Contains(handle)) continue;
                if (_cases.TryGetValue(handle, out var original) && original != handle)
                {
                    _cases.Remove(handle);
                    _ambiguous.Add(handle);
                }
                else _cases.TryAdd(handle, handle);
            }
            Complete = Next++ >= page.TotalPages;
            return true;
        }
    }

    internal static IReadOnlyDictionary<string, string> CommunityRosterHandleCases(IEnumerable<Roster.Row> rows) =>
        rows.Where(row => row.Visibility == Roster.Visibility.Visible && !string.IsNullOrEmpty(row.Handle))
            .GroupBy(row => row.Handle!, StringComparer.OrdinalIgnoreCase)
            .Where(group => group.Select(row => row.Handle).Distinct(StringComparer.Ordinal).Count() == 1)
            .ToDictionary(group => group.Key, group => group.Key, StringComparer.OrdinalIgnoreCase);

    private static Roster.Query ParsePublicRosterQuery(JsonElement payload)
    {
        try {
            if (payload.ValueKind != JsonValueKind.Object) throw OfficialFleetReadModel.Invalid();
            var names = new HashSet<string>(StringComparer.Ordinal);
            string[] required = ["schemaVersion", "sourceRef", "search", "filter", "pageNumber", "pageSize"];
            foreach (JsonProperty field in payload.EnumerateObject())
                if (!names.Add(field.Name) || !required.Contains(field.Name, StringComparer.Ordinal)
                    && field.Name is not ("generation" or "revision")) throw OfficialFleetReadModel.Invalid();
            if (required.Any(name => !names.Contains(name)) || payload.GetProperty("schemaVersion").GetInt32() != 1
                || payload.GetProperty("filter").GetString() != "all") throw OfficialFleetReadModel.Invalid();
            string? generation = OptionalRosterPin(payload, "generation"), revision = OptionalRosterPin(payload, "revision");
            if ((generation is null) != (revision is null)) throw OfficialFleetReadModel.Invalid();
            return Roster.ValidateQuery(new(payload.GetProperty("sourceRef").GetString()!,
                payload.GetProperty("search").GetString()!, payload.GetProperty("pageNumber").GetInt32(),
                payload.GetProperty("pageSize").GetInt32(), generation is null ? null : new(generation, revision!)));
        }
        catch (Exception error) when (error is InvalidOperationException or KeyNotFoundException or FormatException or OverflowException) {
            throw OfficialFleetReadModel.Invalid();
        }
    }

    private static string? OptionalRosterPin(JsonElement payload, string name) =>
        !payload.TryGetProperty(name, out var value) || value.ValueKind == JsonValueKind.Null ? null : value.GetString();
}

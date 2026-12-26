using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime.Updates;

namespace StarBridge.HostRuntime;

/// <summary>
/// The agreed answer of a relay route group that moved to the new version, shaped like the
/// retired fleet broadcasts: 410 with "status", "code" and "error". Change the agreement here
/// only. Status and code must both match; "error" is for older clients and is never read.
/// </summary>
internal static class RelayMigrationReply
{
    internal const HttpStatusCode Status = HttpStatusCode.Gone;
    internal const string Property = "code";
    internal const string Communities = "communities.retired";
    internal const string OfficialFleet = "officialFleet.retired";
    private const int BodyLimit = 4096;
    private static readonly TimeSpan BodyTimeout = TimeSpan.FromSeconds(5);

    /// <summary>
    /// Null for every other answer, which stays readable by the caller. A body over the limit is
    /// never the agreed one; the caller keeps the bounded part (no caller parses a larger 410).
    /// </summary>
    internal static async Task<RelayFeature?> ReadAsync(HttpResponseMessage response, CancellationToken callerToken,
        TimeSpan? bodyTimeout = null)
    {
        if (response.StatusCode != Status || response.Content.Headers.ContentLength is > BodyLimit) return null;
        using var buffer = new MemoryStream();
        using var reading = CancellationTokenSource.CreateLinkedTokenSource(callerToken);
        reading.CancelAfter(bodyTimeout ?? BodyTimeout);
        var original = response.Content;
        var complete = false;
        try
        {
            await using var stream = await original.ReadAsStreamAsync(reading.Token).ConfigureAwait(false);
            var chunk = new byte[1024];
            int count;
            while ((count = await stream.ReadAsync(
                chunk.AsMemory(0, (int)Math.Min(chunk.Length, BodyLimit + 1 - buffer.Length)), reading.Token).ConfigureAwait(false)) > 0)
                buffer.Write(chunk, 0, count);
            complete = buffer.Length <= BodyLimit;
        }
        catch (Exception error) when (error is IOException or HttpRequestException ||
            error is OperationCanceledException && !callerToken.IsCancellationRequested) { }
        var body = buffer.ToArray();
        var restored = new ByteArrayContent(body);
        foreach (var header in original.Headers)
            if (!header.Key.Equals("Content-Length", StringComparison.OrdinalIgnoreCase))
                restored.Headers.TryAddWithoutValidation(header.Key, header.Value);
        response.Content = restored;
        original.Dispose();
        if (!complete) return null;
        try
        {
            using var document = JsonDocument.Parse(body);
            if (document.RootElement.ValueKind != JsonValueKind.Object ||
                !document.RootElement.TryGetProperty(Property, out var code) ||
                code.ValueKind != JsonValueKind.String) return null;
            return code.ValueEquals(Communities) ? RelayFeature.Organizations
                : code.ValueEquals(OfficialFleet) ? RelayFeature.OfficialFleet : null;
        }
        catch (JsonException) { return null; }
    }
}

// Seen on this run only: never stored, never mixed with the signed service modes.
internal sealed partial class RelayServicePolicy
{
    private readonly object _migrationGate = new();
    // The value says whether requests may ask the server again until it answers.
    private readonly Dictionary<RelayFeature, bool> _migrated = [];
    // One round per service: it ends with an agreed answer, a return, another try or another account.
    private long _organizationsRound, _officialFleetRound;

    /// Raised outside the gate; readers take <see cref="MigratedServices"/> themselves.
    internal event Action? MigrationChanged;

    internal bool Migrated(RelayFeature feature) { lock (_migrationGate) return _migrated.ContainsKey(feature); }

    /// Null when nothing moved, so the ordinary snapshot carries no extra field.
    internal string[]? MigratedServices
    {
        get
        {
            lock (_migrationGate)
                return _migrated.Count == 0 ? null : _migrated.Keys.Order()
                    .Select(feature => JsonNamingPolicy.CamelCase.ConvertName(feature.ToString())).ToArray();
        }
    }

    /// A user asked again: requests go out until the server settles it. The agreed answer closes the
    /// group again, a success reopens it; an outage or expired sign-in settles nothing, so another
    /// request of the group cannot use up the page's own retry.
    internal void AllowMigratedRetry()
    {
        lock (_migrationGate)
        {
            foreach (var feature in _migrated.Keys.ToArray()) { _migrated[feature] = true; NextRound(feature); }
        }
    }

    /// Another account starts with its own first read.
    internal void ForgetMigrated()
    {
        lock (_migrationGate)
        {
            NextRound(RelayFeature.Organizations);
            NextRound(RelayFeature.OfficialFleet);
            if (_migrated.Count == 0) return;
            _migrated.Clear();
        }
        MigrationChanged?.Invoke();
    }

    private void NextRound(RelayFeature feature) =>
        _ = feature == RelayFeature.OfficialFleet ? ++_officialFleetRound : ++_organizationsRound;

    private static bool Under(string path, string root) =>
        path == root || path.StartsWith(root + "/", StringComparison.Ordinal);

    /// The routes that stop as a whole with their first agreed answer. The retired broadcasts
    /// keep their own 410; rooms share the signed organization switch but not this one.
    private static RelayFeature? MigrationGroup(string path) =>
        Under(path, "/api/official-fleets") ? RelayFeature.OfficialFleet
        : Under(path, "/api/fleets") && !Under(path, "/api/fleets/broadcasts") ||
            Under(path, "/api/organizations/activities/community-permissions") ||
            Under(path, "/api/privacy/community-scopes") || Under(path, "/api/privacy/community-members")
            ? RelayFeature.Organizations : null;

    /// Communities and the main fleet use these addresses together, and the hangar import reads
    /// one of them: the code of the answer says who moved, and the address itself stays open.
    private static bool MigrationShared(string path) =>
        Under(path, "/api/organizations/activities") || Under(path, "/api/profile/me/hangar-snapshot");

    /// A moved service keeps answering these two with "no organization", because older clients read
    /// them before they publish to rooms and friends. That success says nothing about a return.
    private static bool AnswersAfterMoving(string path) =>
        path is "/api/fleets/membership" or "/api/privacy/community-scopes";

    /// What a request knew when it left. An answer that arrives after the account changed, the
    /// service answered for itself or the user asked again is about the past and changes nothing.
    /// The services do not disturb each other; a shared address learns from its answer whose round counts.
    private readonly record struct MigrationTicket(long Organizations, long OfficialFleet, bool Retry)
    {
        internal long Round(RelayFeature feature) => feature == RelayFeature.OfficialFleet ? OfficialFleet : Organizations;
    }

    private bool InRound(MigrationTicket ticket, RelayFeature feature) => ticket.Round(feature) ==
        (feature == RelayFeature.OfficialFleet ? _officialFleetRound : _organizationsRound);

    private MigrationTicket EnterMigrated(string path)
    {
        var group = MigrationGroup(path);
        lock (_migrationGate)
        {
            var retry = false;
            if (group is { } asked && _migrated.TryGetValue(asked, out retry) && !retry)
                throw new Account.AccountBridgeHostException("service.retired");
            return new(_organizationsRound, _officialFleetRound, retry);
        }
    }

    private async Task<bool> ObserveMigrationAsync(string path, MigrationTicket ticket, HttpResponseMessage response, CancellationToken token)
    {
        var group = MigrationGroup(path);
        if (group is null && !MigrationShared(path)) return false;
        if (await RelayMigrationReply.ReadAsync(response, token).ConfigureAwait(false) is { } moved)
        {
            // The code of the other group on a dedicated route is not the agreed answer.
            if (group is { } own && own != moved) return false;
            var added = false;
            lock (_migrationGate)
            {
                if (InRound(ticket, moved))
                {
                    // Settled for this round, whichever address said it: a slower success no longer counts.
                    added = !_migrated.ContainsKey(moved);
                    _migrated[moved] = false;
                    NextRound(moved);
                }
            }
            if (added) MigrationChanged?.Invoke();
            return true;
        }
        if (!ticket.Retry || group is not { } asked || !response.IsSuccessStatusCode || AnswersAfterMoving(path)) return false;
        bool reopened;
        lock (_migrationGate)
        {
            reopened = InRound(ticket, asked) && _migrated.Remove(asked);
            if (reopened) NextRound(asked);
        }
        if (reopened) MigrationChanged?.Invoke();
        return false;
    }
}

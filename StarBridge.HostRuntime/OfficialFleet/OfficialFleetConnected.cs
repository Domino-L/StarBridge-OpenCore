using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using StarBridge.Core.Presence;
using StarBridge.HostRuntime.Presence;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

// r54 connected members, HK native (contracts/official-fleet/connected-members-v1.json).
// The wire has no "invisible" value: a member who must not be seen is withdrawn.
internal static class OfficialFleetConnectedContract
{
    internal const string Capability = "officialFleet.connectedMembers";
    internal const int SchemaVersion = 1;
    internal const int MaximumWaitSeconds = 25;
    internal static readonly TimeSpan ReportInterval = TimeSpan.FromSeconds(60);
    internal static readonly string[] WirePresence = ["online", "inGame", "away"];
    internal static bool IsSourceRef(string? value) =>
        value is not null && Regex.IsMatch(value, @"^officialFleet:[1-9][0-9]{0,18}\z") && long.TryParse(value.AsSpan(14), out _);
    internal static string SourceRef(long organizationId) => "officialFleet:" + organizationId.ToString(CultureInfo.InvariantCulture);
    // rev2: the saved choice's membership epoch, sent as the exact string (never parsed or ordered).
    internal static bool IsMembershipEpoch(string? value) =>
        value is not null && Regex.IsMatch(value, @"^scm-observed-membership-row-v1:[1-9][0-9]{0,18}\z");
}

internal sealed record OfficialFleetConnectedReport(string SourceRef, string MembershipEpoch, string Presence, IReadOnlyList<string> Fields,
    int? MaximumRankValue, string? Server, string? Ship, string? Location)
{
    // Same facts and the same gating as the relay lane payload
    // (PrivacyPublicationPayload.Build): server/ship/location only while the
    // game is observed, only when the user ticked the field.
    internal static OfficialFleetConnectedReport Create(string sourceRef, string? membershipEpoch, PlayerSharedStateFields choice,
        int? maximumRankValue, bool playing, bool away, GameLogSessionSnapshot game, bool hideLowConfidenceLocation)
    {
        if (!OfficialFleetConnectedContract.IsSourceRef(sourceRef) || !OfficialFleetConnectedContract.IsMembershipEpoch(membershipEpoch) ||
            !choice.HasFlag(PlayerSharedStateFields.Presence) ||
            maximumRankValue is not (null or >= 1 and <= 127))
            throw new ArgumentException("Invalid connected report.");
        bool Has(PlayerSharedStateFields field) => choice.HasFlag(field);
        var fields = new List<string> { "presence" };
        if (Has(PlayerSharedStateFields.Server)) fields.Add("server");
        if (Has(PlayerSharedStateFields.Ship)) fields.Add("ship");
        // The contract lets location travel only together with server.
        if (Has(PlayerSharedStateFields.Location) && Has(PlayerSharedStateFields.Server)) fields.Add("location");
        var connected = playing && game.Server.State == "connected";
        var server = connected && fields.Contains("server") ? Bounded(game.Server.Shard, 64) : null;
        var ship = playing && fields.Contains("ship") && game.Ship.State == "confirmed" ? Bounded(game.Ship.EnglishName, 128) : null;
        var confidence = game.Location.State switch { "confirmed" => "High", "likely" => "Medium", "possible" => "Low", _ => "None" };
        var locationAvailable = connected && fields.Contains("location") && server is not null && game.Location.CanSynchronize &&
            confidence != "None" && !string.IsNullOrWhiteSpace(game.Location.EnglishName);
        var hidden = locationAvailable && hideLowConfidenceLocation && confidence is "Medium" or "Low";
        var location = locationAvailable && !hidden ? Bounded(game.Location.EnglishName, 128) : null;
        var presence = playing ? "inGame" : away ? "away" : "online";
        return new(sourceRef, membershipEpoch!, presence, fields.ToArray(), maximumRankValue, server, ship, location);
    }

    private static string? Bounded(string? value, int limit) =>
        string.IsNullOrWhiteSpace(value) || value.Length > limit || value.Any(char.IsControl) ? null : value;

    // Exactly the keys of report.sampleRequest, in its order; unlisted or unknown
    // values are null. seq (rev3) is taken right before each send and never
    // replayed; without it (change detection) the key is left out.
    internal JsonObject ToWire(long? seq = null)
    {
        var wire = new JsonObject
        {
            ["schemaVersion"] = OfficialFleetConnectedContract.SchemaVersion,
            ["sourceRef"] = SourceRef,
            ["membershipEpoch"] = MembershipEpoch,
        };
        if (seq is { } value) wire["seq"] = value;
        wire["presence"] = Presence;
        wire["fields"] = new JsonArray(Fields.Select(field => (JsonNode?)JsonValue.Create(field)).ToArray());
        wire["maximumRankValue"] = MaximumRankValue;
        wire["server"] = Server;
        wire["ship"] = Ship;
        wire["location"] = Location;
        return wire;
    }

    // Value identity for "visible change" detection (seq excluded).
    internal string Key => ToWire().ToJsonString();
}

// ChoiceRef names the saved main fleet choice (its operation id): a 403 stops
// reporting until a different choice is saved.
internal sealed record OfficialFleetConnectedIntent(BridgeAccountContext Owner, long Generation, OfficialFleetConnectedReport Report,
    string? ChoiceRef = null);
internal readonly record struct OfficialFleetConnectedTarget(BridgeAccountContext Owner, long Generation);

// NotSent: the pre-send check refused, so nothing left the client.
// Superseded: 409 OFFICIAL_FLEET_CONNECTED_SUPERSEDED (rev3), nothing to do and never retried.
internal enum OfficialFleetConnectedStatus { Accepted, Refused, Unsupported, RetryLater, Failed, NotSent, Superseded }

internal sealed record OfficialFleetConnectedResult(OfficialFleetConnectedStatus Status, int HttpStatus = 0,
    TimeSpan? RetryAfter = null, int NextReportSeconds = 60, long Version = 0, OfficialFleetConnectedList? List = null)
{
    internal static OfficialFleetConnectedResult? FromStatus(int status, TimeSpan? retryAfter) => status switch
    {
        400 or 403 => new(OfficialFleetConnectedStatus.Refused, status),
        404 => new(OfficialFleetConnectedStatus.Unsupported, status),
        409 => new(OfficialFleetConnectedStatus.Superseded, status),
        429 or 503 => new(OfficialFleetConnectedStatus.RetryLater, status, retryAfter),
        >= 200 and <= 299 => null,
        _ => new(OfficialFleetConnectedStatus.Failed, status),
    };
}

// MemberId is the SCM user id: Host-internal only, never sent to Flutter or written to logs.
internal sealed record OfficialFleetConnectedMember(long MemberId, string Presence, string? Server, string? Ship, string? Location);

internal sealed record OfficialFleetConnectedList(string SourceRef, long Version, IReadOnlyList<OfficialFleetConnectedMember> Members)
{
    internal static OfficialFleetConnectedList Parse(JsonElement root, string sourceRef)
    {
        if (root.ValueKind != JsonValueKind.Object ||
            root.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "sourceRef" or "version" or "observedAt" or "members")) ||
            root.GetProperty("schemaVersion").GetInt32() != OfficialFleetConnectedContract.SchemaVersion ||
            root.GetProperty("sourceRef").GetString() != sourceRef) throw Invalid();
        var version = root.GetProperty("version").GetInt64();
        var rows = root.GetProperty("members");
        if (version < 0 || rows.ValueKind != JsonValueKind.Array || rows.GetArrayLength() > 10000) throw Invalid();
        var members = new List<OfficialFleetConnectedMember>();
        var seen = new HashSet<long>();
        foreach (var row in rows.EnumerateArray())
        {
            if (row.ValueKind != JsonValueKind.Object ||
                row.EnumerateObject().Any(p => p.Name is not ("memberId" or "presence" or "server" or "ship" or "location")))
                throw Invalid();
            var raw = row.GetProperty("memberId").GetString();
            if (raw is null || !Regex.IsMatch(raw, @"^[1-9][0-9]{0,18}\z") || !long.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out var id) ||
                !seen.Add(id)) throw Invalid();
            var presence = row.GetProperty("presence").GetString();
            // A row is a connected member; anything else (including a stray
            // "invisible" or "offline") is a protocol error, never a status.
            if (presence is null || !OfficialFleetConnectedContract.WirePresence.Contains(presence, StringComparer.Ordinal)) throw Invalid();
            members.Add(new(id, presence, Text(row, "server", 64), Text(row, "ship", 128), Text(row, "location", 128)));
        }
        return new(sourceRef, version, members);
    }

    internal static long ParseActivity(JsonElement root, string sourceRef)
    {
        if (root.ValueKind != JsonValueKind.Object ||
            root.EnumerateObject().Any(p => p.Name is not ("schemaVersion" or "sourceRef" or "version")) ||
            root.GetProperty("schemaVersion").GetInt32() != OfficialFleetConnectedContract.SchemaVersion ||
            root.GetProperty("sourceRef").GetString() != sourceRef) throw Invalid();
        var version = root.GetProperty("version").GetInt64();
        return version >= 0 ? version : throw Invalid();
    }

    private static string? Text(JsonElement row, string name, int limit)
    {
        if (!row.TryGetProperty(name, out var value) || value.ValueKind == JsonValueKind.Null) return null;
        var text = value.GetString();
        return text is null || text.Length > limit || text.Any(char.IsControl) ? throw Invalid() : text;
    }

    internal static InvalidDataException Invalid() => new("Invalid connected members response.");
}

// Host-internal complete source: a fleet member who is not in Members is offline.
internal sealed record OfficialFleetConnectedSnapshot(BridgeAccountContext Owner, long Generation, string SourceRef,
    long Version, IReadOnlyList<OfficialFleetConnectedMember> Members);

internal interface IOfficialFleetConnectedTransport
{
    // admit() is called right before every actual send (also after an OAuth
    // refresh or 401 retry) and returns a fresh seq for that send, or null:
    // do not send, answer NotSent. A seq is never reused for another send.
    Task<OfficialFleetConnectedResult> ReportAsync(OfficialFleetConnectedTarget target, OfficialFleetConnectedReport report,
        Func<long?> admit, CancellationToken token);
    // DELETE ?seq= for that account only, with that account's own credentials.
    // A 401 may refresh and retry once with the same seq; otherwise no retry
    // (the tombstone and the 150 s lease are the backstop).
    Task WithdrawAsync(BridgeAccountContext owner, long seq, CancellationToken token);
    Task<OfficialFleetConnectedResult> WaitActivityAsync(OfficialFleetConnectedTarget target, string sourceRef, long after,
        int waitSeconds, CancellationToken token, Action<string> reopening);
    Task<OfficialFleetConnectedResult> ReadListAsync(OfficialFleetConnectedTarget target, string sourceRef, CancellationToken token);
}

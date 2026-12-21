using System.Text.Json;
using System.Text.Json.Nodes;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.OfficialFleet;

// Client projection only. The r54 transport/parser and its raw IDs stay unchanged.
internal static class OfficialFleetConnectedProjection
{
    internal static bool Matches(OfficialFleetConnectedSnapshot? snapshot, BridgeAccountContext owner,
        long generation, string source) => snapshot is not null && snapshot.Owner == owner &&
        snapshot.Generation == generation && snapshot.SourceRef == source;

    internal static JsonElement Unavailable(string source) => JsonSerializer.SerializeToElement(new
        { schemaVersion = 1, sourceRef = source, availability = "unavailable" });

    internal static JsonElement Build(OfficialFleetConnectedSnapshot snapshot,
        IReadOnlyDictionary<long, OfficialFleetMemberIdentityObservation> observations, Func<long, string> reference)
    {
        // Preserve the existing moderated-name projection, but never add an unlinked,
        // restricted, unavailable or profile-blocked identity to a connected list.
        var identities = observations.Values.Select(value => value.Identity)
            .Where(identity => identity.CanMatchRealtime).ToDictionary(identity => identity.MemberId);
        var connected = snapshot.Members.Where(row => identities.ContainsKey(row.MemberId)).ToArray();
        var data = JsonSerializer.SerializeToElement(new { total = connected.Length,
            list = connected.Select(row => new { userId = row.MemberId }).ToArray() });
        var page = JsonSerializer.SerializeToNode(OfficialFleetReadModel.Members(data, snapshot.SourceRef,
            1, Math.Max(1, connected.Length), "", reference, identities))!.AsObject();
        var live = connected.ToDictionary(row => reference(row.MemberId));
        foreach (var item in page["members"]!.AsArray())
        {
            var row = item!.AsObject();
            var state = live[row["memberRef"]!.GetValue<string>()];
            row["presence"] = state.Presence;
            row["server"] = Cell(state.Server, state.Presence);
            row["ship"] = Cell(state.Ship, state.Presence);
            row["location"] = Cell(state.Location, state.Presence);
        }
        return JsonSerializer.SerializeToElement(new { schemaVersion = 1, sourceRef = snapshot.SourceRef,
            availability = "available", version = snapshot.Version, onlineCount = connected.Length,
            inGameCount = connected.Count(row => row.Presence == "inGame"),
            awayCount = connected.Count(row => row.Presence == "away"), members = page["members"] });
    }

    private static JsonObject Cell(string? value, string presence) => presence != "inGame"
        ? new() { ["state"] = "notInGame" }
        : value is null ? new() { ["state"] = "notShared" }
        : new() { ["state"] = "value", ["value"] = value };
}

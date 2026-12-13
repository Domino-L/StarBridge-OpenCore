namespace StarBridge.HostRuntime.Communities;

internal sealed partial class CommunityClient
{
    private Dictionary<string, object> NativeActivityRead(string? history, string? communityId)
    {
        var body = new Dictionary<string, object> { ["schemaVersion"] = 1, ["includePrimaryFleet"] = true };
        if (communityId is not null)
        {
            body["communities"] = new[] { new { code = communityId } };
            return body;
        }
        if (history is null) return body;
        var queryStart = history.IndexOf('?');
        var fields = history[(queryStart + 1)..].Split('&').Select(part => part.Split('=', 2))
            .ToDictionary(part => part[0], part => Uri.UnescapeDataString(part[1]), StringComparer.Ordinal);
        if (fields["scopeType"] == "COMMUNITY") return NativeActivityRead(null, fields["scopeId"]);
        var cursor = new Dictionary<string, object>
        {
            ["scope"] = new { scopeType = fields["scopeType"], scopeId = fields["scopeId"] }
        };
        string name;
        switch (history[..queryStart])
        {
            case ActivityEventHistorySuffix:
                name = "eventHistory";
                if (fields.TryGetValue("startsAt", out var startsAt))
                {
                    cursor["startsAt"] = startsAt;
                    cursor["eventId"] = fields["eventId"];
                }
                break;
            case ActivityEventGoingSuffix:
                name = "eventGoingPage";
                cursor["eventId"] = fields["eventId"];
                cursor["afterAccountId"] = NativeGoingCursor(fields["scopeId"], fields["eventId"],
                    fields.GetValueOrDefault("afterAccountId"));
                break;
            default:
                name = "pollHistory";
                cursor["createdAt"] = fields["createdAt"];
                cursor["pollId"] = fields["pollId"];
                break;
        }
        body[name] = cursor;
        return body;
    }
}

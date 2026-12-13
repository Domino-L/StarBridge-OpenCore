using StarBridge.Core.Events;
using StarBridge.Core.Parsing;
using StarBridge.Core.Overlay;

namespace StarBridge.Core.Tests;

internal static class ContractCollaborationTests
{
    internal static void Run()
    {
        ContractOutcomeParserTests.Run();
        const string id = "10000000-0000-0000-0000-000000000001";
        const string stamp = "<2026-11-23T10:00:00.000Z> [Notice] ";
        var parser = new RegexLogEventParser();
        string Line(string kind) => stamp +
            $"<{kind}> Received {kind} push message for: mission_id {id} - player_id 41725";
        var left = parser.TryParse(Line("PlayerLeft"));
        Check(left?.Type == FleetEventType.ContractPlayerLeft && left.Contract ==
            new ContractLogEvidence(id, PlayerId: "41725") && left.SourceLine is null, "exact PlayerLeft evidence");
        Check(parser.TryParse(Line("PlayerLeft").Replace("41725", "remote")) is null, "requires numeric player ID");
        Check(parser.TryParse(Line("PlayerLeft").Replace(id, Guid.Empty.ToString())) is null, "requires mission GUID");
        Check(parser.TryParse(Line("PlayerLeft")[stamp.Length..]) is null, "requires timestamp");
        Check(parser.TryParse(Line("PlayerJoined"))?.Type == FleetEventType.ContractPlayerJoined, "join parsing stays intact");
        Check(SharedActivityEvent.Category(nameof(FleetEventType.ContractPlayerLeft)) == SharedActivityEventTypes.None,
            "raw local type is excluded from the shared event allowlist");

        var csv = OverlayDisplaySettings.Default.Serialize().Split(',');
        var old = OverlayEventNotificationTypes.MemberPresence | OverlayEventNotificationTypes.PrimaryServer;
        csv[34] = ((int)old).ToString(System.Globalization.CultureInfo.InvariantCulture);
        for (var version = 1; version <= 4; version++)
        {
            csv[49] = version.ToString(System.Globalization.CultureInfo.InvariantCulture);
            var expected = old;
            if (version < 4) expected |= OverlayEventNotificationTypes.Contracts;
            if (version < 3) expected |= OverlayEventNotificationTypes.LocalPlayReminder;
            if (version < 2) expected |= OverlayEventNotificationTypes.DeathAndRespawn;
            var parsed = OverlayDisplaySettings.Parse(string.Join(',', csv));
            Check(parsed.EventNotificationTypes == expected, $"preserve event bits for schema {version}");
            var disabled = parsed with { EventNotificationTypes = old };
            Check(OverlayDisplaySettings.Parse(disabled.Serialize()).EventNotificationTypes == old,
                "explicitly disabled contracts remain off");
        }
        Check(OverlayDisplaySettings.Default.EventNotificationTypes.HasFlag(OverlayEventNotificationTypes.Contracts),
            "default preset enables contracts");
    }

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }
}

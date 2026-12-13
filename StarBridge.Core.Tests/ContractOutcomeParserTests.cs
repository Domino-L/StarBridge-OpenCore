using StarBridge.Core.Events;
using StarBridge.Core.Overlay;
using StarBridge.Core.Parsing;

namespace StarBridge.Core.Tests;

internal static class ContractOutcomeParserTests
{
    internal static void Run()
    {
        const string stamp = "<2026-11-23T10:00:00.000Z> [Notice] ";
        const string hud = "<SHUDEvent_OnNotification> Added notification \"Contract Not Accepted: Contract Limit Exceeded\" [0] to queue.";
        var parser = new RegexLogEventParser();
        var limit = parser.TryParse(stamp + hud);
        Check(limit is { Type: FleetEventType.ContractLimitReached, Player: "LocalPlayer", Contract: null, SourceLine: null },
            "capacity queue insertion is local and carries no raw line");
        Check(parser.TryParse(hud) is null &&
              parser.TryParse(stamp + hud.Replace("Added notification", "Displaying notification")) is null &&
              parser.TryParse(stamp + hud.Replace("Limit Exceeded", "Already Accepted")) is null,
            "timestamp required and HUD playback or different failures ignored");
        Check(SharedActivityEvent.Category(nameof(FleetEventType.ContractLimitReached)) == SharedActivityEventTypes.None,
            "capacity is outside the shared allowlist");

        var defaults = OverlayDisplaySettings.Default;
        var expected = OverlayContractEventTypes.Teammates | OverlayContractEventTypes.Completed | OverlayContractEventTypes.Failed;
        Check(defaults.ContractEventTypes == expected, "only C1, C2/C3, C4 default on");
        var csv = (defaults with { ContractEventTypes = 0 }).Serialize().Split(',');
        Check(csv.Length == 99 && csv[49] == "5" && csv[97] == "0", "the v5 contract mask stays at index 97 before the atmosphere field");
        Check(OverlayDisplaySettings.Parse(string.Join(',', csv)).ContractEventTypes == 0, "explicit off survives v5");
        var first97 = string.Join(',', csv.Take(97));
        Check(OverlayDisplaySettings.Parse(first97).EventNotificationTypes == defaults.EventNotificationTypes,
            "the legacy prefix retains the original category flags");
        for (var version = 1; version <= 4; version++)
        {
            csv[49] = version.ToString(System.Globalization.CultureInfo.InvariantCulture);
            Check(OverlayDisplaySettings.Parse(string.Join(',', csv.Take(97))).ContractEventTypes == expected &&
                  OverlayDisplaySettings.Parse(string.Join(',', csv)).ContractEventTypes == expected,
                "legacy preset defaults regardless of a trailing field");
        }
        csv[49] = "5";
        csv[97] = "256";
        Check(OverlayDisplaySettings.Parse(string.Join(',', csv)).ContractEventTypes == 0, "future mask bits are ignored");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}

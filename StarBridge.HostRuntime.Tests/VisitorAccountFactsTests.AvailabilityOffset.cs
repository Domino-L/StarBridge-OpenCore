using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.NativeBridge;

internal static partial class VisitorAccountFactsTests
{
    private const string OffsetField = "availabilityUtcOffsetMinutes";
    private static readonly DateTimeOffset January = new(2026, 1, 15, 12, 0, 0, TimeSpan.Zero);
    private static readonly DateTimeOffset July = new(2026, 7, 15, 12, 0, 0, TimeSpan.Zero);

    private sealed class OffsetClock : TimeProvider
    {
        internal DateTimeOffset Now = January;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    internal static async Task RunAvailabilityOffset()
    {
        passed = 0;
        foreach (var (zone, january, july) in new (string, int, int)[] {
            ("America/New_York", -300, -240), ("Europe/London", 0, 60), ("Australia/Sydney", 660, 600),
            ("Asia/Bangkok", 420, 420), ("Europe/Moscow", 180, 180), ("Asia/Dubai", 240, 240), ("Asia/Kolkata", 330, 330),
            ("Eastern Standard Time", -300, -240), ("GMT Standard Time", 0, 60), ("AUS Eastern Standard Time", 660, 600),
            ("UTC", 0, 0), (" Asia/Shanghai ", 480, 480),
        })
            await Case("offset of " + zone.Trim(), () =>
            {
                Check(AccountBridgeDispatcher.CurrentUtcOffsetMinutes(zone, January) == january, zone + " in January");
                Check(AccountBridgeDispatcher.CurrentUtcOffsetMinutes(zone, July) == july, zone + " in July");
                return Task.CompletedTask;
            });
        foreach (var zone in new[] { null, "", "  ", "Mars/Olympus_Mons", "UTC+08:00", new string('x', 300) })
            await Case("no offset for an unknown zone " + passed, () =>
            {
                Check(AccountBridgeDispatcher.CurrentUtcOffsetMinutes(zone, January) is null, "unknown zone stays unknown");
                return Task.CompletedTask;
            });
        foreach (var route in new[] { "users.profile", "communities.memberPersonalProfile", "market" })
            foreach (var (now, expected) in new[] { (January, -300), (July, -240) })
                await Case("visitor page via " + route + " in month " + now.Month, async () =>
                {
                    using var f = new Fixture();
                    f.ZoneClock.Now = now; f.Http.PageZone = "America/New_York";
                    var result = await ReadRoute(f, route);
                    Check(result.Error is null && result.Payload.GetProperty(OffsetField).GetInt32() == expected, "current offset");
                    Check(!result.Payload.GetProperty("profile").TryGetProperty(OffsetField, out _), "beside the page, not in it");
                });
        await Case("historical member page", async () =>
        {
            using var f = new Fixture(); f.Http.Historical = true; f.Http.PageZone = "Asia/Kolkata";
            Check((await f.Read()).Payload.GetProperty(OffsetField).GetInt32() == 330, "legacy page offset");
        });
        foreach (var route in new[] { "users.profile", "communities.memberPersonalProfile", "market" })
            foreach (var zone in new[] { null, "", "Mars/Olympus_Mons" })
                await Case("hidden or unknown zone via " + route + " " + passed, async () =>
                {
                    // Account facts and the trade window have their own offsets; neither may stand in here.
                    using var f = new Fixture(); f.Http.PageZone = zone;
                    f.Http.PageTradeWindow = JsonDocument.Parse("""{"days":[1,1,1,1,1,0,0],"start":"19:30","end":"23:00","timezoneId":77}""").RootElement;
                    var result = await ReadRoute(f, route);
                    Check(result.Error is null && !result.Payload.TryGetProperty(OffsetField, out _), "no offset");
                });
        await Case("restricted page", async () =>
        {
            using var f = new Fixture(); f.Http.Restricted = true; f.Http.PageZone = "America/New_York";
            var result = await f.Read();
            Check(result.Error is null && result.Payload.GetProperty("restricted").GetBoolean() &&
                !result.Payload.GetRawText().Contains(OffsetField, StringComparison.Ordinal), "no offset on the header");
        });
        await Case("owner page", () =>
        {
            var profile = new PersonalProfileDocumentContract(3, "synthetic-owner-page", false, 7, January, new("Owner", ""),
                PersonalProfileContentContract.Empty with { AvailabilityTimeZoneId = "America/New_York" }, null);
            var request = BridgeEnvelope.Request("personalProfile.getSelf", "owner-offset", 1);
            var payload = AccountBridgeDispatcher.ToPersonalProfileResponse(request, profile,
                availabilityUtcOffsetMinutes: -300).Payload;
            Check(!payload.TryGetProperty(OffsetField, out _), "the owner's own page has none");
            return Task.CompletedTask;
        });
        Console.WriteLine($"Visitor UTC offset: {passed} passed, 0 failed");
    }

    private static Task<BridgeEnvelope> ReadRoute(Fixture fixture, string route) =>
        route == "market" ? fixture.ReadMarket() : fixture.Read(route);
}

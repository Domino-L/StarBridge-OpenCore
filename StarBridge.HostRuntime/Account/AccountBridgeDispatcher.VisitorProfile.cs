using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class AccountBridgeDispatcher
{
    private const int MaximumUtcOffsetMinutes = 14 * 60;

    internal TimeProvider VisitorProfileClock { get; init; } = TimeProvider.System;

    // DEPLOY-QUEUE §4: outside the visibility a visitor gets the always-public header, not an error.
    // Every visitor route (users.profile, communities.memberPersonalProfile) answers through here.
    private async Task<BridgeEnvelope> ToVisitorProfileResponseAsync(
        BridgeEnvelope request, Func<Task<VisitorPersonalProfileResult>> read)
    {
        try
        {
            var result = await read();
            // Only the zone name this visitor already receives in the page is used, so a page that
            // hides it has no offset either. The restricted header below never carries one.
            return ToPersonalProfileResponse(request, result.Profile, editable: false, accountFacts: result.AccountFacts,
                tradeWindow: result.TradeWindow, saluteTarget: result.SaluteTarget,
                availabilityUtcOffsetMinutes: CurrentUtcOffsetMinutes(
                    result.Profile.Content?.AvailabilityTimeZoneId, VisitorProfileClock.GetUtcNow()));
        }
        catch (PersonalProfileRestrictedException restricted)
        { return BridgeEnvelope.Response(request, restricted.Header.ToBridge()); }
    }

    /// <summary>The UTC offset of an IANA or Windows zone at one instant, daylight saving included.
    /// Null for an empty or unknown name; never the UTC fallback of the profile contract.</summary>
    internal static int? CurrentUtcOffsetMinutes(string? zoneId, DateTimeOffset now)
    {
        var id = zoneId?.Trim();
        if (string.IsNullOrEmpty(id) || !TimeZoneInfo.TryFindSystemTimeZoneById(id, out var zone)) return null;
        var minutes = (int)zone.GetUtcOffset(now).TotalMinutes;
        return minutes is >= -MaximumUtcOffsetMinutes and <= MaximumUtcOffsetMinutes ? minutes : null;
    }
}

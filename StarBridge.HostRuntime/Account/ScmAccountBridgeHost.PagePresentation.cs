using System.Net;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime.Account;

internal sealed partial class ScmAccountBridgeHost
{
    public async Task<PersonalProfileDocumentContract> UpdatePagePresentationAsync(
        BridgeAccountContext context, PersonalProfilePageEditContract edit, CancellationToken token)
    {
        edit = WithIanaTimeZone(edit);
        try { _ = OAuthPkceClient.EncodePageEdit(edit); }
        catch (ArgumentException) { throw new AccountBridgeHostException("personalProfile.write_invalid"); }
        await _mutationGate.WaitAsync(token);
        var attempted = false;
        try
        {
            var owner = RequireSession(context);
            var generation = Generation;
            void Current()
            {
                token.ThrowIfCancellationRequested();
                RequireSameSession(owner, RequireSession(context));
                if (_disposed || Generation != generation)
                    throw new AccountBridgeHostException("account.reauthorization_required");
            }
            OAuthPkceClient.RequireProfileWriteScope(_oauth.CurrentAuthorizationFor(owner));
            if (!owner.Capabilities.Contains("profile.read", StringComparer.Ordinal))
                throw new ScmApiForbiddenException("Page preflight requires profile.read.");
            var before = await GetPersonalProfileAsync(context, token);
            Current();
            if (!OAuthPkceClient.ValidPagePresentation(before.Presentation) ||
                before.Revision != edit.ExpectedRevision || before.Presentation!.SourceVersion != edit.SourceVersion)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileWriteConflict);
            var grant = await _profileAuthorization.AuthorizeProfileWriteAsync(RequireSession(context), token);
            RequireSameSession(owner, grant);
            Current();
            OAuthPkceClient.RequireProfileWriteScope(grant);
            attempted = true;
            var saved = await _oauth.UpdatePagePresentationAsync(grant, edit, token);
            Current();
            var confirmed = await GetPersonalProfileAsync(context, token);
            Current();
            if (confirmed.Revision != saved.Revision || confirmed.PublicId != before.PublicId ||
                !OAuthPkceClient.ValidPagePresentation(confirmed.Presentation) ||
                edit.EditedGroups.Any(group => confirmed.Presentation!.Origins[group] != "custom") ||
                !PageEditMatches(edit, confirmed))
                throw new AccountBridgeHostException("personalProfile.write_unconfirmed");
            return confirmed;
        }
        catch (AccountBridgeHostException e) when (attempted && PersonalProfileReadFailures.IsReadFailure(e.Code))
        { throw new AccountBridgeHostException("personalProfile.write_unconfirmed"); }
        catch (ScmApiForbiddenException)
        { throw new AccountBridgeHostException(attempted ? "personalProfile.write_unconfirmed" : AccountBridgeStableErrors.PersonalProfileWriteForbidden); }
        catch (ScmProfileWriteScopeMissingException) when (!attempted)
        { throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileWriteScopeMissing); }
        catch (ScmApiAuthenticationException)
        { throw new AccountBridgeHostException(attempted ? "personalProfile.write_unconfirmed" : AccountBridgeStableErrors.ReauthorizationRequired); }
        catch (OAuthAuthorizationDeniedException)
        { throw new OperationCanceledException("Page authorization was cancelled."); }
        catch (HttpRequestException e) when (e.StatusCode == HttpStatusCode.Conflict)
        { throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileWriteConflict); }
        catch (OperationCanceledException) when (attempted)
        { throw new AccountBridgeHostException("personalProfile.write_unconfirmed"); }
        catch (Exception e) when (e is HttpRequestException or IOException or InvalidOperationException)
        { throw new AccountBridgeHostException(attempted ? "personalProfile.write_unconfirmed" : "personalProfile.read_unavailable"); }
        finally { if (!_disposed) _mutationGate.Release(); }
    }

    /// <summary>0.7.4 TODO 41: HK stores the schedule's time zone as IANA (a Windows name is converted, any
    /// valid IANA id is kept exactly), so a Windows name sent as-is reads back different and the save showed
    /// "unconfirmed" although it was stored. Only when the schedule group is edited and the id is not already
    /// a known IANA id, a Windows name is converted (CLDR default region) before sending; IANA, empty and
    /// unconvertible values go unchanged (an unconvertible name stays HK's lossy refusal, a known limit).
    /// Readback also accounts for the other lossless Hong Kong canonicalizations.</summary>
    internal static PersonalProfilePageEditContract WithIanaTimeZone(PersonalProfilePageEditContract edit)
    {
        if (edit?.Content?.AvailabilityTimeZoneId is not { } zone || string.IsNullOrWhiteSpace(zone) ||
            !edit.EditedGroups.Contains("schedule", StringComparer.Ordinal)) return edit!;
        var trimmed = zone.Trim();
        // "UTC" is valid IANA on HK. Keep it before the ICU reverse lookup: without ICU (NLS or invariant
        // mode) that lookup answers false and Core's own UTC branch would turn it into "Etc/UTC" (R1 P1).
        if (string.Equals(trimmed, "UTC", StringComparison.Ordinal) ||
            TimeZoneInfo.TryConvertIanaIdToWindowsId(trimmed, out _) ||
            !ProfileTimeZoneContract.TryConvertWindowsToIana(trimmed, out var iana) ||
            string.Equals(iana, zone, StringComparison.Ordinal)) return edit;
        return edit with { Content = edit.Content with { AvailabilityTimeZoneId = iana } };
    }

    internal static bool PageEditMatches(PersonalProfilePageEditContract edit, PersonalProfileDocumentContract profile)
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        // R1: HK's conversions and derived fields apply only to what was sent. The
        // read-back is compared as HK returned it, so a wrong stored value shows.
        var expected = JsonSerializer.SerializeToElement(CanonicalPageEcho(edit.Content), options);
        var actual = JsonSerializer.SerializeToElement(profile.Content, options);
        foreach (var group in edit.EditedGroups)
        {
            if (group == "avatarStyle") { if (edit.AvatarStyle != profile.AvatarStyle) return false; continue; }
            if (group == "wallpaper") { if (edit.WallpaperId != profile.WallpaperId) return false; continue; }
            string[] fields = group switch
            {
                "introduction" => ["introduction"],
                "layout" => ["modules", "showcases", "achievementShowcase", "favoriteShowcaseExtra", "favoriteShowcaseExtras",
                    "achievementShowcaseExtras"],
                "favorites" => ["favoriteShipCodes"], "wishlist" => ["shipWishlist"],
                "playStyle" => ["skilledRoles", "supportCapabilities", "participationInterests", "mainRole"],
                "schedule" => ["showOnlineTime", "onlineTimeStart", "onlineTimeEnd", "activityRhythm", "availabilityTimeZoneId", "availabilityWindows"],
                _ => throw new InvalidOperationException("Unsupported page group")
            };
            // Missing additive fields from an older client are not edits or clears.
            if (fields.Any(field => expected.TryGetProperty(field, out var requested) &&
                (!actual.TryGetProperty(field, out var confirmed) || requested.GetRawText() != confirmed.GetRawText()) &&
                // The server writes the per-module map in module order; compare it as pairs.
                !(field == "favoriteShowcaseExtras" && actual.TryGetProperty(field, out var map) && SamePairs(requested, map)) &&
                // The server does not serialize a cleared extra: [] reads back absent.
                !(field is "favoriteShowcaseExtra" or "achievementShowcaseExtras" && requested.GetArrayLength() == 0 &&
                  (!actual.TryGetProperty(field, out var cleared) || cleared.ValueKind is JsonValueKind.Null ||
                   cleared.ValueKind is JsonValueKind.Array && cleared.GetArrayLength() == 0)))) return false;
        }
        return true;
    }

    private static bool SamePairs(JsonElement left, JsonElement right)
    {
        if (left.ValueKind != JsonValueKind.Object || right.ValueKind != JsonValueKind.Object) return false;
        var a = CanonicalPairs(left);
        var b = CanonicalPairs(right);
        return a is not null && b is not null && a.Count == b.Count &&
            a.All(pair => b.TryGetValue(pair.Key, out var value) && value == pair.Value);
    }

    private static Dictionary<string, string>? CanonicalPairs(JsonElement map)
    {
        var pairs = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in map.EnumerateObject())
            if (!pairs.TryAdd(CanonicalPageId(pair.Name), pair.Value.GetRawText())) return null;
        return pairs;
    }

    // Apply PageEditContent's allowed conversions only to the comparison. Keep
    // array order and duplicates unless HK explicitly treats the ordering as derived.
    private static PersonalProfileContentContract CanonicalPageEcho(PersonalProfileContentContract content)
    {
        var windows = content.AvailabilityWindows?.Select(window => window is null ? window! : window with
        {
            Days = window.Days?.OrderBy(day => day == 0 ? 7 : day).ToArray()!,
            StartTime = JavaStrip(window.StartTime)!,
            EndTime = JavaStrip(window.EndTime)!,
        }).ToArray();
        var first = windows?.FirstOrDefault();
        var legacyExtra = content.FavoriteShowcaseExtra;
        // When the map is supplied, HK sets the old slot from its default module
        // entry, or clears it without one (PersonalProfileService.java:191-194, R1).
        if (content.FavoriteShowcaseExtras is { } extras)
        {
            var defaultEntry = extras.FirstOrDefault(pair =>
                CanonicalPageId(pair.Key) == PersonalProfileShowcasePolicy.FavoriteShipsModule);
            legacyExtra = defaultEntry.Value is { } ship ? [ship] : [];
        }
        return content with
        {
            Introduction = JavaStrip(content.Introduction)!,
            ActivityRhythm = JavaStrip(content.ActivityRhythm)!,
            SkilledRoles = TrimPageLabels(content.SkilledRoles),
            SupportCapabilities = TrimPageLabels(content.SupportCapabilities),
            ParticipationInterests = TrimPageLabels(content.ParticipationInterests),
            ShipWishlist = TrimPageLabels(content.ShipWishlist),
            FavoriteShipCodes = TrimPageLabels(content.FavoriteShipCodes),
            MainRole = JavaStrip(content.MainRole),
            OnlineTimeStart = first?.StartTime ?? JavaStrip(content.OnlineTimeStart)!,
            OnlineTimeEnd = first?.EndTime ?? JavaStrip(content.OnlineTimeEnd)!,
            AvailabilityWindows = windows,
            AvailabilityTimeZoneId = content.AvailabilityTimeZoneId is { } zone &&
                zone.All(c => c != '\u0085' && char.IsWhiteSpace(c) || c is >= '\u001c' and <= '\u001f')
                ? null : content.AvailabilityTimeZoneId,
            Modules = content.Modules?.Select((module, index) => module is null ? module! : module with
            {
                Id = CanonicalPageId(module.Id) switch
                {
                    "ship-type-distribution" => "hangar-summary",
                    "support-capabilities" or "participation-interests" => "skilled-roles",
                    var id => id,
                },
                Order = index,
            }).ToArray()!,
            Showcases = content.Showcases?.Select(showcase => showcase is null ? showcase! :
                showcase with { Id = CanonicalPageId(showcase.Id) }).ToArray(),
            AchievementShowcase = content.AchievementShowcase?.Select(id => id?.Trim()!).ToArray(),
            AchievementShowcaseExtras = content.AchievementShowcaseExtras?.Select(group =>
                group?.Select(id => id?.Trim()!).ToArray()!).ToArray(),
            FavoriteShowcaseExtra = legacyExtra,
        };
    }

    private static string CanonicalPageId(string id) => id?.Trim().ToLowerInvariant()!;

    private static string[] TrimPageLabels(string[] labels) =>
        labels?.Select(label => label is null ? label! :
            TrimEdges(label, c => char.IsWhiteSpace(c) || c == '\uFEFF')).ToArray()!;

    // Java String.strip uses Character.isWhitespace, which excludes nonbreaking spaces and NEL.
    private static string? JavaStrip(string? value) => value is null ? null : TrimEdges(value,
        c => c is >= '\u001c' and <= '\u001f' ||
             c is not ('\u0085' or '\u00a0' or '\u2007' or '\u202f') && char.IsWhiteSpace(c));

    private static string TrimEdges(string value, Func<char, bool> isSpace)
    {
        var start = 0;
        var end = value.Length;
        while (start < end && isSpace(value[start])) start++;
        while (end > start && isSpace(value[end - 1])) end--;
        return value[start..end];
    }
}

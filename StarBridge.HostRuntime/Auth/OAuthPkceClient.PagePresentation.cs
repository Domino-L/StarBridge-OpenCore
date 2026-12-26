using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;

namespace StarBridge.HostRuntime.Auth;

public sealed partial class OAuthPkceClient
{
    private static readonly string[] PageGroups =
        ["introduction", "layout", "favorites", "schedule", "playStyle", "wishlist", "avatarStyle", "wallpaper"];

    private static PersonalProfileContentContract NormalizeVisitorContent(PersonalProfileContentContract content)
    {
        // Visitor responses intentionally omit owner edit provenance. That is
        // not a signal to downgrade their authorized layout to the old 3-card contract.
        var modules = content.Modules ?? [];
        var selected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (modules.Length > 64 || modules.Any(module => module is null || module.Id is null ||
                (!Profiles.LocalProfileModulePolicy.IsFavorite(module.Id) &&
                 module.Id is not ("hangar-summary" or "skilled-roles")) ||
                module.Span is < 1 or > 3 || module.Position is < -1 or > 191 || module.Order < 0) ||
            modules.Select(module => module.Id).Distinct(StringComparer.Ordinal).Count() != modules.Length)
            throw new ScmApiProtocolException("Invalid visitor page layout.");
        foreach (var module in modules)
        {
            if (module.FavoriteShipIds is not { } ids) continue;
            if (!Profiles.LocalProfileModulePolicy.IsFavorite(module.Id) || ids.Length > module.Span ||
                ids.Any(id => !Guid.TryParseExact(id, "N", out _) || !selected.Add(id)))
                throw new ScmApiProtocolException("Invalid visitor page layout.");
        }
        // Display selections do not create a hangar or confer ownership.
        return PersonalProfileContractPolicy.Normalize(content) with { Modules = modules };
    }

    public async Task<PersonalProfileDocumentContract> UpdatePagePresentationAsync(
        ScmOAuthSession writeSession, PersonalProfilePageEditContract edit, CancellationToken token)
    {
        ArgumentNullException.ThrowIfNull(writeSession);
        ArgumentNullException.ThrowIfNull(edit);
        if (!writeSession.Capabilities.Contains("profile.write", StringComparer.Ordinal))
            throw new ScmApiForbiddenException("Page update requires profile.write.");
        var bytes = EncodePageEdit(edit);
        using var request = new HttpRequestMessage(HttpMethod.Patch,
            new Uri(options.PersonalProfileEndpoint.AbsoluteUri.TrimEnd('/') + "/presentation"))
        { Content = new ByteArrayContent(bytes) };
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        using var response = await scmHttpClient.SendAsync(request, writeSession.AccessToken, token,
            completionOption: HttpCompletionOption.ResponseHeadersRead);
        if (edit.EditedGroups.Contains("wallpaper", StringComparer.Ordinal))
            await RequireUnlockedWallpaperAsync(response, token);
        if (response.StatusCode == HttpStatusCode.BadRequest)
        {
            var (favoriteLimit, field) = await ReadPageRejectionAsync(response.Content, token);
            // 0.7.4 (D187): a favourite showcase past what the owner bought.
            if (favoriteLimit)
                throw new AccountBridgeHostException(AccountBridgeStableErrors.PersonalProfileFavoriteLimitReached);
            if (field is not null)
                throw new AccountBridgeHostException("personalProfile.field_lossy", personalProfileField: field);
            throw new HttpRequestException("Page presentation update failed.", null, response.StatusCode);
        }
        await ScmHttpClient.EnsureSuccessAsync(response, "Page presentation update", token);
        using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(response.Content, token, 1024 * 1024);
        var result = json.RootElement.Deserialize<PersonalProfileDocumentContract>(new JsonSerializerOptions(JsonSerializerDefaults.Web));
        if (result is null || result.SchemaVersion != PersonalProfileContractPolicy.CurrentSchemaVersion ||
            result.Revision != edit.ExpectedRevision + 1 || result.Content is null || result.Identity is null ||
            !ValidPagePresentation(result.Presentation) ||
            edit.EditedGroups.Any(group => result.Presentation!.Origins[group] != "custom"))
            throw new ScmApiProtocolException("Page write acknowledgement is invalid.");
        return result; // Host confirms via the normal read authority; never replace its session with this grant.
    }

    /// <summary>One read of a page-edit 400: the favourite showcase limit, or a complete lossy refusal.</summary>
    private static async Task<(bool FavoriteLimit, string? Field)> ReadPageRejectionAsync(HttpContent content,
        CancellationToken token)
    {
        try
        {
            using var json = await LegacyPasswordRecoveryClient.ReadBoundedJsonAsync(content, token, 4096);
            var body = json.RootElement;
            if (body.EnumerateObject().Count(property => property.NameEquals("code")) != 1 ||
                !body.TryGetProperty("code", out var code) || code.ValueKind != JsonValueKind.String)
                return (false, null);
            if (code.GetString() == FavoriteLimitReachedCode) return (true, null);
            if (code.GetString() != "PERSONAL_PROFILE_FIELD_LOSSY") return (false, null);
            var field = body.EnumerateObject().Count(property => property.NameEquals("field")) == 1 &&
                body.TryGetProperty("field", out var value) && value.ValueKind == JsonValueKind.String
                ? value.GetString() : null;
            return (false, field is "introduction" or "activityRhythm" or "skilledRoles" or "supportCapabilities" or
                "participationInterests" or "shipWishlist" or "favoriteShipCodes" or "mainRole" or
                "showOnlineTime" or "onlineTimeStart" or "onlineTimeEnd" or "availabilityTimeZoneId" or
                "availabilityWindows" or "modules" or "showcases" or "achievementShowcase" or
                "favoriteShowcaseExtra" or "favoriteShowcaseExtras" or "achievementShowcaseExtras" ? field : "unknown");
        }
        catch (Exception error) when (error is JsonException or IOException or HttpRequestException or InvalidOperationException or NotSupportedException)
        {
            return (false, null);
        }
    }

    internal static byte[] EncodePageEdit(PersonalProfilePageEditContract edit)
    {
        ArgumentNullException.ThrowIfNull(edit);
        if (edit.ExpectedRevision < 0 || edit.ExpectedRevision == long.MaxValue ||
            !ValidPageSourceVersion(edit.SourceVersion) || edit.EditedGroups is not { Length: > 0 and <= 8 } ||
            edit.EditedGroups.Distinct(StringComparer.Ordinal).Count() != edit.EditedGroups.Length ||
            edit.EditedGroups.Any(group => !PageGroups.Contains(group, StringComparer.Ordinal)) ||
            edit.AvatarStyle is < 0 or > 3 || string.IsNullOrEmpty(edit.WallpaperId) ||
            edit.Content is null || edit.Content.PresenceIntent is not null ||
            !PersonalProfileShowcasePolicy.ValidShowcases(edit.Content.Showcases) ||
            !PersonalProfileShowcasePolicy.ValidAchievements(edit.Content.AchievementShowcase) ||
            // Not tied to the layout group: every edit sends the whole page back, these included.
            !PersonalProfileShowcasePolicy.ValidAchievementExtras(edit.Content.AchievementShowcaseExtras) ||
            // The 4th showcase ship travels only here; a module keeps at most 3
            // because released clients reject a module with 4 selections.
            (edit.Content.Modules ?? []).Any(module => module?.FavoriteShipIds is { Length: > PersonalProfileContractPolicy.MaximumFavoriteShips }) ||
            !PersonalProfileShowcasePolicy.ValidFavoriteExtra(edit.Content.FavoriteShowcaseExtra, edit.Content.Modules) ||
            edit.Content.FavoriteShowcaseExtra is not null && !edit.EditedGroups.Contains("layout", StringComparer.Ordinal) ||
            // Per-module fourth ships: only with the layout group, only for modules this page holds.
            !PersonalProfileShowcasePolicy.ValidFavoriteExtras(edit.Content.FavoriteShowcaseExtras, edit.Content.Modules, edit.Content.Showcases) ||
            edit.Content.FavoriteShowcaseExtras is not null && !edit.EditedGroups.Contains("layout", StringComparer.Ordinal) ||
            // The main role travels only with the play style group: "" or one of the roles sent.
            edit.Content.MainRole is { } mainRole && (!edit.EditedGroups.Contains("playStyle", StringComparer.Ordinal) ||
                mainRole.Length > 80 || mainRole.Any(char.IsControl) ||
                mainRole.Length > 0 && !(edit.Content.SkilledRoles ?? []).Contains(mainRole, StringComparer.Ordinal)))
            throw new ArgumentException("Invalid page update.");

        // Do not normalize here: normalization can silently discard rich local
        // layouts. The versioned server contract must accept the exact content.
        var content = JsonSerializer.SerializeToNode(edit.Content, new JsonSerializerOptions(JsonSerializerDefaults.Web))!.AsObject();
        content.Remove("presenceIntent");
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new
        {
            schemaVersion = 1, expectedRevision = edit.ExpectedRevision,
            sourceVersion = edit.SourceVersion, editedGroups = edit.EditedGroups,
            page = new { avatarStyle = edit.AvatarStyle, wallpaperId = edit.WallpaperId, content }
        });
        if (bytes.Length > 64 * 1024) throw new ArgumentException("Page update exceeds the contract limit.");
        return bytes;
    }

    internal static bool ValidPagePresentation(PersonalProfilePagePresentationContract? value) =>
        value is { SchemaVersion: 1, Origins: not null } && ValidPageSourceVersion(value.SourceVersion) &&
        value.Origins.Count == PageGroups.Length && PageGroups.All(group =>
            value.Origins.TryGetValue(group, out var origin) && origin is "default" or "custom" or "imported" or "unknown" or "linkedLegacy");

    private static bool ValidPageSourceVersion(string? value) => value is null ||
        value.Length == 64 && value.All(character => character is >= '0' and <= '9' or >= 'a' and <= 'f');
}

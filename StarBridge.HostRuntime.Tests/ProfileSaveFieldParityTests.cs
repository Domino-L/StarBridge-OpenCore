using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;

/// <summary>Every field and showcase the client can save is read from its own source, so adding one there
/// without the Host fails here. The bought showcases shipped broken because nothing compared the two.</summary>
internal static class ProfileSaveFieldParityTests
{
    private static readonly string Ship = new('a', 32), Fourth = new('d', 32);
    // One valid value per field that differs from an empty page. A new client field needs one here.
    private static readonly Dictionary<string, string> Samples = new(StringComparer.Ordinal)
    {
        ["introduction"] = "\"hello\"",
        ["modules"] = $"[{{\"id\":\"favorite-ships\",\"span\":3,\"isVisible\":true,\"order\":0,\"position\":0,\"favoriteShipIds\":[\"{Ship}\"]}}]",
        ["showcases"] = "[{\"id\":\"achievements\",\"isVisible\":true}]",
        ["achievementShowcase"] = "[\"first-entry\"]",
        ["achievementShowcaseExtras"] = "[[\"journey-area18\"],[]]",
        ["favoriteShowcaseExtra"] = $"[\"{Fourth}\"]",
        ["favoriteShowcaseExtras"] = $"{{\"favorite-ships\":\"{Fourth}\"}}",
        ["favoriteShipCodes"] = "[\"carrack\"]",
        ["shipWishlist"] = "[\"polaris\"]",
        ["skilledRoles"] = "[\"pilot\"]",
        ["supportCapabilities"] = "[\"medical\"]",
        ["participationInterests"] = "[\"exploration\"]",
        ["mainRole"] = "\"pilot\"",
        ["showOnlineTime"] = "true",
        ["onlineTimeStart"] = "\"20:15\"",
        ["onlineTimeEnd"] = "\"23:45\"",
        ["activityRhythm"] = "\"regular\"",
        ["availabilityTimeZoneId"] = "\"Asia/Shanghai\"",
        ["availabilityWindows"] = "[{\"days\":[1,2],\"startTime\":\"20:15\",\"endTime\":\"23:45\"}]",
        ["avatarStyle"] = "2",
        ["wallpaperId"] = "\"formation-flight\""
    };

    internal static async Task Fields()
    {
        var fields = ClientFields();
        var failures = new List<string>();
        foreach (var (group, field) in fields)
        {
            if (!Samples.TryGetValue(field, out var sample)) { failures.Add($"{field}: new client field without a sample"); continue; }
            try
            {
                var payload = ProfileShowcaseTests.BridgeEdit(PersonalProfileContentContract.Empty);
                payload["editedGroups"] = new JsonArray(group);
                var target = group is "avatarStyle" or "wallpaper" ? payload : payload["content"]!.AsObject();
                target[field] = JsonNode.Parse(sample);
                // The main role is one of the ticked roles.
                if (field == "mainRole") target["skilledRoles"] = JsonNode.Parse("[\"pilot\"]");
                var edit = PageEditBridgeContract.Read(JsonSerializer.SerializeToElement(payload));

                var page = JsonNode.Parse(OAuthPkceClient.EncodePageEdit(edit))!["page"]!;
                var sent = group is "avatarStyle" or "wallpaper" ? page[field] : page["content"]![field];
                if (!JsonNode.DeepEquals(sent, JsonNode.Parse(sample))) failures.Add($"{field}: not sent to the server");

                var saved = new PersonalProfileDocumentContract(3, "synthetic", false, 8, DateTimeOffset.UnixEpoch,
                    new("Synthetic", ""), Stored(edit.Content), null, AvatarStyle: edit.AvatarStyle, WallpaperId: edit.WallpaperId);
                if (!ScmAccountBridgeHost.PageEditMatches(edit, saved)) failures.Add($"{field}: a correct save is not confirmed");
                var kept = JsonSerializer.SerializeToNode(saved.Content, ProfileShowcaseTests.Web)!.AsObject();
                var empty = JsonSerializer.SerializeToNode(PersonalProfileContentContract.Empty, ProfileShowcaseTests.Web)!.AsObject();
                if (empty.ContainsKey(field)) kept[field] = empty[field]?.DeepClone(); else kept.Remove(field);
                var lost = group is "avatarStyle" ? saved with { AvatarStyle = 0 } : group is "wallpaper" ? saved with { WallpaperId = "none" }
                    : saved with { Content = kept.Deserialize<PersonalProfileContentContract>(ProfileShowcaseTests.Web)! };
                if (ScmAccountBridgeHost.PageEditMatches(edit, lost)) failures.Add($"{field}: a lost value is reported as saved");
            }
            catch (AccountBridgeHostException error) { failures.Add($"{field}: refused by the Host ({error.Code})"); }

            if (group is not ("avatarStyle" or "wallpaper") && await RefusedField(field) != field)
                failures.Add($"{field}: a server refusal does not name it");
        }
        foreach (var stale in Samples.Keys.Except(fields.Select(item => item.Field))) failures.Add($"{stale}: sample without a client field");
        ProfileShowcaseTests.Check(failures.Count == 0, string.Join("\n", failures));
    }

    /// The server derives the older single fields from the newer lists (PersonalProfileService, PageEditContent).
    private static PersonalProfileContentContract Stored(PersonalProfileContentContract sent)
    {
        var window = sent.AvailabilityWindows?.FirstOrDefault();
        return sent with
        {
            OnlineTimeStart = window?.StartTime ?? sent.OnlineTimeStart,
            OnlineTimeEnd = window?.EndTime ?? sent.OnlineTimeEnd,
            FavoriteShowcaseExtra = sent.FavoriteShowcaseExtras is { } extras
                ? extras.TryGetValue("favorite-ships", out var ship) ? [ship] : [] : sent.FavoriteShowcaseExtra
        };
    }

    internal static Task Showcases()
    {
        var showcases = Source("personal_profile_showcases.dart");
        var names = Regex.Matches(showcases, @"static const (\w+) = '([a-z0-9-]+)';").ToDictionary(m => m.Groups[1].Value, m => m.Groups[2].Value);
        string Body(string name)
        {
            var list = Regex.Match(showcases, @"static const " + name + @" = \[([^\]]*)\];");
            ProfileShowcaseTests.Check(list.Success, $"the client's showcase list {name} was not found");
            return list.Groups[1].Value;
        }
        List<string> List(string name) => Body(name)
            .Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)
            .SelectMany(item => item.StartsWith("...", StringComparison.Ordinal) ? List(item[3..]) : [names[item]]).ToList();
        var ids = List("all");
        var slots = Regex.Match(Source("profile_showcase_extensions.dart"), @"static const ids = \[([^\]]*)\];").Groups[1].Value;
        ids.AddRange(Regex.Matches(slots, "'([a-z0-9-]+)'").Select(m => m.Groups[1].Value));
        OnlyKnown("the achievement slots", slots, "'[a-z0-9-]+'");
        // Page modules appear in the same list; isModuleId names them.
        var modules = Regex.Matches(Source("personal_profile_models.dart"), @"static const (\w+) = '([a-z0-9-]+)';")
            .GroupBy(m => m.Groups[1].Value).ToDictionary(group => group.Key, group => group.First().Groups[2].Value);
        var known = Regex.Match(showcases, @"static bool isModuleId\(String id\) =>([^;]*);").Groups[1].Value;
        const string favorite = @"PersonalProfileModuleIds\.isFavorite\(id\)", equal = @"id == PersonalProfileModuleIds\.(\w+)";
        ProfileShowcaseTests.Check(Regex.IsMatch(known, favorite), "the client's module check was not found");
        ids.AddRange(["favorite-ships", "favorite-ships-1", "favorite-ships-9999"]);
        ids.AddRange(Regex.Matches(known, equal).Select(m => modules[m.Groups[1].Value]));
        OnlyKnown("isModuleId", known, favorite + "|" + equal + @"|\|\|");
        ProfileShowcaseTests.Check(Regex.IsMatch(showcases, @"static bool isKnownId\(String id\) =>\s*isModuleId\(id\) \|\| PersonalProfileShowcaseIds\.isShowcaseOnly\(id\);") &&
            Regex.IsMatch(showcases, @"static bool isShowcaseOnly\(String id\) =>\s*all\.contains\(id\) \|\| ProfileAchievementSlots\.isExtra\(id\);"),
            "the client decides known showcases in a new way; read it here too");
        ProfileShowcaseTests.Check(Source("profile_showcase_extensions.dart").Contains("static bool isExtra(String id) => ids.indexOf(id) > 0;", StringComparison.Ordinal) &&
            Regex.IsMatch(Source("personal_profile_models.dart"), @"static bool isFavorite\(String id\) =>\s*id == favoriteShips \|\|\s*RegExp\(r'\^favorite-ships-\[1-9\]\[0-9\]\{0,3\}\$'\)\.hasMatch\(id\);"),
            "the client widened its numbered showcases; read it here too");
        ProfileShowcaseTests.Check(ids.Distinct().Count() >= 12 && ids.Contains("achievements-5") && ids.Contains("salute"),
            "the client's showcase list was not found: " + string.Join(", ", ids));
        var refused = ids.Distinct().Where(id => !PersonalProfileShowcasePolicy.ValidShowcases([new(id, false)])).ToArray();
        ProfileShowcaseTests.Check(refused.Length == 0, "the Host refuses showcases the client can save: " + string.Join(", ", refused));
        return Task.CompletedTask;
    }

    private static List<(string Group, string Field)> ClientFields()
    {
        var table = Regex.Match(Source("personal_profile_presentation.dart"), @"static const _fields = \{(.*?)\n  \};", RegexOptions.Singleline);
        ProfileShowcaseTests.Check(table.Success, "the client's save field table was not found");
        var body = Regex.Replace(table.Groups[1].Value, @"//[^\n]*", "");
        var fields = Regex.Matches(body, @"'(\w+)'\s*:\s*\{([^}]*)\}")
            .SelectMany(group => Regex.Matches(group.Groups[2].Value, @"'(\w+)'")
                .Select(field => (group.Groups[1].Value, field.Groups[1].Value))).ToList();
        OnlyKnown("the save field table", body, @"'\w+'|[:{}]");
        ProfileShowcaseTests.Check(fields.Count >= 21, $"only {fields.Count} client save fields were read");
        return fields;
    }

    /// Anything written in a form this test does not read must fail here, not be skipped.
    private static void OnlyKnown(string what, string source, string known)
    {
        var rest = Regex.Replace(Regex.Replace(source, @"//[^\n]*", ""), known + @"|[\s,]", "");
        ProfileShowcaseTests.Check(rest.Length == 0, $"{what} holds something this test does not read: {rest}");
    }

    private static async Task<string?> RefusedField(string field)
    {
        using var content = new StringContent($"{{\"code\":\"PERSONAL_PROFILE_FIELD_LOSSY\",\"field\":\"{field}\"}}", Encoding.UTF8, "application/json");
        var read = typeof(OAuthPkceClient).GetMethod("ReadPageRejectionAsync", BindingFlags.NonPublic | BindingFlags.Static)!;
        return (await (Task<(bool FavoriteLimit, string? Field)>)read.Invoke(null, [content, CancellationToken.None])!).Field;
    }

    private static string Source(string file) => File.ReadAllText(Path.Combine(FlutterRequestRoutingTests.RepositoryRoot(),
        "StarBridge.Flutter", "lib", "features", "personal_profile", file)).Replace("\r\n", "\n");
}

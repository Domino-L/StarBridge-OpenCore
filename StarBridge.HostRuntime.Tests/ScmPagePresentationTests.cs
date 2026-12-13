using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class LegacyPasswordLoginTests
{
    internal static async Task ScmPagePresentationWrite()
    {
        foreach (var mode in new[] { "saved", "canonical", "denied", "wrong-subject", "missing-scope", "stale", "source-changed", "conflict", "read-failed", "read-forbidden", "read-invalid", "read-unauthorized", "wrong-read", "server-unconfirmed", "later-revision", "disposed" })
        {
            using var transport = new PageTransport { Mode = mode };
            var uri = new Uri("http://127.0.0.1:9/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
                new("synthetic", uri, uri, uri, "synthetic", "synthetic", "openid profile.read", "/callback"));
            var authorization = new ScmBackgroundAuthorization { Mode = mode };
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
                initialSession: new("synthetic", "owner", "Synthetic", "synthetic-read-token", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]),
                profileAuthorization: authorization);
            var owner = host.CurrentContext!;
            transport.AfterWrite = mode == "disposed" ? () => { host.Dispose(); return Task.CompletedTask; } : null;
            var edit = new PersonalProfilePageEditContract(mode == "stale" ? 6 : 7,
                new string(mode == "source-changed" ? 'b' : 'a', 64), ["introduction"], 0, "none",
                PersonalProfileContentContract.Empty with { Introduction = mode == "canonical" ? " Edited\t" : "Edited" });
            using var dispatcher = new AccountBridgeDispatcher(host);
            var invalid = await dispatcher.DispatchAsync(BridgeEnvelope.Request("personalProfile.updatePresentation", "invalid-page", host.Generation,
                new { schemaVersion = 1, subject = "other-owner" }, owner));
            Check(invalid.Response.Error?.Code == "personalProfile.write_invalid" && authorization.Calls == 0 && transport.Writes == 0,
                "invalid bridge input crossed authorization boundary");
            try
            {
                PersonalProfileDocumentContract result;
                if (mode is "saved" or "canonical")
                {
                    var content = JsonSerializer.SerializeToNode(edit.Content, new JsonSerializerOptions(JsonSerializerDefaults.Web))!.AsObject();
                    content.Remove("presenceIntent");
                    var response = await dispatcher.DispatchAsync(BridgeEnvelope.Request("personalProfile.updatePresentation", "page-save", host.Generation,
                        new { schemaVersion = 1, expectedRevision = edit.ExpectedRevision, sourceVersion = edit.SourceVersion,
                            editedGroups = edit.EditedGroups, avatarStyle = edit.AvatarStyle, wallpaperId = edit.WallpaperId, content }, owner));
                    Check(response.Response.Error is null && response.Response.Payload.GetProperty("profile").GetProperty("presentation")
                        .GetProperty("origins").GetProperty("introduction").GetString() == "custom", "bridge dropped confirmation metadata");
                    result = await host.GetPersonalProfileAsync(owner, default);
                }
                else result = await host.UpdatePagePresentationAsync(owner, edit, default);
                Check((mode is "saved" or "canonical") && result.Content.Introduction == "Edited" && result.Revision == 8, "unexpected page success: " + mode);
            }
            catch (AccountBridgeHostException error)
            {
                Check(mode is not ("saved" or "canonical"), "page save failed: " + error.Code);
                if (mode is "read-failed" or "read-forbidden" or "read-invalid" or "read-unauthorized" or "wrong-read" or "server-unconfirmed" or "later-revision") Check(error.Code == "personalProfile.write_unconfirmed", "missing unconfirmed state: " + mode);
                if (mode is "stale" or "source-changed" or "conflict") Check(error.Code == AccountBridgeStableErrors.PersonalProfileWriteConflict, "missing conflict state");
                if (mode == "missing-scope") Check(error.Code == AccountBridgeStableErrors.PersonalProfileWriteScopeMissing, "missing grant must have its own code");
                if (mode == "wrong-subject") Check(error.Code == AccountBridgeStableErrors.ReauthorizationRequired, "owner change must still require reauthorization");
            }
            var shouldWrite = mode is "saved" or "canonical" or "conflict" or "read-failed" or "read-forbidden" or "read-invalid" or "read-unauthorized" or "wrong-read" or "server-unconfirmed" or "later-revision" or "disposed";
            Check(transport.Writes == (shouldWrite ? 1 : 0), "page write replay or authority bypass: " + mode);
            if (mode is "server-unconfirmed" or "later-revision")
            {
                // The write may have committed before its acknowledgement failed.
                // Normal read authority can inspect it without requesting another grant.
                var recovered = await host.GetPersonalProfileAsync(owner, default);
                Check(recovered.Revision == 8 && recovered.Content.Introduction == "Edited",
                    "uncertain write could not be inspected with the normal session");
                Check(transport.Writes == 1 && authorization.Calls == 1,
                    "readback replayed an uncertain page mutation");
            }
            if (mode is "stale" or "source-changed") Check(authorization.Calls == 0, "stale edit requested authorization");
            if (mode == "saved")
            {
                await host.LogoutAsync(owner, default);
                try
                {
                    await host.UpdatePagePresentationAsync(owner, edit with { ExpectedRevision = 8 }, default);
                    throw new InvalidOperationException("Signed out account edited a page");
                }
                catch (AccountBridgeHostException) { }
                Check(transport.Writes == 1, "old account wrote after logout");
            }
        }
    }

    internal static Task ScmPagePresentationCanonicalReadback()
    {
        var empty = PersonalProfileContentContract.Empty;
        var layout = empty with { Modules = [new("hangar-summary", 3, true, 0), new("skilled-roles", 2, true, 1)] };
        var schedule = empty with
        {
            ShowOnlineTime = true, AvailabilityTimeZoneId = "UTC", OnlineTimeStart = "08:00", OnlineTimeEnd = "10:00",
            AvailabilityWindows = [new([1, 3, 0], "08:00", "10:00"), new([2], "11:00", "12:00")],
        };
        var favoriteLayout = empty with
        {
            Modules = [new("favorite-ships", 3, true, 0), new("favorite-ships-2", 3, true, 1)],
        };
        const string shipOne = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        const string shipTwo = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        var cases = new (string Name, string Group, PersonalProfileContentContract Sent, PersonalProfileContentContract Readback)[]
        {
            ("introduction strip", "introduction", empty with { Introduction = "\u3000Edited\t" }, empty with { Introduction = "Edited" }),
            ("activity rhythm strip", "schedule", empty with { ActivityRhythm = " 休闲 " }, empty),
            ("legacy start/end strip", "schedule", empty with { OnlineTimeStart = " 19:00 ", OnlineTimeEnd = "\t22:00 " }, empty),
            ("skilled roles trim", "playStyle", empty with { SkilledRoles = ["\uFEFFpilot", "gunner\u00A0"] }, empty with { SkilledRoles = ["pilot", "gunner"] }),
            ("support capabilities trim", "playStyle", empty with { SupportCapabilities = [" medical "] }, empty with { SupportCapabilities = ["medical"] }),
            ("participation interests trim", "playStyle", empty with { ParticipationInterests = [" rescue "] }, empty with { ParticipationInterests = ["rescue"] }),
            ("wishlist trim", "wishlist", empty with { ShipWishlist = [" model "] }, empty with { ShipWishlist = ["model"] }),
            ("favorite codes trim", "favorites", empty with { FavoriteShipCodes = [" model "] }, empty with { FavoriteShipCodes = ["model"] }),
            ("main role strip", "playStyle", empty with { SkilledRoles = ["pilot"], MainRole = " pilot " },
                empty with { SkilledRoles = ["pilot"], MainRole = "pilot" }),
            ("blank time zone", "schedule", empty with { AvailabilityTimeZoneId = "\u00A0 " }, empty),
            ("window time strip", "schedule", schedule with
            {
                AvailabilityWindows = [new([1, 3, 0], " 08:00 ", "\t10:00 "), schedule.AvailabilityWindows![1]],
            }, schedule),
            ("weekdays Monday through Sunday", "schedule", schedule with
            {
                AvailabilityWindows = [new([0, 3, 1], "08:00", "10:00"), schedule.AvailabilityWindows![1]],
            }, schedule),
            ("explicit windows replace legacy scalars", "schedule", schedule with { OnlineTimeStart = "15:00", OnlineTimeEnd = "16:00" }, schedule),
            ("module ID aliases and case", "layout", layout with
            {
                Modules = [new(" SHIP-TYPE-DISTRIBUTION ", 3, true, 0), new("Support-Capabilities", 2, true, 1)],
            }, layout),
            ("participation alias", "layout", layout with { Modules = [layout.Modules[0], new("participation-interests", 2, true, 1)] }, layout),
            ("module order from array index", "layout", layout with
            {
                Modules = [layout.Modules[0] with { Order = 9 }, layout.Modules[1] with { Order = 2 }],
            }, layout),
            ("showcase ID case and trim", "layout", empty with { Showcases = [new(" Achievements ", true)] }, empty with { Showcases = [new("achievements", true)] }),
            ("achievement ID trim", "layout", empty with { AchievementShowcase = [" second ", " first\u00A0"] },
                empty with { AchievementShowcase = ["second", "first"] }),
            ("extra map keys and order", "layout",
                favoriteLayout with { FavoriteShowcaseExtras = new() { [" FAVORITE-SHIPS-2 "] = shipTwo, [" FAVORITE-SHIPS "] = shipOne } },
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipOne, ["favorite-ships-2"] = shipTwo }, FavoriteShowcaseExtra = [shipOne] }),
            ("supplied map fills empty legacy extra", "layout",
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipOne }, FavoriteShowcaseExtra = [] },
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipOne }, FavoriteShowcaseExtra = [shipOne] }),
            ("supplied map replaces a conflicting legacy extra (R1)", "layout",
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipTwo }, FavoriteShowcaseExtra = [shipOne] },
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipTwo }, FavoriteShowcaseExtra = [shipTwo] }),
            ("supplied map without the default entry clears the legacy extra (R1)", "layout",
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships-2"] = shipTwo }, FavoriteShowcaseExtra = [shipOne] },
                favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships-2"] = shipTwo } }),
            ("legacy extra mirrors map", "layout", empty with { FavoriteShowcaseExtra = [shipOne] },
                empty with { FavoriteShowcaseExtra = [shipOne], FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipOne } }),
            ("cleared legacy extra omitted", "layout", empty with { FavoriteShowcaseExtra = [] }, empty),
            ("other groups ignored", "introduction", empty, empty with { ActivityRhythm = "Other", SkilledRoles = ["other"] }),
        };
        var profile = new PersonalProfileDocumentContract(3, "fixture-public", false, 8, DateTimeOffset.UnixEpoch,
            new("Synthetic", ""), empty, null);
        foreach (var (name, group, sent, readback) in cases)
        {
            var edit = new PersonalProfilePageEditContract(7, null, [group], 0, "none", sent);
            Check(ScmAccountBridgeHost.PageEditMatches(edit, profile with { Content = readback }), name);
        }
        var layoutEdit = new PersonalProfilePageEditContract(7, null, ["layout"], 0, "none", layout);
        Check(!ScmAccountBridgeHost.PageEditMatches(layoutEdit, profile with
        {
            Content = layout with { Modules = [layout.Modules[1], layout.Modules[0]] },
        }), "module array order remains meaningful");
        var scheduleEdit = layoutEdit with { EditedGroups = ["schedule"], Content = schedule };
        Check(!ScmAccountBridgeHost.PageEditMatches(scheduleEdit, profile with
        {
            Content = schedule with { AvailabilityWindows = [new([1, 1, 3, 0], "08:00", "10:00"), schedule.AvailabilityWindows![1]] },
        }), "duplicate days are not discarded");
        // R1: derived values come only from what was sent; a wrong read-back shows.
        Check(!ScmAccountBridgeHost.PageEditMatches(scheduleEdit, profile with
        {
            Content = schedule with { OnlineTimeStart = "15:00", OnlineTimeEnd = "16:00" },
        }), "stale legacy start/end in the read-back is not hidden");
        Check(!ScmAccountBridgeHost.PageEditMatches(layoutEdit, profile with
        {
            Content = layout with { Modules = [layout.Modules[0] with { Order = 9 }, layout.Modules[1]] },
        }), "a wrong module order in the read-back is not hidden");
        Check(!ScmAccountBridgeHost.PageEditMatches(layoutEdit with
        {
            Content = favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipTwo }, FavoriteShowcaseExtra = [shipOne] },
        }, profile with
        {
            Content = favoriteLayout with { FavoriteShowcaseExtras = new() { ["favorite-ships"] = shipTwo }, FavoriteShowcaseExtra = [shipOne] },
        }), "a legacy extra HK should have replaced is not accepted");
        var rolesEdit = layoutEdit with { EditedGroups = ["playStyle"], Content = empty with { SkilledRoles = ["pilot", "gunner"] } };
        Check(!ScmAccountBridgeHost.PageEditMatches(rolesEdit, profile with
        {
            Content = empty with { SkilledRoles = ["gunner", "pilot"] },
        }), "label array order remains meaningful");
        return Task.CompletedTask;
    }

    internal static async Task ScmPagePresentationLossyFailure()
    {
        foreach (var (body, field) in new (Func<HttpContent> Body, string? Field)[]
        {
            (() => JsonContent.Create(new { code = "PERSONAL_PROFILE_FIELD_LOSSY", field = "availabilityTimeZoneId" }), "availabilityTimeZoneId"),
            (() => JsonContent.Create(new { code = "PERSONAL_PROFILE_FIELD_LOSSY", field = "unknown-fixture-field" }), "unknown"),
            (() => JsonContent.Create(new { code = "PERSONAL_PROFILE_FIELD_LOSSY", field = 12 }), "unknown"),
            (() => new StringContent("{\"code\":\"PERSONAL_PROFILE_FIELD_LOSSY\""), null),
            (() => new StringContent("{\"code\":\"PERSONAL_PROFILE_FIELD_LOSSY\"}{}"), null),
            (() => new StringContent("{\"code\":\"other\",\"code\":\"PERSONAL_PROFILE_FIELD_LOSSY\"}"), null),
            (() => JsonContent.Create(new { code = "personal_profile_field_lossy", field = "availabilityTimeZoneId" }), null),
            (() => new StreamContent(new UnreadablePageBody()), null),
        })
        {
            using var transport = new PageTransport { RejectionBody = body };
            var uri = new Uri("http://127.0.0.1:9/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
                new("synthetic", uri, uri, uri, "synthetic", "synthetic", "openid profile.read", "/callback"));
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
                initialSession: new("synthetic", "owner", "Synthetic", "synthetic-read-token", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]),
                profileAuthorization: new ScmBackgroundAuthorization { Mode = "saved" });
            using var dispatcher = new AccountBridgeDispatcher(host);
            var content = JsonSerializer.SerializeToNode(PersonalProfileContentContract.Empty,
                new JsonSerializerOptions(JsonSerializerDefaults.Web))!.AsObject();
            content.Remove("presenceIntent");
            var response = await dispatcher.DispatchAsync(BridgeEnvelope.Request("personalProfile.updatePresentation", "lossy-page", host.Generation,
                new
                {
                    schemaVersion = 1, expectedRevision = 7, sourceVersion = new string('a', 64),
                    editedGroups = new[] { "introduction" }, avatarStyle = 0, wallpaperId = "none", content,
                }, host.CurrentContext!));
            Check(response.Response.Error?.Code == (field is null ? "personalProfile.write_unconfirmed" : "personalProfile.field_lossy"),
                "incorrect lossy response mapping");
            if (field is not null)
                Check(response.Response.Payload.GetProperty("field").GetString() == field &&
                    response.Response.Error?.Retryable == false, "bridge must carry only the stable field");
            else
                Check(!response.Response.Payload.TryGetProperty("field", out _), "unknown response exposed a field");
            Check(transport.Writes == 1, "rejected page update was replayed");
        }
    }

    private sealed class UnreadablePageBody : MemoryStream
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            ValueTask.FromException<int>(new IOException("Synthetic body read failure."));
    }

    // 0.7.4 TODO 41: HK stores the schedule time zone as IANA (Windows names converted, valid IANA kept as
    // sent). The Host converts a Windows name before sending, so the read-back matches and the save is
    // confirmed; IANA, unconvertible and other-group values are sent exactly as given.
    internal static async Task ScmPagePresentationTimeZone()
    {
        foreach (var (groups, zone, expectSent, expectSaved) in new (string[], string, string, bool)[]
                 {
                     (["schedule"], "China Standard Time", "Asia/Shanghai", true),
                     (["schedule"], "Tokyo Standard Time", "Asia/Tokyo", true),
                     (["schedule"], "Asia/Tokyo", "Asia/Tokyo", true),
                     (["schedule"], "UTC", "UTC", true),
                     (["schedule"], "Synthetic Unmapped Standard Time", "Synthetic Unmapped Standard Time", false),
                     (["introduction"], "China Standard Time", "China Standard Time", true),
                 })
        {
            using var transport = new PageTimeZoneTransport();
            var uri = new Uri("http://127.0.0.1:9/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
                new("synthetic", uri, uri, uri, "synthetic", "synthetic", "openid profile.read", "/callback"));
            var authorization = new ScmBackgroundAuthorization { Mode = "saved" };
            using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "integration", () => null,
                initialSession: new("synthetic", "owner", "Synthetic", "synthetic-read-token", DateTimeOffset.MaxValue, ["profile.read", "profile.write"]),
                profileAuthorization: authorization);
            var owner = host.CurrentContext!;
            var edit = new PersonalProfilePageEditContract(7, new string('a', 64), groups, 0, "none",
                PersonalProfileContentContract.Empty with
                {
                    Introduction = "Edited",
                    AvailabilityTimeZoneId = zone,
                    AvailabilityWindows = [new([1, 3], "20:00", "23:00")],
                    OnlineTimeStart = "20:00", OnlineTimeEnd = "23:00", ShowOnlineTime = true,
                });
            var label = string.Join(",", groups) + " " + zone;
            try
            {
                var result = await host.UpdatePagePresentationAsync(owner, edit, default);
                Check(expectSaved, "saved but expected a refusal: " + label);
                Check(result.Revision == 8, "confirmed revision: " + label);
            }
            catch (AccountBridgeHostException error)
            {
                Check(!expectSaved && error.Code == "personalProfile.write_unconfirmed",
                    "unexpected failure " + error.Code + ": " + label);
            }
            Check(transport.SentZone == expectSent, "sent " + transport.SentZone + ", expected " + expectSent + ": " + label);
        }
    }

    // Mimics HK's PageTimeZones.canonicalize: a valid IANA id is kept, a known Windows name is converted,
    // anything else is a lossy refusal (400).
    private sealed class PageTimeZoneTransport : HttpMessageHandler
    {
        internal string? SentZone;
        private PersonalProfileContentContract? _stored;
        private string[] _groups = [];
        private static readonly Dictionary<string, string> WindowsZones = new(StringComparer.Ordinal)
        {
            ["China Standard Time"] = "Asia/Shanghai", ["Tokyo Standard Time"] = "Asia/Tokyo",
        };
        private PersonalProfileDocumentContract Profile()
        {
            var origins = new[] { "introduction", "layout", "favorites", "schedule", "playStyle", "wishlist", "avatarStyle", "wallpaper" }
                .ToDictionary(group => group, group => _stored is not null && _groups.Contains(group) ? "custom" : "default");
            return new(3, "fixture-public", false, _stored is null ? 7 : 8, DateTimeOffset.UnixEpoch, new("Synthetic", ""),
                _stored ?? PersonalProfileContentContract.Empty, null, Presentation: new(1, origins, new string('a', 64)));
        }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.Method == HttpMethod.Post && request.RequestUri!.AbsolutePath.EndsWith("/revoke"))
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(new { }) };
            if (request.Method == HttpMethod.Patch)
            {
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var page = body.RootElement.GetProperty("page");
                var content = page.GetProperty("content").Deserialize<PersonalProfileContentContract>(
                    new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
                SentZone = content.AvailabilityTimeZoneId;
                _groups = body.RootElement.GetProperty("editedGroups").EnumerateArray().Select(g => g.GetString()!).ToArray();
                var zone = content.AvailabilityTimeZoneId;
                if (zone is not null && !zone.Contains('/') && zone != "UTC")
                {
                    if (!WindowsZones.TryGetValue(zone, out var mapped))
                        return new(HttpStatusCode.BadRequest)
                        { Content = JsonContent.Create(new { error = "PERSONAL_PROFILE_FIELD_LOSSY", field = "availabilityTimeZoneId" }) };
                    content = content with { AvailabilityTimeZoneId = mapped };
                }
                _stored = content;
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(Profile()) };
            }
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(Profile()) };
        }
    }

    private sealed class PageTransport : HttpMessageHandler
    {
        internal string Mode = "saved";
        internal int Writes;
        internal Func<HttpContent>? RejectionBody;
        internal Func<Task>? AfterWrite;
        private PersonalProfileDocumentContract Profile(bool saved)
        {
            var origins = new[] { "introduction", "layout", "favorites", "schedule", "playStyle", "wishlist", "avatarStyle", "wallpaper" }
                .ToDictionary(group => group, _ => "default");
            origins["introduction"] = saved ? "custom" : "linkedLegacy";
            return new(3, "fixture-public", false, saved ? 8 : 7, DateTimeOffset.UnixEpoch, new("Synthetic", ""),
                PersonalProfileContentContract.Empty with { Introduction = saved ? "Edited" : "Inherited" }, null,
                Presentation: new(1, origins, new string('a', 64)));
        }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.Method == HttpMethod.Post && request.RequestUri!.AbsolutePath.EndsWith("/revoke"))
                return new(HttpStatusCode.OK) { Content = JsonContent.Create(new { }) };
            if (request.Method == HttpMethod.Patch)
            {
                Writes++;
                Check(request.Headers.Authorization?.Parameter == "synthetic-write-token", "page mutation grant");
                Check(request.RequestUri!.AbsolutePath.EndsWith("/presentation"), "page mutation route");
                if (AfterWrite is not null) await AfterWrite();
                if (RejectionBody is not null) return new(HttpStatusCode.BadRequest) { Content = RejectionBody() };
                if (Mode == "canonical")
                {
                    using var sent = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                    Check(sent.RootElement.GetProperty("page").GetProperty("content").GetProperty("introduction").GetString() ==
                        " Edited\t", "page PATCH should still transmit the original value");
                }
                if (Mode == "server-unconfirmed") return new(HttpStatusCode.ServiceUnavailable)
                { Content = JsonContent.Create(new { error = "PERSONAL_PROFILE_SOURCE_UNAVAILABLE" }) };
                if (Mode == "later-revision") return new(HttpStatusCode.OK)
                { Content = JsonContent.Create(Profile(true) with { Revision = 9 }) };
                return new(Mode == "conflict" ? HttpStatusCode.Conflict : HttpStatusCode.OK) { Content = JsonContent.Create(Profile(true)) };
            }
            Check(request.Method == HttpMethod.Get && request.Headers.Authorization?.Parameter == "synthetic-read-token", "normal session replaced by write grant");
            if (Mode == "read-failed" && Writes > 0) return new(HttpStatusCode.ServiceUnavailable);
            if (Writes > 0 && Mode == "read-forbidden") return new(HttpStatusCode.Forbidden);
            if (Writes > 0 && Mode == "read-unauthorized") return new(HttpStatusCode.Unauthorized);
            if (Writes > 0 && Mode == "read-invalid") return new(HttpStatusCode.OK) { Content = new StringContent("{invalid") };
            var profile = Profile(Writes > 0);
            if (Mode == "wrong-read" && Writes > 0) profile = profile with { Content = profile.Content with { Introduction = "Other device" } };
            return new(HttpStatusCode.OK) { Content = JsonContent.Create(profile) };
        }
    }
}

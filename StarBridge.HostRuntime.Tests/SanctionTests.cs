using System.Net;
using System.Text.Json;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Friends;
using StarBridge.HostRuntime.PartyRooms;

internal static class SanctionTests
{
    private const string Valid = """{"error":"omit","restrictionType":"chat_mute","expiresAt":null,"accountStatusPath":"omit"}""";
    private static HttpResponseMessage Reply(string json, HttpStatusCode status = HttpStatusCode.Forbidden) =>
        new(status) { Content = new StringContent(json) };

    internal static async Task<int> Run()
    {
        var passed = 0;
        var failed = 0;
        void Check(bool ok, string name)
        {
            if (ok) passed++;
            else { failed++; Console.Error.WriteLine("FAIL " + name); }
        }

        foreach (var type in new[] { "warning", "chat_mute", "profile_restriction", "room_creation_restriction",
            "room_participation_restriction", "fleet_participation_restriction", "ship_media_upload_restriction",
            "social_restriction", "account_restriction" })
        {
            using var japan = Reply(Valid.Replace("chat_mute", type));
            Check(await Sanction.ReadAsync(japan, default) == new Sanction(type, null), type);
            using var java = Reply(JsonSerializer.Serialize(new
            {
                code = 403, msg = "omit", safetyCode = "SAFETY_CHAT_MUTED", restrictionType = type,
                expiresAt = "2027-01-02T10:11:12.123+08:00"
            }));
            Check(await Sanction.ReadAsync(java, default) ==
                new Sanction(type, new DateTimeOffset(2027, 1, 2, 2, 11, 12, 123, TimeSpan.Zero)), "dated " + type);
        }
        foreach (var body in new[] { "{}", "[1]", "{", """{"restrictionType":"warning"}""", """{"expiresAt":null}""",
            Valid.Replace("chat_mute", "CHAT_MUTE"), Valid.Replace("null", "42"), Valid.Replace("null", "\"bad\""),
            Valid.Replace("null", "\"2027-02-29T02:11:12Z\""), Valid.Replace("null", "\"2027-01-02T02:11:12\""),
            Valid.Replace("null", "null,\"expiresAt\":null"), Valid + new string(' ', 4096) })
        {
            using var bad = Reply(body);
            Check(await Sanction.ReadAsync(bad, default) is null, "invalid body");
        }
        using var other = Reply(Valid, HttpStatusCode.BadRequest);
        Check(await Sanction.ReadAsync(other, default) is null, "not 403");

        foreach (var legacy in new[] { false, true })
        foreach (var restricted in new[] { false, true })
        {
            try
            {
                await CommunityRelayRefusalTests.VerifyForbiddenCreation(legacy, restricted ? Valid : null);
                Check(true, "creation route");
            }
            catch (Exception)
            {
                Check(false, $"creation legacy={legacy} restricted={restricted}");
            }
        }

        var paths = new (string Name, string Error, Func<HttpResponseMessage, Task<CommandRefusal>> Map)[]
        {
            ("friends", "forbidden", async r => await FriendCommandView.ForbiddenAsync(r, default)),
            ("rooms", "forbidden", async r => await RoomCommandView.ForbiddenAsync(r, default)),
            ("chat", "notAllowed", async r => await CommunityClient.ChatSendResult.ForbiddenAsync(r, default)),
            ("create", "notAllowed", async r => await CommunityRelayRefusal.CreationForbiddenAsync(r, default)),
            ("manage", "notAllowed", async r => await CommunityRelayRefusal.AdmissionForbiddenAsync(r, default)),
            ("apply", "refreshRequired", async r => await CommunityRelayRefusal.AdmissionForbiddenAsync(r, default, "refreshRequired"))
        };
        foreach (var path in paths)
        foreach (var restricted in new[] { true, false })
        {
            using var response = Reply(restricted ? Valid : """{"error":"omit"}""");
            try
            {
                var result = await path.Map(response);
                var json = JsonSerializer.SerializeToElement(result, result.GetType(), new JsonSerializerOptions(JsonSerializerDefaults.Web)
                {
                    DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
                });
                Check(json.GetProperty("status").GetString() == "rejected" &&
                    json.GetProperty("error").GetString() == path.Error && !json.ToString().Contains("omit") &&
                    (restricted ? json.GetProperty("sanction").GetProperty("restrictionType").GetString() == "chat_mute" &&
                        json.GetProperty("sanction").GetProperty("expiresAt").ValueKind == JsonValueKind.Null :
                        path.Name != "rooms" && !json.TryGetProperty("sanction", out _)), path.Name);
            }
            catch (AccountBridgeHostException error) when (path.Name == "rooms" && !restricted)
            {
                Check(error.Code == "party_rooms.forbidden", "room ordinary rejection");
            }
        }
        Console.WriteLine($"Sanction: {passed} passed, {failed} failed");
        return failed == 0 ? 0 : 1;
    }
}

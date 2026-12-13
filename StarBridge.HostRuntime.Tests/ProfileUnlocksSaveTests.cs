using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.Core.Profiles;
using StarBridge.HostRuntime;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Auth;
using StarBridge.NativeBridge;

internal static partial class LegacyPasswordLoginTests
{
    internal static async Task ProfileUnlocksLegacyCapability()
    {
        var transport = new Transport();
        var origin = new Uri("https://profile-fixture.invalid/");
        using var client = new LegacyPasswordLoginClient(origin, new Store(), transport);
        var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
            new("fixture", origin, origin, origin, "fixture", "fixture", "openid profile.read", "/callback"));
        using var host = new ScmAccountBridgeHost(oauth, new ScmProfileCacheStore(), "development", () => null,
            legacyPasswordLogin: client);
        await host.LoginLegacyAsync(BridgePayload.From(new
        {
            schemaVersion = 1, email = "old@example.invalid", password = "synthetic"
        }), 0, default);
        using var runtime = new AccountBridgeRuntime(host);
        var before = transport.Calls;
        Check(host.CurrentContext is not null, "legacy login is signed in");
        Check(!runtime.AdditionalHostCapabilities.Contains(AccountBridgeRuntime.ProfileUnlocksCapability),
            "legacy login does not advertise profile unlocks");
        Check(!runtime.AdditionalHostCapabilities.Any(capability => capability.StartsWith("points.", StringComparison.Ordinal)),
            "legacy login does not advertise points");
        var response = await runtime.DispatchAsync(BridgeEnvelope.Request(AccountBridgeRuntime.ProfileUnlocksCapability, "legacy-unlocks",
            host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
        Check(response.Response.Error?.Code == BridgeErrorCodes.CapabilityUnavailable && transport.Calls == before,
            "legacy context cannot access unlocks");
        var points = await runtime.DispatchAsync(BridgeEnvelope.Request(AccountBridgeRuntime.PointsReadSummary, "legacy-points",
            host.Generation, new { schemaVersion = 1 }, host.CurrentContext));
        Check(points.Response.Error?.Code == BridgeErrorCodes.CapabilityUnavailable && transport.Calls == before,
            "legacy context cannot access points");
    }

    internal static Task ProfileUnlocksSaveErrors() => CheckProfileUnlocksSaveErrors(
        [
            ("background", "wallpaper", HttpStatusCode.Conflict, "PERSONAL_PROFILE_BACKGROUND_LOCKED", "personal_profile.background_locked"),
            ("background", "wallpaper", HttpStatusCode.Conflict, "REVISION_CONFLICT", "profile.background_conflict"),
            ("presentation", "wallpaper", HttpStatusCode.Conflict, "PERSONAL_PROFILE_BACKGROUND_LOCKED", "personal_profile.background_locked"),
            ("presentation", "wallpaper", HttpStatusCode.Conflict, "REVISION_CONFLICT", "personal_profile.write_conflict"),
            ("presentation", "introduction", HttpStatusCode.Conflict, "PERSONAL_PROFILE_BACKGROUND_LOCKED", "personal_profile.write_conflict"),
        ]);

    // 0.7.4 (D187): a page save that adds a favourite showcase past what was bought.
    internal static Task FavoriteShowcaseLimitSaveError() => CheckProfileUnlocksSaveErrors(
        [
            ("presentation", "layout", HttpStatusCode.BadRequest, "PERSONAL_PROFILE_FAVORITE_LIMIT_REACHED",
                AccountBridgeStableErrors.PersonalProfileFavoriteLimitReached),
            // The released full-page writer (PATCH on the profile itself).
            ("self", "layout", HttpStatusCode.BadRequest, "PERSONAL_PROFILE_FAVORITE_LIMIT_REACHED",
                AccountBridgeStableErrors.PersonalProfileFavoriteLimitReached),
            // Any other 400, or one whose body cannot be read, stays what it was before.
            ("self", "layout", HttpStatusCode.BadRequest, "SOMETHING_ELSE", "personal_profile.write_conflict"),
            ("self", "layout", HttpStatusCode.BadRequest, null, "personal_profile.write_conflict"),
            ("presentation", "layout", HttpStatusCode.BadRequest, "SOMETHING_ELSE",
                "personalProfile.write_unconfirmed"),
        ]);

    internal static Task ProfileUnlocksSaveConflictBodyReadFails() => CheckProfileUnlocksSaveErrors(
        [
            ("presentation", "wallpaper", HttpStatusCode.Conflict, null, "personalProfile.write_unconfirmed"),
            ("background", "wallpaper", HttpStatusCode.Conflict, null, "profile.background_unavailable")
        ]);

    private static async Task CheckProfileUnlocksSaveErrors(
        (string Route, string Group, HttpStatusCode Status, string? ServerCode, string BridgeCode)[] cases)
    {
        foreach (var (route, group, status, serverCode, bridgeCode) in cases)
        {
            using var transport = new ProfileUnlockSaveTransport(route, status, serverCode);
            var origin = new Uri("https://profile-fixture.invalid/");
            var oauth = new OAuthPkceClient(new ScmHttpClient(transport), new ScmBackgroundVault(),
                new("fixture", origin, origin, origin, "fixture", "fixture", "openid profile.read", "/callback"));
            var authorization = new ScmBackgroundAuthorization();
            var cache = new ScmProfileCacheStore(Path.Combine(Path.GetTempPath(), "StarBridge-unlock-save-" + Guid.NewGuid()));
            using var host = new ScmAccountBridgeHost(oauth, cache, "integration", () => null,
                initialSession: new("fixture", "owner", "Synthetic", "synthetic-read-token",
                    DateTimeOffset.MaxValue, ["profile.read", "profile.write"]), profileAuthorization: authorization);
            using var dispatcher = new AccountBridgeDispatcher(host);
            var context = host.CurrentContext;
            var generation = host.Generation;
            var content = JsonSerializer.SerializeToNode(PersonalProfileContentContract.Empty,
                new JsonSerializerOptions(JsonSerializerDefaults.Web))!.AsObject();
            content.Remove("presenceIntent");
            var request = route == "background"
                ? BridgeEnvelope.Request("personalProfile.saveBackground", "save-unlock", generation,
                    new { schemaVersion = 1, expectedRevision = 7, wallpaperId = "w93" }, context)
                : route == "self"
                ? BridgeEnvelope.Request("personalProfile.updateSelf", "save-unlock", generation,
                    new { schemaVersion = 1, patch = new { expectedRevision = 7, visibility = "private",
                        callSign = "Synthetic", avatarStyle = 0, wallpaperId = "none", introduction = "",
                        modules = new[] { new { id = "favorite-ships", span = 3, isVisible = true, position = 0 } } } },
                    context)
                : BridgeEnvelope.Request("personalProfile.updatePresentation", "save-unlock", generation,
                    new { schemaVersion = 1, expectedRevision = 7, sourceVersion = new string('a', 64),
                        editedGroups = new[] { group }, avatarStyle = 0, wallpaperId = "w93", content }, context);
            var response = await dispatcher.DispatchAsync(request);
            Check(response.Response.Error?.Code == bridgeCode, "incorrect save error for " + route + " " + serverCode +
                ": " + response.Response.Error?.Code);
            // The released full-page writer authorizes its own way; one write, same account, either way.
            Check(transport.Patches == 1 && (route == "self" || authorization.Calls == 1) &&
                host.Generation == generation && host.CurrentContext == context,
                "a conflict did not replay the write or retire the account");
        }
    }

    private sealed class FailingConflictBody : Stream
    {
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new NotSupportedException();
        public override int Read(byte[] buffer, int offset, int count) => throw new IOException("Fixture response interrupted.");
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            ValueTask.FromException<int>(new IOException("Fixture response interrupted."));
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }

    private sealed class ProfileUnlockSaveTransport(string route, HttpStatusCode status, string? code) : HttpMessageHandler
    {
        internal int Patches;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            const string path = "/app-api/starbridge/v1/personal-profile";
            if (request.Method == HttpMethod.Patch)
            {
                Check(request.RequestUri!.AbsolutePath == (route == "self" ? path : path + "/" + route),
                    "profile save route");
                Patches++;
                return Task.FromResult(new HttpResponseMessage(status)
                {
                    Content = code is null ? new StreamContent(new FailingConflictBody()) : JsonContent.Create(new { code })
                });
            }
            Check(request.Method == HttpMethod.Get && request.RequestUri!.AbsolutePath == path, "owner page preflight");
            var origins = new[] { "introduction", "layout", "favorites", "schedule", "playStyle", "wishlist", "avatarStyle", "wallpaper" }
                .ToDictionary(group => group, _ => "default");
            var profile = new PersonalProfileDocumentContract(3, "fixture-public", false, 7,
                DateTimeOffset.UnixEpoch, new("Synthetic", ""), PersonalProfileContentContract.Empty, null,
                Presentation: new(1, origins, new string('a', 64)));
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(profile) });
        }
    }
}

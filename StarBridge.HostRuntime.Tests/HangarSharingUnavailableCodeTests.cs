using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using StarBridge.HostRuntime.Communities;
using StarBridge.HostRuntime.Hangar;

// 0.7.4.3: a relay whose editor offers no image capability answers
// imageSharingUnavailable ("not available yet"), never upgradeRequired
// ("update StarBridge"). A wrong strategy with images still says upgradeRequired.
// A relay that answers 404 to the hangar sharing routes says hangarSharingUnavailable
// (images: imageSharingUnavailable); the bridge read code is communities.hangarSharingUnavailable.
internal static class HangarSharingUnavailableCodeTests
{
    internal static IEnumerable<(string Name, Func<Task> Test)> Cases =>
    [
        ("0743-UNAVAILABLE image save without relay upload capability returns imageSharingUnavailable", SaveWithoutUpload),
        ("0743-UNAVAILABLE image save with a non-pool strategy still returns upgradeRequired", SaveWithWrongStrategy),
        ("0743-UNAVAILABLE image clearing without relay reduce capability returns imageSharingUnavailable", ClearWithoutReduce),
        ("0743-UNAVAILABLE formal image save without the full grant editor returns imageSharingUnavailable",
            LocalPrivacyPublicationGuardTests.OfficialImageGrantUnsupported),
        ("0743-UNAVAILABLE official hangar save answered 404 returns hangarSharingUnavailable", OfficialSaveNotFound),
        ("0743-UNAVAILABLE official image clearing answered 404 returns imageSharingUnavailable", OfficialClearNotFound),
        ("0743-UNAVAILABLE community hangar sharing read answered 404 throws communities.hangarSharingUnavailable", CommunityReadNotFound),
        ("0743-UNAVAILABLE community hangar sharing save answered 404 returns hangarSharingUnavailable", CommunitySaveNotFound),
    ];

    private static JsonElement J(object value) => JsonSerializer.SerializeToElement(value);
    private static readonly JsonElement Open = J(new { schemaVersion = 1, sourceRef = "officialFleet:7" });
    private const string Scope = "account:g1";

    private static async Task SaveWithoutUpload()
    {
        // Plain (V1) relay: the editor carries no image features at all.
        using var handler = new Handler(upload: true, reduce: true);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        var editor = J(await client.ReadOfficialHangarSharingAsync("fixture", Open, Scope, () => { }, Local, default));
        var result = await SaveImages(client, editor, "organizationPool");
        Check(result.Status == "rejected" && result.Error == "imageSharingUnavailable" && handler.Writes == 0,
            $"V1 editor image save is imageSharingUnavailable without a write, got {result.Status}/{result.Error}");
        // Image (V2) relay that answers upload=false.
        using var noUpload = new Handler(upload: false, reduce: true);
        using var imageClient = new CommunityClient(new Uri("https://relay.example.test/"), noUpload);
        editor = J(await imageClient.ReadOfficialHangarImageDraftAsync("fixture", Open, Scope, () => { }, Local, default));
        result = await SaveImages(imageClient, editor, "organizationPool");
        Check(result.Status == "rejected" && result.Error == "imageSharingUnavailable" && noUpload.Writes == 0,
            $"upload=false image save is imageSharingUnavailable without a write, got {result.Status}/{result.Error}");
    }

    private static async Task SaveWithWrongStrategy()
    {
        using var handler = new Handler(upload: true, reduce: true);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        var editor = J(await client.ReadOfficialHangarImageDraftAsync("fixture", Open, Scope, () => { }, Local, default));
        var result = await SaveImages(client, editor, "notShared");
        Check(result.Status == "rejected" && result.Error == "upgradeRequired" && handler.Writes == 0,
            $"image save with notShared keeps upgradeRequired without a write, got {result.Status}/{result.Error}");
    }

    private static async Task ClearWithoutReduce()
    {
        foreach (var image in new[] { false, true })
        {
            using var handler = new Handler(upload: true, reduce: false);
            using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
            var editor = J(image
                ? await client.ReadOfficialHangarImageDraftAsync("fixture", Open, Scope, () => { }, Local, default)
                : await client.ReadOfficialHangarSharingAsync("fixture", Open, Scope, () => { }, Local, default));
            var result = await client.ClearOfficialHangarImagesAsync("fixture", J(new { schemaVersion = 1,
                sourceRef = editor.GetProperty("sourceRef").GetString(), editRef = editor.GetProperty("editRef").GetString() }),
                Scope, () => { }, default);
            Check(result.Status == "rejected" && result.Error == "imageSharingUnavailable" && handler.Writes == 0,
                $"clearing images without reduce ({(image ? "V2 reduce=false" : "V1")}) is imageSharingUnavailable, got {result.Status}/{result.Error}");
        }
    }

    // CommunityClient.OfficialFleetHangarSharing.cs:338
    private static async Task OfficialSaveNotFound()
    {
        using var handler = new Handler(upload: true, reduce: true, write: HttpStatusCode.NotFound);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        var editor = J(await client.ReadOfficialHangarSharingAsync("fixture", Open, Scope, () => { }, Local, default));
        var result = await client.SaveOfficialHangarSharingAsync("fixture", J(new { schemaVersion = 1,
            sourceRef = editor.GetProperty("sourceRef").GetString(), editRef = editor.GetProperty("editRef").GetString(),
            strategy = "notShared", selectedRefs = Array.Empty<string>() }), Scope, () => { },
            () => throw new InvalidOperationException("Withdrawal must not read local inventory."), default);
        Check(result.Status == "rejected" && result.Error == "hangarSharingUnavailable" && handler.Writes == 1,
            $"official save answered 404 is hangarSharingUnavailable, got {result.Status}/{result.Error}; writes={handler.Writes}");
    }

    // CommunityClient.OfficialFleetHangarImages.cs:158
    private static async Task OfficialClearNotFound()
    {
        using var handler = new Handler(upload: true, reduce: true, write: HttpStatusCode.NotFound);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        var editor = J(await client.ReadOfficialHangarImageDraftAsync("fixture", Open, Scope, () => { }, Local, default));
        var result = await client.ClearOfficialHangarImagesAsync("fixture", J(new { schemaVersion = 1,
            sourceRef = editor.GetProperty("sourceRef").GetString(), editRef = editor.GetProperty("editRef").GetString() }),
            Scope, () => { }, default);
        Check(result.Status == "rejected" && result.Error == "imageSharingUnavailable" && handler.Writes == 1,
            $"image clearing answered 404 is imageSharingUnavailable, got {result.Status}/{result.Error}; writes={handler.Writes}");
    }

    // CommunityClient.HangarSharing.cs:333
    private static async Task CommunityReadNotFound()
    {
        using var handler = new CommunityHandler(readStatus: HttpStatusCode.NotFound);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        string? code = null;
        try { await client.ReadHangarSharingAsync("fixture", J(new { schemaVersion = 1 }), "owner:1", () => { }, default); }
        catch (StarBridge.HostRuntime.Account.AccountBridgeHostException error) { code = error.Code; }
        Check(code == "communities.hangarSharingUnavailable" && handler.Writes == 0,
            $"hangar sharing read answered 404 is communities.hangarSharingUnavailable, got {code}; writes={handler.Writes}");
    }

    // CommunityClient.HangarSharing.cs:289
    private static async Task CommunitySaveNotFound()
    {
        using var handler = new CommunityHandler(readStatus: HttpStatusCode.OK);
        using var client = new CommunityClient(new Uri("https://relay.example.test/"), handler);
        var read = J(await client.ReadHangarSharingAsync("fixture", J(new { schemaVersion = 1 }), "owner:1", () => { }, default));
        var first = read.GetProperty("options").EnumerateArray().First().GetProperty("targetRef").GetString()!;
        var result = await client.SaveHangarSharingAsync("fixture", J(new { schemaVersion = 1,
            editRef = read.GetProperty("editRef").GetString(), selectedRefs = new[] { first } }), "owner:1", () => { }, default);
        Check(result.Status == "rejected" && result.Error == "hangarSharingUnavailable" && handler.Writes == 1,
            $"hangar sharing save answered 404 is hangarSharingUnavailable, got {result.Status}/{result.Error}; writes={handler.Writes}");
    }

    private static Task<CommunityCommand> SaveImages(CommunityClient client, JsonElement editor, string strategy) =>
        client.SaveOfficialHangarImageDraftAsync("fixture", J(new { schemaVersion = 1,
            sourceRef = editor.GetProperty("sourceRef").GetString(), editRef = editor.GetProperty("editRef").GetString(),
            strategy, selectedRefs = Array.Empty<string>() }), Scope, () => { }, Local,
            _ => Task.FromResult("owner"), (_, _) => null, default);

    private static LocalHangarSnapshot Local() => new(1, DateTimeOffset.UtcNow, "fixture",
        [new LocalHangarShip("instance-1", "fixture", "Arrow", "Anvil", null, DateTimeOffset.UtcNow)]);

    private sealed class Handler(bool upload, bool reduce, HttpStatusCode write = HttpStatusCode.Conflict) : HttpMessageHandler
    {
        internal int Writes;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path == "/api/profile/me/hangar-snapshot") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            if (request.Method != HttpMethod.Get)
            {
                Writes++;
                return Task.FromResult(new HttpResponseMessage(write));
            }
            var target = new { authorityNamespace = "https://issuer.example.test", organizationId = 7, sid = "ASTER",
                membershipEpoch = "scm-observed-membership-row-v1:30" };
            var revision = new string('b', 32);
            var version = new string('a', 64);
            var images = request.Headers.Contains("X-StarBridge-Official-Fleet-Hangar-Version");
            var features = new { protocolVersion = 1, read = true, upload, report = true, reduce };
            object value;
            if (path.EndsWith("/intents", StringComparison.Ordinal))
                value = images
                    ? new { schemaVersion = 2, imageFeatures = features, intents = new { state = "available", totalCount = 1, offset = 0,
                        limit = 20, hasMore = false, items = new[] { new { target, revision, strategy = "notShared", selectedCount = 0,
                            instanceRefs = Array.Empty<string>(), imageCount = 0 } } } }
                    : new { schemaVersion = 1, intents = new { state = "available", totalCount = 1, offset = 0, limit = 20, hasMore = false,
                        items = new[] { new { target, revision, strategy = "notShared", selectedCount = 0, instanceRefs = Array.Empty<string>() } } } };
            else
                value = images
                    ? new { schemaVersion = 2, imageFeatures = features, target, intentRevision = revision,
                        imageConsent = new { count = 0, grantRefs = Array.Empty<string>() },
                        sharing = new { state = "available", version, strategy = "notShared", instanceRefs = Array.Empty<string>() } }
                    : new { schemaVersion = 1, target, intentRevision = revision,
                        sharing = new { state = "available", version, strategy = "notShared", instanceRefs = Array.Empty<string>() } };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(value) });
        }
    }

    // Community (non-official) hangar sharing: two joined organizations, both shared.
    private sealed class CommunityHandler(HttpStatusCode readStatus) : HttpMessageHandler
    {
        internal int Writes;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri!.AbsolutePath == "/api/fleets/directory")
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(new {
                    schemaVersion = 1, membershipModelVersion = 2, view = "mine", query = "", next = (string?)null,
                    items = new[] { "A", "B" }.Select(code => new { code, name = "Org " + code, description = "", language = "",
                        activeTime = "", memberCount = 1, relationship = "member", joinMode = "direct", actions = Array.Empty<string>() }).ToArray() }) });
            if (request.Method != HttpMethod.Get)
            {
                Writes++;
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            }
            if (readStatus != HttpStatusCode.OK) return Task.FromResult(new HttpResponseMessage(readStatus));
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = JsonContent.Create(new {
                schemaVersion = 1, version = new string('a', 64), usesExplicitTargets = true, selectedCodes = new[] { "A", "B" } }) });
        }
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
        Console.WriteLine("PASS " + message);
    }
}

internal static partial class LocalPrivacyPublicationGuardTests
{
    // ScmAccountBridgeHost.OfficialFleetHangarSharing.cs:102 — a formal image save on an
    // editor whose relay does not offer the full image grant editor (report=false).
    internal static async Task OfficialImageGrantUnsupported()
    {
        using var fixture = new SharingSaveFixture { OfficialImageReport = false };
        using var policy = new PublicationFixture();
        await policy.ApplyAsync();
        fixture.Host.ConfigureSharedPublicationAuthorization(policy.Publisher.IsPositivePublicationAllowed,
            policy.Publisher.IsPublicationSuspended, policy.Store);
        var editor = await fixture.ReadOfficialHangar();
        var result = (CommunityCommand)await fixture.Host.SaveOfficialFleetHangarSharingAsync(Owner,
            fixture.OfficialCommand(editor, "organizationPool", includeImages: true), default);
        Check(result.Status == "rejected" && result.Error == "imageSharingUnavailable" && fixture.OfficialWrites == 0,
            $"Expected imageSharingUnavailable and no official writes, got {result}; writes={fixture.OfficialWrites}.");
    }

    private sealed partial class SharingSaveFixture
    {
        internal bool OfficialImageReport { get; set; } = true;
    }
}

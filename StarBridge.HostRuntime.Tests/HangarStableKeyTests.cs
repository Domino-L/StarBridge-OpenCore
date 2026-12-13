using System.Net;
using StarBridge.HostRuntime.Auth;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Hangar;
using StarBridge.NativeBridge;

/// <summary>Stable ship keys identify the same ship across installations for image scope.</summary>
internal static class HangarStableKeyTests
{
    private static readonly ShipKeySecret Secret = new(Enumerable.Range(1, 32).Select(i => (byte)i).ToArray());
    private static readonly ShipKeySecret OtherSecret = new(Enumerable.Range(2, 32).Select(i => (byte)i).ToArray());
    private static readonly DateTimeOffset Now = DateTimeOffset.UnixEpoch.AddYears(56);

    private static LocalHangarShip Ship(string pledge, string title, int minutes = 0, string? id = null, string? liner = "Test Builder") =>
        new(id ?? Guid.NewGuid().ToString("N"), pledge, title, liner, null, Now.AddMinutes(minutes));

    private static LocalHangarSnapshot Snapshot(IReadOnlyList<LocalHangarShip> ships, IReadOnlyList<LocalHangarShip>? former = null) =>
        new(3, Now.AddHours(1), "fixture", ships, false, former);

    internal static Task KeysMatchAcrossComputersAndSurviveUpgrades()
    {
        // Two computers read the same pledges and got different local IDs.
        var a = Snapshot([Ship("pledge-1001", "Gladius"), Ship("pledge-2002", "Cutlass Black")]);
        var b = Snapshot([Ship("pledge-2002", "Cutlass Black"), Ship("pledge-1001", "Gladius")]);
        var ka = Secret.Map(a); var kb = Secret.Map(b);
        string KeyOf(LocalHangarSnapshot s, ShipKeyMap map, string pledge) => map.LocalToKey[s.Ships.Single(x => x.PledgeKey == pledge).Id];
        Check(KeyOf(a, ka, "pledge-1001") == KeyOf(b, kb, "pledge-1001") && KeyOf(a, ka, "pledge-2002") == KeyOf(b, kb, "pledge-2002"),
            "The same pledge gets the same key on two computers with different local IDs.");
        Check(ka.LocalToKey.Values.All(key => key.Length == 32 && key.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f')) &&
            ka.LocalToKey.Values.All(key => !key.Contains("1001") || !key.Contains("pledge")),
            "Keys have the shape of a local ID and do not carry the pledge text.");
        Check(KeyOf(a, ka, "pledge-1001") != KeyOf(a, OtherSecret.Map(a), "pledge-1001"), "Another account's secret gives other keys.");

        // An upgrade (CCU) renames the only ship of a pledge: the key stays.
        var upgraded = Snapshot([Ship("pledge-1001", "Gladius Valiant")]);
        Check(Secret.Map(upgraded).LocalToKey.Values.Single() == KeyOf(a, ka, "pledge-1001"), "A renamed single-ship pledge keeps its key.");

        // A package: distinct models get distinct keys; identical ships are counted in saved order.
        var first = Ship("pledge-3003", "Aurora MR", 1); var second = Ship("pledge-3003", "Aurora MR", 2);
        var package = Snapshot([second, Ship("pledge-3003", "Mustang Alpha", 0), first]);
        var map = Secret.Map(package);
        Check(map.LocalToKey.Values.Distinct().Count() == 3, "A package gives every ship its own key.");
        var again = Snapshot([first with { Id = Guid.NewGuid().ToString("N") }, second with { Id = Guid.NewGuid().ToString("N") },
            Ship("pledge-3003", "mustang   ALPHA", 5)]);
        Check(Secret.Map(again).LocalToKey.Values.Order().SequenceEqual(map.LocalToKey.Values.Order()),
            "Another computer with the same package (other IDs, other spacing and case) gets the same keys.");

        var former = Ship("pledge-1001", "Gladius", -5) with { RemovedAt = Now };
        var withFormer = Snapshot([a.Ships[0]], [former]);
        var mapWithFormer = Secret.Map(withFormer);
        Check(!mapWithFormer.TryKey(former.Id, out _) && mapWithFormer.LocalToKey.Count == 1, "Former ships have no key.");
        Check(mapWithFormer.LocalId(mapWithFormer.LocalToKey[a.Ships[0].Id]) == a.Ships[0].Id, "The remote key maps back to the local ship.");
        return Task.CompletedTask;
    }

    internal static Task PublicationUsesLocalIdAndListUsesStableKey()
    {
        var ship = Ship("pledge-4004", "Vulture", id: "1111111111111111111111111111aaaa") with { ImageScope = "catalog" };
        var local = Snapshot([ship]);
        var map = Secret.Map(local);
        var owner = new BridgeAccountContext("fixture", "fixture-issuer", "fixture-subject");
        var work = new LocalHangarStore.ImageScopeWork(owner, local.Revision, new Dictionary<string, string>(),
            [ship.Id], true, local, null, new Dictionary<string, string>());
        var key = map.LocalToKey[ship.Id];
        Check(CommunityHangarPublication.Build(local).Single().Id == ship.Id &&
            HangarImageScopeSync.Keyed(work, map).Merge([], 0).SequenceEqual([key]) && key != ship.Id,
            "Japanese publication uses the local ID and Hong Kong scope uses the stable key.");
        return Task.CompletedTask;
    }

    internal static Task KeyStoreKeepsOnlyScmKeys()
    {
        var root = Directory.CreateTempSubdirectory("sb-ship-key-").FullName;
        try
        {
            var owner = new BridgeAccountContext("development", "fixture-issuer", "fixture-subject");
            var store = new ShipKeyStore(root);
            Check(store.Read(owner) is null, "Nothing is kept before SCM issues a key.");
            store.Save(owner, Secret);
            Check(new ShipKeyStore(root).Read(owner)?.Fingerprint == Secret.Fingerprint, "The key survives a restart.");
            Check(store.Read(owner with { Subject = "someone-else" }) is null, "Each account has its own key.");
            store.Save(owner, OtherSecret);
            Check(store.Read(owner)?.Fingerprint == OtherSecret.Fingerprint, "A newly issued key replaces the previous key.");
            var oldDirectory = Directory.CreateDirectory(Path.Combine(root, "hangar-ship-key-v1")).FullName;
            var file = Directory.GetFiles(Path.Combine(root, "hangar-ship-key-hk-v1")).Single();
            File.Copy(file, Path.Combine(oldDirectory, Path.GetFileName(file)));
            File.WriteAllText(file, "{\"schemaVersion\":1,\"key\":\"short\"}");
            Check(store.Read(owner) is null, "A damaged SCM copy does not reuse an old relay key.");
        }
        finally { Directory.Delete(root, true); }
        return Task.CompletedTask;
    }

    internal static async Task KeyClientAcceptsOnlyTheExactReply()
    {
        foreach (var (body, ok) in new[]
        {
            ("{\"schemaVersion\":1,\"key\":\"" + Convert.ToBase64String(Secret.Key) + "\"}", true),
            ("{\"schemaVersion\":1,\"key\":\"" + Convert.ToBase64String(new byte[16]) + "\"}", false),
            ("{\"schemaVersion\":2,\"key\":\"" + Convert.ToBase64String(Secret.Key) + "\"}", false),
            ("{\"schemaVersion\":1,\"key\":\"" + Convert.ToBase64String(Secret.Key) + "\",\"extra\":1}", false)
        })
        {
            using var transport = new Reply(body, HttpStatusCode.OK);
            var http = new ScmHttpClient(transport);
            var client = new OAuthPkceClient(http, new NoVault(), Options());
            try
            {
                var (key, _) = await client.ReadShipKeyAsync(Session(), default);
                Check(ok && key.Fingerprint == Secret.Fingerprint, "Unexpected ship key reply accepted.");
            }
            catch (JsonException) { Check(!ok, "Valid ship key reply rejected."); }
        }
    }

    internal static ScmOAuthOptions Options() => new("synthetic", new Uri("https://web.example.invalid/"),
        new Uri("https://auth.example.invalid/"), new Uri("https://resource.example.invalid/"),
        "synthetic-client", "starbridge-api", "profile.read", "/oauth/callback");

    internal static ScmOAuthSession Session() => new("fixture-issuer", "fixture-subject", "Pilot", "fixture",
        DateTimeOffset.UtcNow.AddHours(1), ["profile.read"]);

    internal static async Task UnavailableKeyDoesNotEnableImageScope()
    {
        foreach (var status in new[] { HttpStatusCode.NotFound, HttpStatusCode.Forbidden, HttpStatusCode.ServiceUnavailable })
        {
            var root = Directory.CreateTempSubdirectory("sb-shipkey-unsupported-").FullName;
            try
            {
                using var transport = new Reply("", status);
                var http = new ScmHttpClient(transport);
                using var host = new ScmAccountBridgeHost(new OAuthPkceClient(http, new NoVault(), Options()),
                    new ScmProfileCacheStore(root), "fixture", () => null, initialSession: Session(), initialGeneration: 1);
                var context = host.CurrentContext!;
                var store = new ShipKeyStore(root);
                await ExpectCode(ShipKeyGate.UnsupportedCode, () => host.RequireShipKeyAsync(context, default));
                host.ConfigureShipKeys(store);
                var expected = status == HttpStatusCode.ServiceUnavailable ? ShipKeyGate.UnavailableCode : ShipKeyGate.UnsupportedCode;
                await ExpectCode(expected, () => host.RequireShipKeyAsync(context, default));
                Check(!host.HasShipKey(context), "No unavailable response enables image scope.");
                if (status != HttpStatusCode.ServiceUnavailable)
                {
                    store.Save(context, Secret);
                    await ExpectCode(expected, () => host.RequireShipKeyAsync(context, default));
                    Check(!host.HasShipKey(context), "Explicit denial overrides a kept key.");
                }
            }
            finally { Directory.Delete(root, true); }
        }
    }

    private static async Task ExpectCode(string code, Func<Task<ShipKeySecret>> read)
    {
        try { await read(); }
        catch (AccountBridgeHostException error) when (error.Code == code) { return; }
        throw new Exception("Expected ship key error " + code);
    }

    /// <summary>
    /// The 0.7.3 reader, copied as it shipped: unknown fields reject the whole copy. A copy written by this version
    /// (with a catalog-only ship) must still restore there; 0.7.3 then sees the hangar without that setting.
    /// </summary>
    internal static Task BackupWrittenHereRestoresWithThe073Reader()
    {
        var ship = Ship("pledge-5005", "Arrow", id: "2222222222222222222222222222bbbb") with
        // Official name too: with the backup-compat change (4d23da68) neither field may reach a 0.7.3 copy.
        { ImageScope = "catalog", Nickname = "Example", IsFavorite = true, OfficialName = "Example Official Name" };
        var former = Ship("pledge-6006", "Hornet", -10, "3333333333333333333333333333cccc") with { RemovedAt = Now };
        var bytes = HangarArchive.Serialize(HangarArchive.FromSnapshot(Snapshot([ship], [former])));
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web)
        { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow, MaxDepth = 8 };
        var parsed = JsonSerializer.Deserialize<Archive073>(bytes, options)!;
        Check(parsed.SchemaVersion == 1 && parsed.Ships.Single().Nickname == "Example" && parsed.Ships.Single().IsFavorite &&
            parsed.FormerShips!.Single().Id == former.Id, "0.7.3 restores the copy written here: " + Encoding.UTF8.GetString(bytes));
        return Task.CompletedTask;
    }

    private sealed record Ship073(
        [property: JsonRequired] string Id, [property: JsonRequired] string PledgeKey,
        [property: JsonRequired] string Title, string? Liner, string? AcquiredText,
        [property: JsonRequired] DateTimeOffset AddedAt,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? RemovedAt = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] bool IsFavorite = false,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Nickname = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Notes = null);

    private sealed record Archive073(
        [property: JsonRequired] int SchemaVersion,
        [property: JsonRequired] bool Partial,
        [property: JsonRequired] IReadOnlyList<Ship073> Ships,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] IReadOnlyList<Ship073>? FormerShips = null,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? InventorySavedAt = null);

    private sealed class Reply(string body, HttpStatusCode status) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.Method == HttpMethod.Get &&
                request.RequestUri == new Uri("https://resource.example.invalid/app-api/starbridge/v1/ship-key") &&
                request.Headers.Authorization?.Parameter == "fixture", "Hong Kong key request shape.");
            return Task.FromResult(new HttpResponseMessage(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") });
        }
    }

    internal sealed class NoVault : ITokenVault
    {
        public string? LoadActiveAccountKey() => null;
        public string? LoadRefreshToken(string accountKey) => null;
        public void SaveRefreshToken(string accountKey, string refreshToken) => throw new InvalidOperationException("Unexpected credential write.");
        public void DeleteRefreshToken(string accountKey) => throw new InvalidOperationException("Unexpected credential deletion.");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }
}

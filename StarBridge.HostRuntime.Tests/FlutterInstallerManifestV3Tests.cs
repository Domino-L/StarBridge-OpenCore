using System.Net;
using System.Reflection;
using System.Reflection.Emit;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

using StarBridge.HostRuntime.Updates;

internal static class FlutterInstallerManifestV3Tests
{
    private const string Platform = "windows-x64";
    private const string IssuedAt = "2026-12-01T08:00:00Z";
    private const string Domain = "starbridge-flutter-installer-manifest-v3";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    internal static async Task Verify()
    {
        VerifyHistoricalSignedManifest();
        using var rsa = RSA.Create(2048);
        var publicXml = rsa.ToXmlString(false);
        VerifyTrustedKeyXml(publicXml);
        var keyId = KeyId(publicXml);
        var keys = new Dictionary<string, string> { [keyId] = publicXml };
        var release = new FlutterUpdateChannelRelease("0.7.5", [new("jp", "https://jp.example.invalid/setup.exe")],
            new string('a', 64), 123, "Release notes", 10, "0.7.4", false);
        var manifest = new FlutterInstallerManifestV3(3, "flutter", Platform, "inno-setup", IssuedAt,
            new(release, null), ["0.7.10", "0.7.4.3"], keyId, "");
        var notesHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(release.Notes))).ToLowerInvariant();
        var stablePayload = string.Join('\n', Domain, "3", "flutter", Platform, "inno-setup", keyId, "stable",
            "0.7.5", "123", release.DownloadSha256, notesHash, "1", "jp", release.DownloadUrls[0].Url,
            "10", "0.7.4", "false", "no-test", "2", "0.7.4.3", "0.7.10", IssuedAt);
        var signed = Sign(manifest, stablePayload);
        var signedBoth = manifest with { Channels = new(release, release with { Version = "0.7.5.1" }) };
        var testPayload = string.Join('\n', "test", "0.7.5.1", "123", release.DownloadSha256, notesHash,
            "1", "jp", release.DownloadUrls[0].Url, "10", "0.7.4", "false");
        signedBoth = Sign(signedBoth, stablePayload.Replace("no-test", testPayload, StringComparison.Ordinal));
        Parse(signed).Verify(Platform, keys);
        Parse(signedBoth).Verify(Platform, keys);
        Require(signed.PayloadSha256() ==
            Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(stablePayload))).ToLowerInvariant(),
            "payload hash matches the signed UTF-8 bytes");
        Require(Parse(signedBoth).Channels.Test?.Version == "0.7.5.1", "test channel round trip");

        var json = JsonSerializer.Serialize(signed, new JsonSerializerOptions(Json)
        {
            DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull
        });
        foreach (var bad in new[]
        {
            json.Insert(1, "\"unknown\":0,"),
            json.Insert(1, "\"schemaVersion\":3,"),
            json.Replace("\"stable\":", "\"extra\":"),
            json.Replace("\"stable\":", "\"nightly\":null,\"stable\":"),
            json.Replace("\"stable\":", "\"stable\":null,\"stable\":"),
            json.Replace("\"version\":", "\"Version\":"),
            json.Replace("\"version\":", "\"version\":\"0.7.5\",\"version\":"),
            json.Replace("\"region\":", "\"region\":\"hk\",\"region\":"),
            json.Replace("\"region\":", "\"extra\":null,\"region\":"),
            json.Replace("\"stable\":", "\"test\":false,\"stable\":"),
            json.Replace("\"paused\":false", "\"paused\":null"),
            json.Replace("\"rolloutPercent\":10", "\"rolloutPercent\":\"10\""),
            json.Replace("\"rolloutPercent\":10", "\"rolloutPercent\":1.5"),
            json + new string(' ', FlutterInstallerManifestV3.MaximumManifestBytes)
        }) Reject(() => ParseJson(bad), "invalid wire shape");
        Reject(() => ParseJson(json.Replace("\"stable\":", "\"test\":null,\"stable\":")), "null test is not an omitted test");

        foreach (var invalid in new[]
        {
            signed with { SchemaVersion = 2 }, signed with { ClientKind = "wpf" },
            signed with { Platform = "windows-arm64" }, signed with { PackageKind = "zip" },
            signed with { BlockedVersions = ["0.7.4", "0.7.4.0"] },
            signed with { BlockedVersions = Enumerable.Range(0, 65).Select(n => $"0.7.{n}").ToArray() },
            signed with { IssuedAt = "2026-12-01T08:00:00+00:00" },
            signed with { IssuedAt = "2026-12-01T08:00:00.000Z" },
            signed with { IssuedAt = "2026-02-30T08:00:00Z" },
            signed with { SignatureKeyId = "unknown" },
        }) RejectSignedField(invalid, "manifest-invalid");
        RejectSignedField(signed with { BlockedVersions = ["bad"] }, "Invalid release version.");
        RejectData(() => (signed with { Signature = "not-base64" }).Verify(Platform, keys),
            "manifest-signature-invalid");
        foreach (var invalid in new[]
        {
            release with { Version = "0.7.5+1" }, release with { DownloadUrls = [] },
            release with { DownloadUrls = Enumerable.Range(0, 5).Select(n => new FlutterUpdateMirror("jp", $"https://example.invalid/{n}")).ToArray() },
            release with { DownloadUrls = [release.DownloadUrls[0], release.DownloadUrls[0] with { Region = "hk" }] },
            release with { DownloadUrls = [new("us", "https://example.invalid/setup.exe")] },
            release with { DownloadUrls = [new("jp", "http://example.invalid/setup.exe")] },
            release with { DownloadUrls = [new("jp", "https://localhost/setup.exe")] },
            release with { DownloadUrls = [new("jp", "https://example.invalid/setup.exe#fragment")] },
            release with { DownloadSha256 = new string('A', 64) }, release with { DownloadSha256 = new string('a', 63) },
            release with { DownloadBytes = 0 },
            release with { Notes = new string('n', 16385) }, release with { RolloutPercent = -1 },
            release with { RolloutPercent = 101 }, release with { AutoInstallFrom = "bad" },
            release with { AutoInstallFrom = "0.7.3.999" }
        }) Reject(() => invalid.Validate(), "invalid channel field");

        foreach (var changed in new[]
        {
            release with { Version = "0.7.6" }, release with { DownloadBytes = 124 },
            release with { Notes = "Different notes" }, release with { DownloadSha256 = new string('b', 64) },
            release with { DownloadUrls = [release.DownloadUrls[0] with { Region = "hk" }] },
            release with { DownloadUrls = [new("jp", "https://other.example.invalid/setup.exe")] },
            release with { RolloutPercent = 11 }, release with { AutoInstallFrom = "0.7.4.1" },
            release with { Paused = true }
        }) Reject(() => (signed with { Channels = new(changed, null) }).Verify(Platform, keys), "tampered release");
        Reject(() => (signed with { Channels = signedBoth.Channels }).Verify(Platform, keys), "tampered channel presence");
        Reject(() => (signedBoth with { Channels = new(release, release) }).Verify(Platform, keys), "tampered test channel");
        Reject(() => (signed with { BlockedVersions = [] }).Verify(Platform, keys), "tampered blocked list");
        Reject(() => (signed with { IssuedAt = "2026-12-01T08:00:01Z" }).Verify(Platform, keys), "tampered timestamp");
        var alternateKeys = new Dictionary<string, string>(keys) { ["alias"] = publicXml };
        Reject(() => (signed with { SignatureKeyId = "alias" }).Verify(Platform, alternateKeys), "key id is signed");
        Reject(() => Sign(manifest, stablePayload.Replace(Domain, "starbridge-flutter-installer-manifest-v2"))
            .Verify(Platform, keys), "v2 domain rejected");
        using (var weakKey = RSA.Create(1024))
        {
            var weakSignature = weakKey.SignData(Encoding.UTF8.GetBytes(stablePayload), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            Reject(() => (signed with { Signature = Convert.ToBase64String(weakSignature) })
                .Verify(Platform, new Dictionary<string, string> { [keyId] = weakKey.ToXmlString(false) }), "weak key rejected");
        }
        (signed with { BlockedVersions = signed.BlockedVersions.Reverse().ToArray() }).Verify(Platform, keys);
        var limits = manifest with { Channels = new(release with { DownloadBytes = FlutterUpdateManifestVerifier.MaximumPackageBytes, RolloutPercent = 100,
            Notes = new string('n', 16384) }, null), BlockedVersions = [] };
        Parse(Sign(limits, limits.BuildPayload())).Verify(Platform, keys);
        RejectSignedField(limits with
        {
            Channels = new(limits.Channels.Stable with
            {
                DownloadBytes = FlutterUpdateManifestVerifier.MaximumPackageBytes + 1
            }, null)
        }, "manifest-invalid");

        VerifyDecisions(signed, signedBoth);
        VerifyBuckets();
        VerifyIdentity();
        VerifyMetadata();
        await VerifyMirrors(json, keys);
        Console.WriteLine("PASS Flutter installer manifest v3");

        FlutterInstallerManifestV3 Sign(FlutterInstallerManifestV3 value, string payload) =>
            value with { Signature = Convert.ToBase64String(rsa.SignData(Encoding.UTF8.GetBytes(payload),
                HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };

        void RejectSignedField(FlutterInstallerManifestV3 invalid, string expectedMessage)
        {
            var signedInvalid = Sign(invalid, invalid.BuildPayload());
            RejectData(() => Parse(signedInvalid).Verify(Platform, keys), expectedMessage);
        }
    }

    private static void VerifyDecisions(FlutterInstallerManifestV3 manifest, FlutterInstallerManifestV3 both)
    {
        var issued = manifest.ReadIssuedAt();
        var release = manifest.Channels.Stable;
        FlutterAutoUpdateDecision Decide(FlutterInstallerManifestV3 value, string current = "0.7.4", int bucket = 9,
            FlutterUpdateChannel channel = FlutterUpdateChannel.Stable, DateTimeOffset? last = null,
            string? lastPayload = null, DateTimeOffset? now = null, params string[] local) =>
            FlutterAutoUpdateDecision.Decide(value, current, channel, bucket, local.ToHashSet(StringComparer.Ordinal),
                last, lastPayload, now ?? issued);

        var blockedPaused = manifest with { Channels = new(release with { Paused = true }, null), BlockedVersions = ["0.7.5"] };
        var payload = manifest.PayloadSha256();
        var replayed = Decide(blockedPaused, current: "0.7.5", last: issued.AddSeconds(1), now: issued.AddDays(-2));
        Require(replayed.Status == FlutterAutoUpdateStatus.Replayed && !replayed.CurrentIsBlocked, "replay first without rollback");
        var sameSecond = Decide(blockedPaused, current: "0.7.5", last: issued, lastPayload: payload);
        Require(sameSecond.Status == FlutterAutoUpdateStatus.Replayed && !sameSecond.CurrentIsBlocked,
            "same second with different signed content is a replay");
        Require(Decide(manifest, last: issued).Status == FlutterAutoUpdateStatus.Replayed, "same second requires a stored hash");
        var future = Decide(blockedPaused, current: "0.7.5", now: issued.AddDays(-1).AddSeconds(-1));
        Require(future.Status == FlutterAutoUpdateStatus.FromFuture && !future.CurrentIsBlocked, "future without rollback");
        Require(Decide(manifest, last: issued, lastPayload: payload, now: issued.AddDays(-1)).Status ==
            FlutterAutoUpdateStatus.AutoEligible, "same signed content and exact future boundary");
        Require(Decide(blockedPaused, "0.7.5.0").Status == FlutterAutoUpdateStatus.UpToDate, "up to date before blocked");
        Require(Decide(blockedPaused).Status == FlutterAutoUpdateStatus.Blocked, "blocked before paused");
        Require(Decide(manifest, local: ["0.7.5.0"]).Status == FlutterAutoUpdateStatus.Blocked, "normalized local block");
        Require(Decide(manifest with { Channels = new(release with { Paused = true }, null) }, "0.7.3", 99).Status
            == FlutterAutoUpdateStatus.Paused, "paused before floor and rollout");
        Require(Decide(manifest, "0.7.3.9", 99).Status == FlutterAutoUpdateStatus.BelowAutoFrom, "floor before rollout");
        Require(Decide(manifest, bucket: 10).Status == FlutterAutoUpdateStatus.OutOfRollout, "bucket boundary");
        Require(Decide(manifest with { Channels = new(release with { RolloutPercent = 0 }, null) }, bucket: 0).Status
            == FlutterAutoUpdateStatus.OutOfRollout, "zero rollout");
        Require(Decide(manifest with { Channels = new(release with { RolloutPercent = 100 }, null) }, bucket: 99).Status
            == FlutterAutoUpdateStatus.AutoEligible, "full rollout");
        Require(Decide(manifest, "0.7.4.3").CurrentIsBlocked, "current version in manifest block list");
        Require(!Decide(manifest, local: ["0.7.4"]).CurrentIsBlocked, "local list is not rollback signal");
        var fallback = Decide(manifest, channel: FlutterUpdateChannel.Test);
        Require(fallback.ChannelStatus == FlutterAutoUpdateStatus.NoChannel && fallback.Channel == FlutterUpdateChannel.Stable &&
            fallback.Release == release && fallback.Status == FlutterAutoUpdateStatus.AutoEligible, "missing test uses stable");
        Require(Decide(manifest, "0.7.5", channel: FlutterUpdateChannel.Test).Status == FlutterAutoUpdateStatus.UpToDate,
            "missing test and stable is up to date");
        var test = Decide(both, "0.7.5", channel: FlutterUpdateChannel.Test);
        Require(test.Channel == FlutterUpdateChannel.Test && test.Status == FlutterAutoUpdateStatus.AutoEligible &&
            test.Release?.Version == "0.7.5.1", "test four-part version");
    }

    // Frozen signed v3 wire document, generated once with an ephemeral test RSA key.
    // The private key was never exported. Do not regenerate this fixture with BuildPayload.
    private static void VerifyHistoricalSignedManifest()
    {
        const string publicXml = """
<RSAKeyValue><Modulus>2Cq+1MeWAFLs9N14Hk6ICb89KQI2LpXrSEUfaa29sEr1f7RsICMlHStehEQ0bHLXD3koG22fjwznflzGuc4/pirnk9wbl0IMmkp3bS4P4m4M4bIXkJQs8cRJM/KnyiSniEeJK8DCudQd3ojAHk6/+ZAD2C+/mMGF027CCr65Xs/LxoTNCsNnmhBFJkQmZzEl1SuFtBsQ/nxgdsbdCntLplEYcPGh8w14RI53vZyeDHB2stfepi4nrHNephO2qaiIKc6oKLCzoBM1YDZk3bz2iSPsWK/+ggAV3XEameiDCtV1TAfigUAD62yss9d9ytfjF2cGGobSvkdYlIi+V0hk5Q==</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>
""";
        const string json = """
{
  "schemaVersion": 3,
  "clientKind": "flutter",
  "platform": "windows-x64",
  "packageKind": "inno-setup",
  "issuedAt": "2026-12-01T08:00:00Z",
  "channels": {
    "stable": {
      "version": "0.7.4.2",
      "downloadUrls": [
        {
          "region": "jp",
          "url": "https://jp.example.invalid/setup.exe"
        },
        {
          "region": "hk",
          "url": "https://hk.example.invalid/setup.exe"
        }
      ],
      "downloadSha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      "downloadBytes": 123,
      "notes": "Historical v3 compatibility fixture",
      "rolloutPercent": 25,
      "autoInstallFrom": "0.7.4",
      "paused": false
    },
    "test": {
      "version": "0.7.4.3",
      "downloadUrls": [
        {
          "region": "jp",
          "url": "https://jp.example.invalid/setup.exe"
        },
        {
          "region": "hk",
          "url": "https://hk.example.invalid/setup.exe"
        }
      ],
      "downloadSha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      "downloadBytes": 123,
      "notes": "Historical v3 compatibility fixture",
      "rolloutPercent": 25,
      "autoInstallFrom": "0.7.4",
      "paused": true
    }
  },
  "blockedVersions": [
    "0.7.10",
    "0.7.4.1"
  ],
  "signatureKeyId": "historical-test-key",
  "signature": "aI8H1vhVDB5/0s/vhG6gwu4vlgjvxplKwRuxfeuEtVh3PC7W1GVtNQOoFQhJrRaD4l8Z7qNvo9zQLgA2W8LXg6YeEzXGQHSZpq87y6eDghbe1fxG1CT368Bsim4PD24LxO1Dquud2J1z6NH2JrAAHyAUf9fjQWhNXDvbIE85amPyN4UGfUZ0CAR0cXgh33Z3E8dSM5tt5OGrbvBQe5z4ZHQ4Zl07OPnNtlJcaYfv3c12yreM+ldp840xyNtmrdZS3TOoieZx6PoiHzh7bpKBNj5qVdGdzF3UXcxoBCbvGx2AcnFZ+HgNk1X73uvEItiIH2fZ6JVVrYB//V6vF3Sjqw=="
}
""";
        var manifest = ParseJson(json);
        manifest.Verify(Platform, new Dictionary<string, string> { ["historical-test-key"] = publicXml });
        Require(manifest.SchemaVersion == 3 && manifest.Channels.Stable.Version == "0.7.4.2" &&
            manifest.Channels.Test?.Version == "0.7.4.3", "historical signed v3 parses and verifies");
        Console.WriteLine("PASS historical signed v3 parses and verifies");
    }

    private static void VerifyBuckets()
    {
        const string id = "00000000000000000000000000000000";
        Require(FlutterAutoUpdateDecision.InstallBucket(id, "0.7.5") == 3, "fixed big-endian bucket");
        var below10 = 0;
        var below50 = 0;
        for (var i = 0; i < 10000; i++)
        {
            var bucket = FlutterAutoUpdateDecision.InstallBucket(Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant(), "0.7.5");
            if (bucket < 10) below10++;
            if (bucket < 50) below50++;
        }
        Require(below10 is >= 700 and <= 1300 && below50 is >= 4700 and <= 5300, "rollout distribution");
    }

    private static void VerifyIdentity()
    {
        var root = Directory.CreateTempSubdirectory("sb-v3-");
        try
        {
            VerifyIdentityAt(root.FullName);
            if (AutoUpdateBackgroundTests.ShortPathOrSkip(root.FullName, "短路径安装号替换") is { } shortPath)
                VerifyIdentityAt(shortPath);
        }
        finally { root.Delete(recursive: true); }
    }

    private static void VerifyIdentityAt(string root)
    {
        var first = AutoUpdateInstallIdentity.ReadOrCreate(root);
        var path = Path.Combine(root, "auto-update", "install-id");
        Require(FlutterUpdateChannelRelease.IsLowerHex(first, 32) &&
            AutoUpdateInstallIdentity.ReadOrCreate(root) == first, "persistent install identity");
        File.WriteAllText(path, new string('A', 32));
        var rebuilt = AutoUpdateInstallIdentity.ReadOrCreate(root);
        Require(FlutterUpdateChannelRelease.IsLowerHex(rebuilt, 32) && rebuilt != first &&
            File.ReadAllText(path) == rebuilt, "invalid identity replaced");
        var unpersisted = AutoUpdateInstallIdentity.ReadOrCreate(path);
        Require(FlutterUpdateChannelRelease.IsLowerHex(unpersisted, 32) &&
            AutoUpdateInstallIdentity.ReadOrCreate(path) == unpersisted, "identity stays stable after write failure");
    }

    private static void VerifyMetadata()
    {
        var constructor = typeof(AssemblyMetadataAttribute).GetConstructor([typeof(string), typeof(string)])!;
        FlutterUpdateMirror[] Read(params string[] values)
        {
            var assembly = AssemblyBuilder.DefineDynamicAssembly(new AssemblyName("ManifestV3Metadata"), AssemblyBuilderAccess.Run);
            foreach (var value in values)
                assembly.SetCustomAttribute(new CustomAttributeBuilder(constructor, [FlutterReleaseUpdateSource.MetadataKeyV3, value]));
            return FlutterReleaseUpdateSource.ReadManifestUrlsV3(assembly);
        }
        const string jp = "jp|https://jp.example.invalid/v3";
        const string hk = "hk|https://hk.example.invalid/v3";
        Require(Read().Length == 0 && Read("").Length == 0 && Read(jp, hk).Length == 0, "absent, empty or ambiguous metadata");
        Require(Read(jp + ";" + hk).Select(m => m.Region).SequenceEqual(["jp", "hk"]), "ordered metadata");
        foreach (var value in new[] { jp + ";", jp + ";" + jp, "us|https://example.invalid/v3",
            "jp|http://example.invalid/v3", "hk|https://127.0.0.1/v3", jp + "|extra" })
            Require(Read(value).Length == 0, "invalid metadata");
    }

    private static void VerifyTrustedKeyXml(string publicXml)
    {
        FlutterReleaseUpdateSource.ValidateTrustedKeyV3Xml(publicXml);
        foreach (var extra in new[] { "<D />", "<P flag=\"extra\"/>", "<Modulus />", "<Other />" })
        {
            var invalid = publicXml.Replace("</RSAKeyValue>", extra + "</RSAKeyValue>", StringComparison.Ordinal);
            Reject(() => FlutterReleaseUpdateSource.ValidateTrustedKeyV3Xml(invalid), "extra trust-root XML field");
        }
    }

    private static async Task VerifyMirrors(string json, IReadOnlyDictionary<string, string> keys)
    {
        var mirrors = FlutterUpdateMirror.ParseMetadata("jp|https://jp.example.invalid/v3?q=sample;hk|https://hk.example.invalid/v3?q=sample");
        using var handler = new MirrorHandler(json);
        using var http = new HttpClient(handler);
        var result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, true, Platform, keys);
        Require(result.Manifest is not null && handler.Hosts.SequenceEqual(["hk.example.invalid", "jp.example.invalid"]) &&
            result.Diagnostics.SequenceEqual(["manifest=1 result=manifest-verification-failed", "manifest=2 result=verified"]), "mirror fallback");
        handler.Hosts.Clear();
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, false, Platform, keys);
        Require(result.Manifest is not null && handler.Hosts.SequenceEqual(["jp.example.invalid"]), "first verified wins");
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, null, "bad-platform", keys);
        Require(result.Manifest is null && result.Diagnostics.Count == 2 && result.Diagnostics.All(d => !d.Contains('?')), "exhausted mirrors");

        handler.Hosts.Clear();
        using var stalledBody = new MirrorBody();
        handler.RespondFromHk = () => new(HttpStatusCode.OK) { Content = new StreamContent(stalledBody) };
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, true, Platform, keys,
            mirrorTimeout: TimeSpan.FromMilliseconds(250)).WaitAsync(TimeSpan.FromSeconds(5));
        Require(stalledBody.ReadCanceled && result.Manifest is not null &&
            handler.Hosts.SequenceEqual(["hk.example.invalid", "jp.example.invalid"]) &&
            result.Diagnostics.SequenceEqual(["manifest=1 result=manifest-timeout", "manifest=2 result=verified"]),
            "mirror body read is canceled by the per-mirror timeout and falls back");

        var hkOnly = mirrors.Where(mirror => mirror.Region == "hk").ToArray();
        const int limit = FlutterInstallerManifestV3.MaximumManifestBytes;
        using var oversizedBody = new MirrorBody(limit * 2);
        handler.RespondFromHk = () =>
        {
            var content = new StreamContent(oversizedBody);
            Require(content.Headers.ContentLength is null, "streaming manifest has no length header");
            return new(HttpStatusCode.OK) { Content = content };
        };
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, hkOnly, true, Platform, keys);
        Require(result.Manifest is null && result.Diagnostics.SequenceEqual(["manifest=1 result=manifest-verification-failed"]) &&
            oversizedBody.BytesRead > limit && oversizedBody.BytesRead <= limit + 8192,
            "manifest stream stops reading within one buffer past 64 KiB");

        handler.RespondFromHk = () => new(HttpStatusCode.Accepted) { Content = new StringContent(json) };
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, hkOnly, true, Platform, keys);
        Require(result.Manifest is null && result.Diagnostics.SequenceEqual(["manifest=1 result=manifest-download-failed"]),
            "non-200 response with a valid manifest is rejected");

        handler.RespondFromHk = () => new(HttpStatusCode.NotFound);
        handler.JpStatus = HttpStatusCode.MethodNotAllowed;
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, true, Platform, keys);
        Require(result.Manifest is null && result.Diagnostics.SequenceEqual(
            ["manifest=1 result=manifest-absent", "manifest=2 result=manifest-absent"]),
            "404 and 405 report both v3 manifests absent");

        handler.JpStatus = HttpStatusCode.InternalServerError;
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, true, Platform, keys);
        Require(result.Manifest is null && result.Diagnostics.SequenceEqual(
            ["manifest=1 result=manifest-absent", "manifest=2 result=manifest-download-failed"]),
            "404 followed by 500 preserves the download failure");

        handler.JpStatus = HttpStatusCode.OK;
        result = await FlutterInstallerUpdateMirrorsV3.ReadV3Async(http, mirrors, true, Platform, keys);
        Require(result.Manifest is not null && result.Diagnostics.SequenceEqual(
            ["manifest=1 result=manifest-absent", "manifest=2 result=verified"]),
            "404 falls back to a verified v3 manifest");
    }

    private sealed class MirrorBody(int? bodyLength = null) : Stream
    {
        internal int BytesRead { get; private set; }
        internal bool ReadCanceled { get; private set; }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => throw new NotSupportedException();
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

        public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) =>
            ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            if (bodyLength is null)
            {
                try { await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken); }
                finally { ReadCanceled = cancellationToken.IsCancellationRequested; }
                return 0;
            }

            cancellationToken.ThrowIfCancellationRequested();
            var count = Math.Min(buffer.Length, bodyLength.Value - BytesRead);
            buffer.Span[..count].Fill((byte)' ');
            BytesRead += count;
            return count;
        }
    }

    private sealed class MirrorHandler(string json) : HttpMessageHandler
    {
        internal List<string> Hosts { get; } = [];
        internal HttpStatusCode JpStatus { get; set; } = HttpStatusCode.OK;
        internal Func<HttpResponseMessage> RespondFromHk { get; set; } =
            () => new(HttpStatusCode.OK) { Content = new StringContent("{}") };

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var host = request.RequestUri!.Host;
            Hosts.Add(host);
            return Task.FromResult(host == "hk.example.invalid" ? RespondFromHk() : new HttpResponseMessage(JpStatus)
            {
                Content = new StringContent(json)
            });
        }
    }

    internal static void VerifyScriptOutput(string manifestPath, string publicKeyPath, string payloadPath)
    {
        var manifest = FlutterInstallerManifestV3.Read(File.ReadAllBytes(manifestPath));
        var xml = File.ReadAllText(publicKeyPath, Encoding.UTF8);
        Require(File.ReadAllBytes(payloadPath).SequenceEqual(Encoding.UTF8.GetBytes(manifest.BuildPayload())),
            "PowerShell and Host payload bytes");
        manifest.Verify(Platform, new Dictionary<string, string> { [KeyId(xml)] = xml });
    }

    private static string KeyId(string xml) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(xml)))[..16].ToLowerInvariant();

    private static FlutterInstallerManifestV3 Parse(FlutterInstallerManifestV3 manifest) =>
        FlutterInstallerManifestV3.Read(JsonSerializer.SerializeToUtf8Bytes(manifest,
            new JsonSerializerOptions(Json) { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull }));

    private static FlutterInstallerManifestV3 ParseJson(string json) => FlutterInstallerManifestV3.Read(Encoding.UTF8.GetBytes(json));

    private static void Reject(Action action, string label)
    {
        try { action(); }
        catch (Exception error) when (error is InvalidDataException or JsonException or CryptographicException) { return; }
        throw new InvalidOperationException("Accepted " + label);
    }

    private static void RejectData(Action action, string expectedMessage)
    {
        try { action(); }
        catch (InvalidDataException error) when (error.Message == expectedMessage) { return; }
        throw new InvalidOperationException("Expected manifest rejection: " + expectedMessage);
    }

    private static void Require(bool success, string label)
    {
        if (!success) throw new InvalidOperationException("Failed " + label);
    }
}

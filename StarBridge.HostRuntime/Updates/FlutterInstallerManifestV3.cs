using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

internal sealed record FlutterInstallerManifestV3(int SchemaVersion, string ClientKind, string Platform,
    string PackageKind, string IssuedAt, FlutterUpdateChannels Channels, string[] BlockedVersions,
    string SignatureKeyId, string Signature)
{
    internal const int MaximumManifestBytes = 65536;
    internal const string SignatureDomain = "starbridge-flutter-installer-manifest-v3";
    private static readonly JsonSerializerOptions Json = new(FlutterInstallerManifestV2.Json)
    {
        NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict
    };
    private const string IssuedAtFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'";

    internal static FlutterInstallerManifestV3 Read(ReadOnlyMemory<byte> utf8)
    {
        if (utf8.Length > MaximumManifestBytes) throw new InvalidDataException("manifest-invalid");
        using var document = JsonDocument.Parse(utf8);
        var root = document.RootElement;
        RequireProperties(root, "schemaVersion", "clientKind", "platform", "packageKind", "issuedAt",
            "channels", "blockedVersions", "signatureKeyId", "signature");
        var channels = root.GetProperty("channels");
        if (channels.ValueKind != JsonValueKind.Object) throw new InvalidDataException("manifest-invalid");
        RequireProperties(channels, channels.TryGetProperty("test", out _) ? ["stable", "test"] : ["stable"]);
        RequireRelease(channels.GetProperty("stable"));
        if (channels.TryGetProperty("test", out var test)) RequireRelease(test);
        return root.Deserialize<FlutterInstallerManifestV3>(Json)
            ?? throw new InvalidDataException("manifest-invalid");
    }

    private static void RequireRelease(JsonElement release)
    {
        RequireProperties(release, "version", "downloadUrls", "downloadSha256", "downloadBytes",
            "notes", "rolloutPercent", "autoInstallFrom", "paused");
        var urls = release.GetProperty("downloadUrls");
        if (urls.ValueKind != JsonValueKind.Array) throw new InvalidDataException("manifest-invalid");
        foreach (var item in urls.EnumerateArray()) RequireProperties(item, "region", "url");
    }

    private static void RequireProperties(JsonElement element, params string[] expected)
    {
        if (element.ValueKind != JsonValueKind.Object) throw new InvalidDataException("manifest-invalid");
        var names = element.EnumerateObject().Select(p => p.Name).ToArray();
        if (names.Length != expected.Length || !expected.ToHashSet(StringComparer.Ordinal).SetEquals(names))
            throw new InvalidDataException("manifest-invalid");
    }

    internal DateTimeOffset ReadIssuedAt() =>
        DateTimeOffset.TryParseExact(IssuedAt, IssuedAtFormat, CultureInfo.InvariantCulture,
            DateTimeStyles.AssumeUniversal, out var timestamp)
            ? timestamp : throw new InvalidDataException("manifest-invalid");

    internal void Verify(string platform, IReadOnlyDictionary<string, string> keys)
    {
        if (SchemaVersion != 3 || ClientKind != "flutter" || Platform != platform ||
            PackageKind != "inno-setup" || Channels?.Stable is null ||
            BlockedVersions is null || BlockedVersions.Length > 64 ||
            SignatureKeyId is null || !keys.TryGetValue(SignatureKeyId, out var key) ||
            string.IsNullOrEmpty(Signature) || Signature.Length > 2048)
            throw new InvalidDataException("manifest-invalid");

        Channels.Stable.Validate();
        Channels.Test?.Validate();
        if (BlockedVersions.Select(ParseVersion).Distinct().Count() != BlockedVersions.Length)
            throw new InvalidDataException("manifest-invalid");
        _ = ReadIssuedAt();

        byte[] signature;
        try { signature = Convert.FromBase64String(Signature); }
        catch (FormatException) { throw new InvalidDataException("manifest-signature-invalid"); }
        using var rsa = RSA.Create();
        rsa.FromXmlString(key);
        if (rsa.KeySize < 2048 || !rsa.VerifyData(Encoding.UTF8.GetBytes(BuildPayload()), signature,
            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
            throw new InvalidDataException("manifest-signature-invalid");
    }

    internal static Version ParseVersion(string? value) =>
        ApplicationUpdateVersion.Parse(value);

    internal string PayloadSha256() =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(BuildPayload()))).ToLowerInvariant();

    internal string BuildPayload()
    {
        var fields = new List<string>
        {
            SignatureDomain, SchemaVersion.ToString(CultureInfo.InvariantCulture),
            ClientKind, Platform, PackageKind, SignatureKeyId, "stable"
        };
        Channels.Stable.AppendPayload(fields);
        fields.Add(Channels.Test is null ? "no-test" : "test");
        Channels.Test?.AppendPayload(fields);
        fields.Add(BlockedVersions.Length.ToString(CultureInfo.InvariantCulture));
        // A lone entry needs no sort key. Verify validates every entry, even when no sort is needed.
        fields.AddRange(BlockedVersions.Length <= 1 ? BlockedVersions : BlockedVersions.OrderBy(ParseVersion));
        fields.Add(IssuedAt);
        return string.Join('\n', fields);
    }
}

internal sealed record FlutterUpdateChannels(FlutterUpdateChannelRelease Stable, FlutterUpdateChannelRelease? Test);

internal sealed record FlutterUpdateChannelRelease(string Version, FlutterUpdateMirror[] DownloadUrls,
    string DownloadSha256, long DownloadBytes, string Notes, int RolloutPercent, string AutoInstallFrom, bool Paused)
{
    private static readonly Version MinimumAutoInstallVersion = FlutterInstallerManifestV3.ParseVersion("0.7.4");

    internal void Validate()
    {
        FlutterUpdateMirror.Validate(DownloadUrls);
        if (DownloadBytes is <= 0 or > FlutterUpdateManifestVerifier.MaximumPackageBytes ||
            Notes is null || Notes.Length > 16384 ||
            !IsLowerHex(DownloadSha256, 64) || RolloutPercent is < 0 or > 100 ||
            FlutterInstallerManifestV3.ParseVersion(AutoInstallFrom) < MinimumAutoInstallVersion)
            throw new InvalidDataException("manifest-invalid");
        _ = FlutterInstallerManifestV3.ParseVersion(Version);
    }

    internal static bool IsLowerHex(string? value, int length) =>
        value is not null && value.Length == length && value.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');

    internal void AppendPayload(List<string> fields)
    {
        fields.Add(Version);
        fields.Add(DownloadBytes.ToString(CultureInfo.InvariantCulture));
        fields.Add(DownloadSha256);
        fields.Add(Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Notes))).ToLowerInvariant());
        fields.Add(DownloadUrls.Length.ToString(CultureInfo.InvariantCulture));
        foreach (var mirror in DownloadUrls)
        {
            fields.Add(mirror.Region);
            fields.Add(mirror.Url);
        }
        fields.Add(RolloutPercent.ToString(CultureInfo.InvariantCulture));
        fields.Add(AutoInstallFrom);
        fields.Add(Paused ? "true" : "false");
    }
}

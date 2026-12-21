using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

internal sealed record FlutterDeltaPatch(string FromVersion, FlutterUpdateMirror[] DownloadUrls,
    string DownloadSha256, long DownloadBytes, string FromFilesSha256);

// D1 wire contract. Array order and original strings are signed, without a trailing LF.
internal sealed record FlutterDeltaManifest(int SchemaVersion, string IssuedAt, string ToVersion,
    string FullPackageSha256, FlutterDeltaPatch[] Patches, string SignatureKeyId, string Signature)
{
    internal const int MaximumBytes = 65536;
    internal const string Domain = "starbridge-flutter-delta-v1";
    private static readonly JsonSerializerOptions Json = new(FlutterInstallerManifestV2.Json)
    {
        NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict
    };
    internal static FlutterDeltaManifest Read(ReadOnlyMemory<byte> bytes)
    {
        if (bytes.Length > MaximumBytes) throw new InvalidDataException("delta-size");
        using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 8 });
        var root = doc.RootElement;
        Fields(root, "schemaVersion", "issuedAt", "toVersion", "fullPackageSha256", "patches", "signatureKeyId", "signature");
        var patches = root.GetProperty("patches");
        if (patches.ValueKind != JsonValueKind.Array || patches.GetArrayLength() is < 1 or > 3) throw new InvalidDataException("delta-patches");
        foreach (var patch in patches.EnumerateArray())
        {
            Fields(patch, "fromVersion", "downloadUrls", "downloadSha256", "downloadBytes", "fromFilesSha256");
            var urls = patch.GetProperty("downloadUrls");
            if (urls.ValueKind != JsonValueKind.Array || urls.GetArrayLength() is < 1 or > 4) throw new InvalidDataException("delta-urls");
            foreach (var url in urls.EnumerateArray()) Fields(url, "region", "url");
        }
        var value = root.Deserialize<FlutterDeltaManifest>(Json) ?? throw new InvalidDataException("delta-null");
        value.Validate();
        return value;
    }

    internal static void Fields(JsonElement element, params string[] expected)
    {
        if (element.ValueKind != JsonValueKind.Object) throw new InvalidDataException("delta-fields");
        var names = element.EnumerateObject().Select(p => p.Name).ToArray();
        if (names.Length != expected.Length || names.Distinct(StringComparer.Ordinal).Count() != names.Length ||
            !names.ToHashSet(StringComparer.Ordinal).SetEquals(expected)) throw new InvalidDataException("delta-fields");
    }

    internal DateTimeOffset Timestamp() => DateTimeOffset.TryParseExact(IssuedAt, "yyyy-MM-dd'T'HH:mm:ss'Z'",
        CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var date) ? date : throw new InvalidDataException("delta-time");

    private void Validate()
    {
        if (SchemaVersion != 1 || !FlutterUpdateChannelRelease.IsLowerHex(FullPackageSha256, 64) ||
            !FlutterUpdateChannelRelease.IsLowerHex(SignatureKeyId, 16) || string.IsNullOrEmpty(Signature) || Signature.Length > 2048)
            throw new InvalidDataException("delta-metadata");
        _ = Timestamp();
        var to = ApplicationUpdateVersion.Parse(ToVersion);
        var seen = new HashSet<Version>();
        foreach (var patch in Patches)
        {
            var from = ApplicationUpdateVersion.Parse(patch.FromVersion);
            if (!seen.Add(from) || from >= to || patch.DownloadBytes is < 1 or > 1073741824L ||
                !FlutterUpdateChannelRelease.IsLowerHex(patch.DownloadSha256, 64) ||
                !FlutterUpdateChannelRelease.IsLowerHex(patch.FromFilesSha256, 64)) throw new InvalidDataException("delta-patch");
            FlutterUpdateMirror.Validate(patch.DownloadUrls);
            foreach (var mirror in patch.DownloadUrls)
                if (mirror.Url.Length > 8192 || mirror.Url.IndexOfAny(['<', '>']) >= 0 ||
                    mirror.Url.Contains("%3c", StringComparison.OrdinalIgnoreCase) || mirror.Url.Contains("%3e", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("delta-url");
        }
    }

    internal void Verify(FlutterUpdateChannelRelease target, IReadOnlyDictionary<string, string> keys,
        DateTimeOffset now, DateTimeOffset? lastIssuedAt = null, string? lastPayloadSha256 = null)
    {
        Validate();
        if (ToVersion != target.Version || FullPackageSha256 != target.DownloadSha256 ||
            Timestamp() > now.AddMinutes(5) || Timestamp() < now.AddDays(-7) ||
            lastIssuedAt is { } last && (Timestamp() < last || Timestamp() == last && PayloadSha256() != lastPayloadSha256) ||
            !keys.TryGetValue(SignatureKeyId, out var key)) throw new InvalidDataException("delta-target-or-replay");
        if (Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(key)))[..16].ToLowerInvariant() != SignatureKeyId)
            throw new InvalidDataException("delta-key-id");
        using var rsa = RSA.Create();
        rsa.FromXmlString(key);
        if (rsa.KeySize < 2048 || !rsa.VerifyData(Encoding.UTF8.GetBytes(BuildPayload()), Convert.FromBase64String(Signature),
            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) throw new InvalidDataException("delta-signature");
    }

    internal string PayloadSha256() => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(BuildPayload()))).ToLowerInvariant();
    internal string BuildPayload()
    {
        var lines = new List<string> { Domain, SchemaVersion.ToString(CultureInfo.InvariantCulture), IssuedAt, ToVersion,
            FullPackageSha256, SignatureKeyId, Patches.Length.ToString(CultureInfo.InvariantCulture) };
        foreach (var patch in Patches)
        {
            lines.AddRange([patch.FromVersion, patch.DownloadSha256, patch.DownloadBytes.ToString(CultureInfo.InvariantCulture),
                patch.FromFilesSha256, patch.DownloadUrls.Length.ToString(CultureInfo.InvariantCulture)]);
            foreach (var url in patch.DownloadUrls) lines.AddRange([url.Region, url.Url]);
        }
        return string.Join('\n', lines);
    }
}

using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace StarBridge.HostRuntime.Wallpapers;

internal sealed record WallpaperImage(string Id, string FileName, long Size, string Sha256,
    int Width, int Height, string ThumbnailSha256, string? Source, string? Attribution);
internal sealed record WallpaperPack(string Id, int Version, string NameKey, string CoverId,
    bool Withdrawn, WallpaperImage[] Images);

internal sealed record WallpaperManifest(long ManifestVersion, WallpaperPack[] Packs)
{
    internal const string Domain = "starbridge-profile-wallpaper-manifest-v1";
    internal const int MaxBytes = 2 * 1024 * 1024;
    internal static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly Regex IdPattern = new(@"\A[a-z0-9][a-z0-9-]{0,79}\z", RegexOptions.CultureInvariant);
    private static readonly Regex HashPattern = new(@"\A[0-9a-f]{64}\z", RegexOptions.CultureInvariant);

    internal static bool ValidId(string? id) => id is not null && IdPattern.IsMatch(id) && !IsWindowsDeviceName(id);
    internal static bool ValidHash(string? hash) => hash is not null && HashPattern.IsMatch(hash);
    internal static string FileName(string id, string hash) => $"{id}-{hash[..8]}.jpg";

    // Detached JSON contains signatureKeyId and base64 signature. Sign the UTF-8
    // domain, one LF and the exact manifest bytes.
    internal static WallpaperManifest Verify(byte[] manifest, byte[] detached, IReadOnlyDictionary<string, string> keys)
    {
        if (manifest is not { Length: > 0 and <= MaxBytes } || detached is not { Length: > 0 and <= 8192 })
            throw new InvalidDataException("manifest-size");
        using var signature = JsonDocument.Parse(detached);
        var root = signature.RootElement;
        if (root.ValueKind != JsonValueKind.Object || root.EnumerateObject().Count() != 2 ||
            !root.TryGetProperty("signatureKeyId", out var id) || id.ValueKind != JsonValueKind.String ||
            !root.TryGetProperty("signature", out var encoded) || encoded.ValueKind != JsonValueKind.String ||
            !keys.TryGetValue(id.GetString()!, out var key))
            throw new InvalidDataException("manifest-signature");
        using var rsa = RSA.Create();
        rsa.FromXmlString(key);
        if (rsa.KeySize < 2048 || !rsa.VerifyData(Payload(manifest),
            Convert.FromBase64String(encoded.GetString()!), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
            throw new InvalidDataException("manifest-signature");

        using var parsed = JsonDocument.Parse(manifest);
        RejectDuplicates(parsed.RootElement);
        var result = parsed.RootElement.Deserialize<WallpaperManifest>(Json);
        if (result is not { ManifestVersion: > 0, Packs: not null })
            throw new InvalidDataException("manifest-schema");
        var packs = new HashSet<string>(StringComparer.Ordinal);
        var images = new HashSet<string>(StringComparer.Ordinal);
        foreach (var pack in result.Packs)
        {
            if (pack is null || !ValidId(pack.Id) || pack.Id is "bundled-074" or "manifest-history" ||
                !packs.Add(pack.Id) || pack.Version < 1 ||
                string.IsNullOrWhiteSpace(pack.NameKey) || pack.Images is null ||
                (!pack.Withdrawn && (!ValidId(pack.CoverId) || !pack.Images.Any(image => image?.Id == pack.CoverId))))
                throw new InvalidDataException("manifest-pack");
            foreach (var image in pack.Images)
                if (image is null || !ValidId(image.Id) || !images.Add(image.Id) ||
                    !ValidHash(image.Sha256) || !ValidHash(image.ThumbnailSha256) ||
                    image.FileName != FileName(image.Id, image.Sha256) || image.Size is <= 0 or > int.MaxValue ||
                    image.Width <= 0 || image.Height <= 0)
                    throw new InvalidDataException("manifest-image");
        }
        return result;
    }

    private static bool IsWindowsDeviceName(string id) =>
        id is "con" or "prn" or "aux" or "nul" ||
        id.Length == 4 && id[3] is >= '0' and <= '9' &&
        (id.StartsWith("com", StringComparison.Ordinal) || id.StartsWith("lpt", StringComparison.Ordinal));

    private static void RejectDuplicates(JsonElement element)
    {
        if (element.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var property in element.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw new InvalidDataException("manifest-duplicate");
                RejectDuplicates(property.Value);
            }
        }
        else if (element.ValueKind == JsonValueKind.Array)
            foreach (var child in element.EnumerateArray()) RejectDuplicates(child);
    }

    internal static byte[] Payload(byte[] bytes)
    {
        var prefix = Encoding.UTF8.GetBytes(Domain + "\n");
        var payload = new byte[prefix.Length + bytes.Length];
        prefix.CopyTo(payload, 0);
        bytes.CopyTo(payload, prefix.Length);
        return payload;
    }
}

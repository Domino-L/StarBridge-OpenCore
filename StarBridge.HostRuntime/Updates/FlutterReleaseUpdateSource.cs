using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Xml;
using System.Xml.Linq;

namespace StarBridge.HostRuntime.Updates;

/// <summary>Release-owned configuration. URL comes from compiled NativeHost metadata,
/// public keys from embedded project assets, never a UI/Relay/environment override.</summary>
public static class FlutterReleaseUpdateSource
{
    public const string MetadataKey = "StarBridgeFlutterInstallerManifestUrl";
    public const string MetadataKeyV2 = "StarBridgeFlutterInstallerManifestUrlsV2";
    public const string MetadataKeyV3 = "StarBridgeFlutterInstallerManifestUrlsV3";

    internal static FlutterUpdateMirror[] ReadManifestUrlsV3(Assembly releaseAssembly)
    {
        var values = releaseAssembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .Where(attribute => attribute.Key == MetadataKeyV3).Select(attribute => attribute.Value).ToArray();
        return FlutterUpdateMirror.ParseMetadata(values.Length == 1 ? values[0] : null);
    }

    internal static IReadOnlyDictionary<string, string> ReadTrustedKeysV3()
    {
        using var stream = typeof(FlutterReleaseUpdateSource).Assembly
            .GetManifestResourceStream("StarBridge.Updates.update-signing-public-v2.xml")
            ?? throw new InvalidDataException("Missing release trust root.");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        var xml = reader.ReadToEnd();
        ValidateTrustedKeyV3Xml(xml);
        using var rsa = RSA.Create();
        rsa.FromXmlString(xml);
        if (rsa.KeySize < 2048) throw new InvalidDataException();
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(xml)))[..16].ToLowerInvariant();
        return new Dictionary<string, string>(StringComparer.Ordinal) { [id] = xml };
    }
    internal static void ValidateTrustedKeyV3Xml(string xml)
    {
        XElement root;
        try { root = XElement.Parse(xml); }
        catch (XmlException error) { throw new InvalidDataException("Invalid release trust root XML.", error); }
        var fields = root.Elements().ToArray();
        if (root.Name != "RSAKeyValue" || fields.Length != 2 ||
            fields.Any(field => field.HasElements) ||
            fields.Count(field => field.Name == "Modulus") != 1 ||
            fields.Count(field => field.Name == "Exponent") != 1)
            throw new InvalidDataException("Invalid release trust root fields.");
    }

    public static bool InstallationEnabled(Assembly assembly) => assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
        .Where(a => a.Key == "StarBridgeEnableInstalledUpdates").Select(a => a.Value).SequenceEqual(new[] { "true" });

    public static IApplicationUpdateSource FromRelease(Assembly releaseAssembly, string? currentVersion, string platform,
        Func<bool?>? readRegion = null, string? dataRoot = null) =>
        FromRelease(releaseAssembly, currentVersion, platform, readRegion, null, dataRoot);

    internal static IApplicationUpdateSource FromRelease(Assembly releaseAssembly, string? currentVersion, string platform,
        Func<bool?>? readRegion, Func<HttpMessageHandler>? transport, string? dataRoot = null)
    {
        var urls = releaseAssembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .Where(a => a.Key == MetadataKey).Select(a => a.Value).ToArray();
        var v1 = urls.Length == 1 ? urls[0] : urls.Length == 0 ? null : "invalid";
        var v2 = releaseAssembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .Where(a => a.Key == MetadataKeyV2).Select(a => a.Value).ToArray();
        var mirrors = FlutterUpdateMirror.ParseMetadata(v2.Length == 1 ? v2[0] : null);
        var v3Mirrors = ReadManifestUrlsV3(releaseAssembly);
        if (mirrors.Length == 0 && v3Mirrors.Length == 0) return Create(v1, currentVersion, platform, transport);
        try
        {
            Uri? fallback = null;
            if (!string.IsNullOrWhiteSpace(v1))
            {
                fallback = FlutterUpdateManifestVerifier.RequireHttps(v1);
                if (fallback.IsLoopback) throw new InvalidDataException();
            }
            var source = new FlutterInstallerUpdateSource(fallback, mirrors.Length == 0 ? v3Mirrors : mirrors, platform, currentVersion!, ReadTrustedKeys(),
                transport?.Invoke() ?? CreateTransport(),
                readRegion);
            if (v3Mirrors.Length > 0 && dataRoot is not null) source.ConfigureV3(v3Mirrors, ReadTrustedKeysV3(), dataRoot);
            return source;
        }
        catch { return new FixedSource("configuration-invalid"); }
    }

    internal static HttpClientHandler CreateTransport() => new() { AllowAutoRedirect = false, UseCookies = false };

    internal static IApplicationUpdateSource Create(string? url, string? currentVersion, string platform,
        Func<HttpMessageHandler>? transport = null)
    {
        if (string.IsNullOrWhiteSpace(url)) return new FixedSource("channel-unconfigured");
        try
        {
            var uri = FlutterUpdateManifestVerifier.RequireHttps(url);
            if (uri.IsLoopback) throw new InvalidDataException("Release source must not be loopback.");
            return new FlutterInstallerUpdateSource(uri, platform, currentVersion!, ReadTrustedKeys(),
                transport?.Invoke() ?? CreateTransport());
        }
        catch { return new FixedSource("configuration-invalid"); }
    }

    internal static IReadOnlyDictionary<string, string> ReadTrustedKeys()
    {
        var keys = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var name in new[] { "update-signing-public.xml", "update-signing-public-v2.xml" })
        {
            using var stream = typeof(FlutterReleaseUpdateSource).Assembly.GetManifestResourceStream("StarBridge.Updates." + name)
                ?? throw new InvalidDataException("Missing release trust root.");
            using var reader = new StreamReader(stream, Encoding.UTF8);
            var xml = reader.ReadToEnd();
            using var rsa = RSA.Create();
            rsa.FromXmlString(xml);
            if (rsa.KeySize < 2048 || xml.Contains("<D>", StringComparison.Ordinal)) throw new InvalidDataException();
            var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(xml)))[..16].ToLowerInvariant();
            keys.Add(id, xml);
        }
        return keys;
    }

    private sealed class FixedSource(string status) : IApplicationUpdateSource
    {
        public Task<ApplicationUpdateCheck> CheckForUpdateAsync(CancellationToken cancellation = default)
        {
            cancellation.ThrowIfCancellationRequested();
            return Task.FromResult(new ApplicationUpdateCheck(status));
        }
        public void Dispose() { }
    }
}

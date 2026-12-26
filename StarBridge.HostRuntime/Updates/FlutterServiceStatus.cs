using System.Globalization;
using System.Text.Json;
using static StarBridge.HostRuntime.Updates.FlutterServiceNotice;

namespace StarBridge.HostRuntime.Updates;

internal enum RelayFeature { Friends, Organizations, OfficialFleet, Presence, Notifications, ShipImages, Account }
internal enum ServiceMode { Normal, Paused, Retired }
internal enum ServiceEntry { Relay }

internal sealed record ServiceRule(string Feature, string Mode, string Entry);

// A complete snapshot for one installed version. No implicit reset by omission.
// A new entry requires a client release with a reviewed adapter.
internal sealed record FlutterServiceStatus(int SchemaVersion, string Version, long Sequence,
    string IssuedAt, string ExpiresAt, ServiceRule[] Services, string SignatureKeyId, string Signature)
{
    internal const string StatusFile = "StarBridge-flutter-service-status-v1.json";
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    { NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict };

    internal string Payload() => string.Join('\n', new[] {
        "starbridge-flutter-service-status-v1", "1", SignatureKeyId, Version,
        Sequence.ToString(CultureInfo.InvariantCulture), IssuedAt, ExpiresAt,
        Services.Length.ToString(CultureInfo.InvariantCulture) }
        .Concat(Services.SelectMany(s => new[] { s.Feature, s.Mode, s.Entry })));

    internal static FlutterServiceStatus Verify(byte[] bytes, string installed, IReadOnlyDictionary<string,string> keys)
    {
        if (bytes.Length > FlutterInstallerManifestV3.MaximumManifestBytes) throw Invalid();
        using var doc = JsonDocument.Parse(bytes);
        var root = doc.RootElement;
        RequireProperties(root, "schemaVersion", "version", "sequence", "issuedAt", "expiresAt",
            "services", "signatureKeyId", "signature");
        if (root.GetProperty("services").ValueKind != JsonValueKind.Array) throw Invalid();
        foreach (var item in root.GetProperty("services").EnumerateArray())
            RequireProperties(item, "feature", "mode", "entry");
        var value = root.Deserialize<FlutterServiceStatus>(Json) ?? throw Invalid();
        if (value.SchemaVersion != 1 || value.Sequence <= 0 || value.Services.Length > 64 ||
            value.SignatureKeyId is null || !keys.TryGetValue(value.SignatureKeyId, out var key) ||
            value.Signature is not { Length: > 0 and <= 2048 } ||
            FlutterInstallerManifestV3.ParseVersion(value.Version) != ApplicationUpdateVersion.ParseInstalled(installed) ||
            Timestamp(value.IssuedAt) >= Timestamp(value.ExpiresAt)) throw Invalid();
        _ = value.Modes();
        FlutterUpdateSignature.Verify(value.Payload(), value.Signature, key);
        return value;
    }

    internal Dictionary<RelayFeature,ServiceMode> Modes()
    {
        var result = new Dictionary<RelayFeature,ServiceMode>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var rule in Services)
        {
            if (rule.Feature is not { Length: > 0 and <= 48 } || !rule.Feature.All(char.IsAsciiLetterOrDigit) ||
                !seen.Add(rule.Feature) || rule.Entry != JsonNamingPolicy.CamelCase.ConvertName(nameof(ServiceEntry.Relay)))
                throw Invalid();
            var mode = rule.Mode switch {
                "normal" => ServiceMode.Normal, "paused" => ServiceMode.Paused,
                "retired" => ServiceMode.Retired, _ => throw Invalid()
            };
            foreach (var feature in Enum.GetValues<RelayFeature>())
                if (JsonNamingPolicy.CamelCase.ConvertName(feature.ToString()) == rule.Feature)
                    result.Add(feature, mode);
        }
        // Account is optional: older signed files do not carry it and mean "not suspended".
        if (result.Count(p => p.Key != RelayFeature.Account) != Enum.GetValues<RelayFeature>().Length - 1) throw Invalid();
        result.TryAdd(RelayFeature.Account, ServiceMode.Normal);
        return result;
    }

    internal bool Fresh(FlutterServiceStatus? previous, DateTimeOffset now) =>
        Timestamp(IssuedAt) <= now && now < Timestamp(ExpiresAt) &&
        (previous is null || Sequence > previous.Sequence && Timestamp(IssuedAt) >= Timestamp(previous.IssuedAt));

    private static InvalidDataException Invalid() => new("service-status-invalid");
}

internal sealed class ServiceStatusStore(string dataRoot, string installed, IReadOnlyDictionary<string,string> keys)
{
    private string Name => $"service-status-{ApplicationUpdateVersion.ParseInstalled(installed)}.json";
    private string HighestName => "highest-seq-" + Name;

    private FlutterServiceStatus? Read(AutoUpdateDirectory directory, string name)
    {
        using var file = AutoUpdateStore.OpenMetadata(directory, name);
        if (file is null) return null;
        // Directory and file safety checks run outside the content-error boundary.
        var length = file.Stream.Length;
        if (length > FlutterInstallerManifestV3.MaximumManifestBytes) return null;
        var bytes = new byte[length];
        try
        {
            file.Stream.ReadExactly(bytes);
            return FlutterServiceStatus.Verify(bytes, installed, keys);
        }
        catch (Exception error) when (error is EndOfStreamException or JsonException or InvalidDataException
            or System.Security.Cryptography.CryptographicException)
        {
            return null;
        }
    }

    private FlutterServiceStatus? Read(AutoUpdateDirectory directory)
    {
        var primary = Read(directory, Name);
        var highest = Read(directory, HighestName);
        // Both files are independently verified, including installed version and issuedAt.
        return highest is not null && (primary is null || highest.Sequence >= primary.Sequence)
            ? highest : primary;
    }

    // Expiry limits admission, never silently reopens an already closed service.
    internal FlutterServiceStatus? Restore() =>
        // A missing downloads child does not imply missing status metadata.
        (AutoUpdateDirectories.Open(dataRoot, create: false) ??
            AutoUpdateDirectories.Open(dataRoot, create: false, includeDownloads: false)) is { } directories
            ? Read(directories.Root) : null;

    internal async Task<FlutterServiceStatus?> RefreshAsync(HttpClient http, FlutterUpdateMirror[] mirrors,
        bool? domestic, Func<DateTimeOffset> now, CancellationToken token, Action requireCurrent)
    {
        var previous = Restore();
        var bytes = await FlutterServiceNotice.FetchSignedAsync(http, mirrors, domestic,
            FlutterServiceStatus.StatusFile, data =>
                FlutterServiceStatus.Verify(data, installed, keys).Fresh(previous, now()) ? data : null, token);
        if (bytes is null) return previous;
        var candidate = FlutterServiceStatus.Verify(bytes, installed, keys);
        var directory = new AutoUpdateStore(dataRoot).OpenDirectories().Root;
        using var writer = directory.Open("service-status.lock", share: FileShare.None, disposition: AutoUpdateFiles.OpenIf);
        var current = Read(directory);
        var latest = current is null || previous?.Sequence > current.Sequence ? previous : current;
        if (!candidate.Fresh(latest, now())) return latest;
        token.ThrowIfCancellationRequested();
        requireCurrent();
        // Commit the signed high-water mark first. A crash between atomic renames
        // leaves a fully verifiable snapshot, never a bare locally asserted sequence.
        AutoUpdateStore.ReplaceMetadata(directory, HighestName, stream => stream.Write(bytes), _ => { });
        AutoUpdateStore.ReplaceMetadata(directory, Name, stream => stream.Write(bytes), _ => { });
        return candidate;
    }
}

using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

// Independent signed contract. Never extend the shipped v3 installer manifest.
internal sealed record FlutterServiceNotice(int SchemaVersion, string IssuedAt,
    FlutterServiceNoticeEntry[] Notices, string SignatureKeyId, string Signature)
{
    internal const string FileName = "StarBridge-flutter-service-notice-v1.json";
    internal const string SignatureDomain = "starbridge-flutter-service-notice-v1";
    private const string TimestampFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'";
    private static readonly JsonSerializerOptions Json = new(FlutterInstallerManifestV2.Json)
    { NumberHandling = System.Text.Json.Serialization.JsonNumberHandling.Strict };

    internal static DateTimeOffset Timestamp(string value) =>
        DateTimeOffset.TryParseExact(value, TimestampFormat, CultureInfo.InvariantCulture,
            DateTimeStyles.AssumeUniversal, out var parsed) ? parsed : throw new InvalidDataException("notice-invalid");

    internal static FlutterServiceNotice Read(ReadOnlyMemory<byte> bytes)
    {
        if (bytes.Length > FlutterInstallerManifestV3.MaximumManifestBytes) throw new InvalidDataException("notice-invalid");
        using var document = JsonDocument.Parse(bytes);
        var root = document.RootElement;
        RequireProperties(root, "schemaVersion", "issuedAt", "notices", "signatureKeyId", "signature");
        foreach (var entry in root.GetProperty("notices").EnumerateArray())
            RequireProperties(entry, "version", "endOfServiceAt");
        return root.Deserialize<FlutterServiceNotice>(Json) ?? throw new InvalidDataException("notice-invalid");
    }

    internal static void RequireProperties(JsonElement element, params string[] expected)
    {
        if (element.ValueKind != JsonValueKind.Object) throw new InvalidDataException("notice-invalid");
        var names = element.EnumerateObject().Select(p => p.Name).ToArray();
        if (names.Length != expected.Length || !expected.ToHashSet(StringComparer.Ordinal).SetEquals(names))
            throw new InvalidDataException("notice-invalid");
    }

    internal void Verify(IReadOnlyDictionary<string, string> keys)
    {
        if (SchemaVersion != 1 || Notices is null || Notices.Length > 64 ||
            SignatureKeyId is null || !keys.TryGetValue(SignatureKeyId, out var key) ||
            string.IsNullOrEmpty(Signature) || Signature.Length > 2048)
            throw new InvalidDataException("notice-invalid");
        _ = Timestamp(IssuedAt);
        var versions = new HashSet<Version>();
        foreach (var entry in Notices)
        {
            if (entry is null || !versions.Add(FlutterInstallerManifestV3.ParseVersion(entry.Version)))
                throw new InvalidDataException("notice-invalid");
            _ = Timestamp(entry.EndOfServiceAt);
        }
        FlutterUpdateSignature.Verify(BuildPayload(), Signature, key);
    }

    internal string BuildPayload() => string.Join('\n', new[]
        { SignatureDomain, SchemaVersion.ToString(CultureInfo.InvariantCulture), SignatureKeyId, IssuedAt,
            Notices.Length.ToString(CultureInfo.InvariantCulture) }
        .Concat(Notices.OrderBy(n => FlutterInstallerManifestV3.ParseVersion(n.Version))
            .SelectMany(n => new[] { n.Version, n.EndOfServiceAt })));

    internal string PayloadSha256() =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(BuildPayload()))).ToLowerInvariant();

    internal bool IsFresh(AutoUpdatePreferences state, DateTimeOffset now) =>
        Timestamp(IssuedAt) - now <= TimeSpan.FromHours(24) &&
        (state.NoticeIssuedAt is null || Timestamp(IssuedAt) > state.NoticeIssuedAt ||
            Timestamp(IssuedAt) == state.NoticeIssuedAt && PayloadSha256() == state.NoticePayloadSha256);

    internal static async Task<FlutterServiceNotice?> FetchAsync(HttpClient http, FlutterUpdateMirror[] mirrors,
        bool? domestic, IReadOnlyDictionary<string, string> keys, Func<FlutterServiceNotice, bool> accept,
        CancellationToken cancellation) =>
        await FetchSignedAsync(http, mirrors, domestic, FileName, bytes =>
        {
            var notice = Read(bytes);
            notice.Verify(keys);
            return accept(notice) ? notice : null;
        }, cancellation);

    internal static async Task<T?> FetchSignedAsync<T>(HttpClient http, FlutterUpdateMirror[] mirrors,
        bool? domestic, string fileName, Func<byte[], T?> verify, CancellationToken cancellation) where T : class
    {
        foreach (var mirror in FlutterUpdateMirror.Order(mirrors, domestic))
        {
            cancellation.ThrowIfCancellationRequested();
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
                timeout.CancelAfter(TimeSpan.FromSeconds(10));
                // Do not carry installer-manifest query parameters to a different resource.
                var uri = new Uri(new Uri(mirror.Url), fileName);
                using var response = await http.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
                if (!response.IsSuccessStatusCode) continue;
                if (response.Content.Headers.ContentLength is > FlutterInstallerManifestV3.MaximumManifestBytes) continue;
                using var input = await response.Content.ReadAsStreamAsync(timeout.Token);
                using var output = new MemoryStream();
                var buffer = new byte[8192];
                int read;
                while ((read = await input.ReadAsync(buffer, timeout.Token)) > 0)
                {
                    if (output.Length + read > FlutterInstallerManifestV3.MaximumManifestBytes)
                        throw new InvalidDataException("notice-invalid");
                    output.Write(buffer, 0, read);
                }
                if (verify(output.ToArray()) is { } accepted) return accepted;
            }
            catch (Exception error) when (!cancellation.IsCancellationRequested && error is
                HttpRequestException or OperationCanceledException or IOException or InvalidDataException or JsonException or
                CryptographicException or ArgumentException or InvalidOperationException or KeyNotFoundException or FormatException)
            { /* Optional resource: absence or invalid data never fails the update round. */ }
        }
        cancellation.ThrowIfCancellationRequested();
        return null;
    }
}

internal sealed record FlutterServiceNoticeEntry(string Version, string EndOfServiceAt);

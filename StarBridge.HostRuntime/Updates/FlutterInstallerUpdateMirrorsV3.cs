using System.Net;
using System.Security.Cryptography;
using System.Text.Json;

namespace StarBridge.HostRuntime.Updates;

internal static class FlutterInstallerUpdateMirrorsV3
{
    internal sealed record ReadResult(FlutterInstallerManifestV3? Manifest, IReadOnlyList<string> Diagnostics,
        byte[]? ManifestBytes = null);

    internal static async Task<ReadResult> ReadV3Async(HttpClient http, FlutterUpdateMirror[] mirrors, bool? domestic,
        string platform, IReadOnlyDictionary<string, string> keys, CancellationToken cancellation = default,
        TimeSpan? mirrorTimeout = null, Func<FlutterInstallerManifestV3, bool>? accept = null)
    {
        var diagnostics = new List<string>();
        var ordered = FlutterUpdateMirror.Order(mirrors, domestic);
        for (var i = 0; i < ordered.Length; i++)
        {
            cancellation.ThrowIfCancellationRequested();
            FlutterInstallerManifestV3 manifest;
            byte[] bytes;
            try
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
                timeout.CancelAfter(mirrorTimeout ?? UpdateTimeBudget.ManifestAttempt);
                using var response = await http.GetAsync(new Uri(ordered[i].Url), HttpCompletionOption.ResponseHeadersRead, timeout.Token);
                if (response.StatusCode is HttpStatusCode.NotFound or HttpStatusCode.MethodNotAllowed)
                {
                    diagnostics.Add($"manifest={i + 1} result=manifest-absent");
                    continue;
                }
                if (response.StatusCode != HttpStatusCode.OK) throw new HttpRequestException();
                if (response.Content.Headers.ContentLength is > FlutterInstallerManifestV3.MaximumManifestBytes)
                    throw new InvalidDataException();
                using var input = await response.Content.ReadAsStreamAsync(timeout.Token);
                using var output = new MemoryStream();
                var buffer = new byte[8192];
                int read;
                while ((read = await input.ReadAsync(buffer, timeout.Token)) > 0)
                {
                    if (output.Length + read > FlutterInstallerManifestV3.MaximumManifestBytes) throw new InvalidDataException();
                    output.Write(buffer, 0, read);
                }
                bytes = output.ToArray();
                manifest = FlutterInstallerManifestV3.Read(bytes);
                manifest.Verify(platform, keys);
                cancellation.ThrowIfCancellationRequested();
            }
            catch (Exception error) when (!cancellation.IsCancellationRequested && error is
                HttpRequestException or OperationCanceledException or InvalidDataException or IOException or JsonException
                or CryptographicException or ArgumentException or InvalidOperationException or KeyNotFoundException or FormatException)
            {
                var result = error switch
                {
                    OperationCanceledException => "manifest-timeout",
                    HttpRequestException => "manifest-download-failed",
                    _ => "manifest-verification-failed"
                };
                diagnostics.Add($"manifest={i + 1} result={result}");
                continue;
            }
            if (accept?.Invoke(manifest) == false)
            {
                diagnostics.Add($"manifest={i + 1} result=verified-rejected");
                continue;
            }
            diagnostics.Add($"manifest={i + 1} result=verified");
            return new(manifest, diagnostics, bytes);
        }
        cancellation.ThrowIfCancellationRequested();
        return new(null, diagnostics);
    }
}

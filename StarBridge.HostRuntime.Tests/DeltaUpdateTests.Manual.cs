using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Updates;

internal static partial class DeltaUpdateTests
{
    private static async Task ManualChannelAndReplay()
    {
        using var f = new Fixture();
        var stable = f.Full with { DownloadUrls = [new("jp", "https://example.invalid/full.exe")] };
        var testBytes = Encoding.UTF8.GetBytes("different test package");
        var test = stable with { Version = "0.7.4.4", DownloadUrls = [new("jp", "https://example.invalid/test.exe")],
            DownloadSha256 = Hash(testBytes), DownloadBytes = testBytes.Length };
        var issued = DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.AddMinutes(-2).ToUnixTimeSeconds());
        FlutterInstallerManifestV3 Sign(DateTimeOffset time, FlutterUpdateChannelRelease? preview) {
            var value = new FlutterInstallerManifestV3(3, "flutter", "windows-x64", "inno-setup",
                time.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture), new(stable, preview), [], f.Keys.Keys.Single(), "");
            return value with { Signature = Convert.ToBase64String(f.Rsa.SignData(Encoding.UTF8.GetBytes(value.BuildPayload()),
                HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };
        }
        var manifest = Sign(issued, test);
        var offline = false;
        var packageRequests = 0;
        FlutterInstallerUpdateSource Source() => new FlutterInstallerUpdateSource(new Uri("https://example.invalid/v1.json"),
            "windows-x64", "0.7.4.1", f.Keys, new Wire((request, _) => {
                var path = request.RequestUri!.AbsolutePath;
                if (offline) throw new HttpRequestException("offline fixture");
                if (path == "/v3.json") return Task.FromResult(Ok(JsonSerializer.SerializeToUtf8Bytes(manifest, Json)));
                if (path is "/full.exe" or "/test.exe") {
                    packageRequests++;
                    return Task.FromResult(Ok(path == "/full.exe" ? f.FullBytes : testBytes));
                }
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            })).ConfigureV3([new("jp", "https://example.invalid/v3.json")], f.Keys, f.Data);
        f.Store.UpdateState(s => s with { Enabled = false, TestChannel = true });
        using var source = Source();
        Check((await source.CheckForUpdateAsync()).Version == test.Version, "manual test offer with automatic updates disabled");
        var state = new AutoUpdateStore(f.Data).ReadStateForCheck();
        Check(state.LastSeenIssuedAt == manifest.ReadIssuedAt() && state.LastSeenPayloadSha256 == manifest.PayloadSha256(),
            "manual persists shared v3 replay watermark and payload digest");
        var workspace = Path.Combine(f.Root, "channel-prepared"); Directory.CreateDirectory(workspace);
        using var download = await source.DownloadAsync(workspace, test.Version, (_, _, _) => Task.CompletedTask);
        using var current = Process.GetCurrentProcess();
        var registration = new InstalledUpdateRegistration(f.Install, "0.7.4.1", "fake", "fake");
        using var installation = new FlutterInstalledUpdateInstallation(source, registration, current, f.Data);
        typeof(FlutterInstalledUpdateInstallation).GetField("_download", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(installation, download);
        var plan = installation.CreatePlan(current, download.Path);
        var signed = JsonSerializer.SerializeToElement(download.SignedManifest);
        var verified = InstalledUpdateWindowsOperations.VerifySignedManifest(signed, f.Keys, plan.TestChannel);
        Check(plan.TestChannel && verified.Manifest.Version == download.Version &&
            verified.Manifest.DownloadSha256 == Hash(File.ReadAllBytes(download.Path)), "manual test package survives handoff plan and helper verification");
        var readyFile = Hash(testBytes) + ".exe";
        var downloads = f.Store.OpenDirectories().Downloads;
        File.WriteAllBytes(Path.Combine(downloads.Path, readyFile), testBytes);
        var ready = new AutoUpdateReady(test.Version, Hash(testBytes), testBytes.Length, readyFile,
            Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(manifest, Json)), DateTimeOffset.UtcNow);
        using (var package = downloads.Open(readyFile)!) f.Store.WriteReady(ready, package);
        ready = f.Store.ReadReady()!;
        var enabledState = f.Store.UpdateState(s => s with { Enabled = true });
        Check(SilentUpdatePolicy.RequireReady(ready, enabledState, "0.7.4.1", f.Keys, DateTimeOffset.UtcNow).DownloadSha256 == test.DownloadSha256,
            "silent path accepts matching test ready");
        f.Store.UpdateState(s => s with { TestChannel = false });
        Check(f.Store.ReadReady() is null, "switching off test channel revokes old ready");
        Reject(() => SilentUpdatePolicy.RequireReady(ready, f.Store.ReadStateForCheck(), "0.7.4.1", f.Keys, DateTimeOffset.UtcNow),
            "silent cannot install old test ready as stable");
        f.Store.UpdateState(s => s with { TestChannel = true });
        Reject(() => SilentUpdatePolicy.RequireReady(ready, f.Store.ReadStateForCheck(), "0.7.4.1", f.Keys, DateTimeOffset.UtcNow),
            "switching back does not revive old ready");
        f.Store.UpdateState(s => s with { Enabled = false, TestChannel = false });
        Reject(() => source.RequireCurrentChannel(download), "prepared manual test package rejected after channel switch");
        var before = packageRequests;
        try { using var stale = await source.DownloadAsync(workspace, test.Version, (_, _, _) => Task.CompletedTask); throw new Exception("stale channel downloaded"); }
        catch (InvalidOperationException) { Check(packageRequests == before, "channel switch rejected before package request"); }
        Check((await source.CheckForUpdateAsync()).Version == stable.Version, "manual stable selection after switch");
        using (var stableDownload = await source.DownloadAsync(workspace, stable.Version, (_, _, _) => Task.CompletedTask))
            Check(!stableDownload.TestChannel, "manual stable download channel");
        f.Store.UpdateState(s => s with { TestChannel = true });
        manifest = Sign(issued.AddSeconds(1), null);
        Check((await source.CheckForUpdateAsync()).Version == stable.Version, "missing test offer falls back to stable");
        using (var fallback = await source.DownloadAsync(workspace, stable.Version, (_, _, _) => Task.CompletedTask)) {
            Check(!fallback.TestChannel, "fallback package records actual stable channel");
            source.RequireCurrentChannel(fallback);
        }
        using var reopened = Source();
        Check((await reopened.CheckForUpdateAsync()).Status == "available", "same timestamp and payload accepted after reopen");
        manifest = Sign(issued.AddSeconds(1), test);
        Check((await reopened.CheckForUpdateAsync()).Status != "available", "same timestamp changed payload rejected after reopen");
        manifest = Sign(issued, test);
        Check((await reopened.CheckForUpdateAsync()).Status != "available", "older signed manual manifest rejected after reopen");
        manifest = Sign(issued.AddSeconds(2), test);
        var root = f.Store.OpenDirectories().Root;
        using (AutoUpdateStore.LockMetadata(root))
            Check((await reopened.CheckForUpdateAsync()).Status == "available", "manual check survives watermark write sharing failure");
        offline = true;
        using (AutoUpdateStore.LockMetadata(root)) {
            try { await reopened.CheckForUpdateAsync(); }
            catch (HttpRequestException) { }
            Check(f.Store.ReadStateForCheck().LastSeenIssuedAt == issued.AddSeconds(1), "offline check does not attempt to advance watermark");
        }
    }
}

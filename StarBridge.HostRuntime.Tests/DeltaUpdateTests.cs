using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StarBridge.HostRuntime.Updates;
using StarBridge.HostRuntime.Lifecycle;
using StarBridge.HostRuntime.Presence;

internal static partial class DeltaUpdateTests
{
    private static int _passed;
    private static readonly JsonSerializerOptions Json = new(FlutterInstallerManifestV2.Json) { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull };
    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception(name);
        _passed++; Console.WriteLine("PASS DELTA " + name);
    }
    private static void Reject(Action action, string name)
    {
        try { action(); } catch (Exception e) when (FlutterDeltaUpdates.OptionalFailure(e)) { Check(true, name); return; }
        throw new Exception("Accepted: " + name);
    }
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    private static byte[] Bytes(FlutterDeltaManifest value) => JsonSerializer.SerializeToUtf8Bytes(value, Json);
    private sealed class Wire(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) => send(request, cancellationToken);
    }
    private static HttpResponseMessage Ok(byte[] bytes) => new(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
    private sealed class Fixture : IDisposable
    {
        internal readonly string Root = Path.Combine(Path.GetTempPath(), "delta-tests-" + Guid.NewGuid().ToString("N"));
        internal string Install => Path.Combine(Root, "install");
        internal string Data => Path.Combine(Root, "data");
        internal readonly RSA Rsa = RSA.Create(2048);
        internal readonly byte[] FullBytes = Encoding.UTF8.GetBytes("complete package");
        internal readonly byte[] PatchBytes = Encoding.UTF8.GetBytes("patch");
        internal IReadOnlyDictionary<string, string> Keys { get; }
        internal FlutterUpdateChannelRelease Full { get; }
        internal AutoUpdateStore Store { get; }
        internal FlutterDeltaManifest Delta { get; set; }
        internal Fixture()
        {
            Directory.CreateDirectory(Install);
            File.WriteAllText(Path.Combine(Install, "file.txt"), "中文基准", new UTF8Encoding(false));
            var publicXml = Rsa.ToXmlString(false);
            var id = Hash(Encoding.UTF8.GetBytes(publicXml))[..16];
            Keys = new Dictionary<string, string> { [id] = publicXml };
            Full = new("0.7.4.3", [new("jp", "https://offline.invalid/full.exe")], Hash(FullBytes), FullBytes.Length, "notes", 100, "0.7.4", false);
            Store = new(Data, _ => { }); Store.UpdateState(s => s);
            var baseline = FlutterDeltaInventory.Digest([new("file.txt", new FileInfo(Path.Combine(Install, "file.txt")).Length,
                Hash(File.ReadAllBytes(Path.Combine(Install, "file.txt"))))]);
            Delta = Sign(new(1, DateTimeOffset.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture), Full.Version,
                Full.DownloadSha256, [new("0.7.4.2", [new("jp", "https://offline.invalid/patch.exe")], Hash(PatchBytes), PatchBytes.Length, baseline)], id, "placeholder"));
        }
        internal FlutterDeltaManifest Sign(FlutterDeltaManifest value, string? payload = null) => value with
        {
            Signature = Convert.ToBase64String(Rsa.SignData(Encoding.UTF8.GetBytes(payload ?? value.BuildPayload()), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1))
        };
        public void Dispose() { Rsa.Dispose(); Directory.Delete(Root, true); }
    }

    internal static async Task Verify()
    {
        _passed = 0;
        try
        {
            SignatureCases();
            CrossLanguage();
            await OptionalManifest();
            await Selection();
            await Downloads();
            await ResumePatch();
            await ReadyGuards();
            await ManualAndBackgroundContract();
            await ReadyIsKeptWhenLaterCheckStepFails();
            await ManualChannelAndReplay();
            Console.WriteLine($"SUMMARY DELTA passed={_passed} failed=0");
        }
        catch { Console.WriteLine($"SUMMARY DELTA passed={_passed} failed=1"); throw; }
    }

    private static void SignatureCases()
    {
        using var f = new Fixture();
        var now = DateTimeOffset.UtcNow;
        var original = f.Delta;
        FlutterDeltaManifest.Read(Bytes(original)).Verify(f.Full, f.Keys, now);
        Check(true, "signed round trip");
        Reject(() => (original with { FullPackageSha256 = new string('a', 64) }).Verify(f.Full, f.Keys, now), "target full SHA mismatch");
        Reject(() => (original with { ToVersion = "0.7.5" }).Verify(f.Full, f.Keys, now), "target version mismatch");
        Reject(() => f.Sign(original, original.BuildPayload().Replace(FlutterDeltaManifest.Domain, "another-domain")).Verify(f.Full, f.Keys, now), "wrong domain");
        Reject(() => (original with { Patches = [original.Patches[0] with { DownloadBytes = 77 }] }).Verify(f.Full, f.Keys, now), "tampered patch signature");
        Reject(() => original.Verify(f.Full, new Dictionary<string, string>(), now), "unknown public key");
        Reject(() => f.Sign(original with { IssuedAt = now.AddDays(-8).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") }).Verify(f.Full, f.Keys, now), "expired delta");
        Reject(() => f.Sign(original with { IssuedAt = now.AddMinutes(6).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") }).Verify(f.Full, f.Keys, now), "future delta");
        Reject(() => original.Verify(f.Full, f.Keys, now, original.Timestamp().AddSeconds(1)), "issuedAt rollback");
        Reject(() => original.Verify(f.Full, f.Keys, now, original.Timestamp(), new string('a', 64)), "same time different payload");
        var json = Encoding.UTF8.GetString(Bytes(original));
        foreach (var bad in new[] {
            json.Insert(1, "\"extra\":true,"), json.Insert(1, "\"schemaVersion\":1,"),
            json.Replace("\"downloadBytes\":5", "\"downloadBytes\":\"5\""),
            json.Replace("\"downloadBytes\":5", "\"downloadBytes\":5.0"),
            json.Replace("\"downloadBytes\":5", "\"downloadBytes\":1073741825"),
            json.Replace("\"downloadBytes\":5", "\"downloadBytes\":null"),
            json.Replace("\"fromVersion\":", "\"extra\":0,\"fromVersion\":"),
            json.Replace("\"region\":", "\"region\":\"jp\",\"region\":"),
            json.Replace("https://offline.invalid/patch.exe", "https://offline.invalid/%3cpatch.exe"),
            json.Replace("https://offline.invalid/patch.exe", "http://offline.invalid/patch.exe"),
            json.Replace("https://offline.invalid/patch.exe", "https://user@example.invalid/patch.exe"),
            json.Replace("https://offline.invalid/patch.exe", "https://offline.invalid/patch.exe#frag"),
            json.Replace("https://offline.invalid/patch.exe", "https://127.0.0.1/patch.exe"),
            json.Replace("\"fromVersion\":\"0.7.4.2\"", "\"fromVersion\":\"0.7.4.3\"") })
            Reject(() => FlutterDeltaManifest.Read(Encoding.UTF8.GetBytes(bad)), "strict JSON " + _passed);
        Reject(() => FlutterDeltaManifest.Read(new byte[65537]), "manifest byte bound");
        Reject(() => FlutterDeltaManifest.Read(Bytes(original with { Patches = [original.Patches[0], original.Patches[0]] })), "duplicate baseline");
        Reject(() => FlutterDeltaManifest.Read(Bytes(original with { Patches = [] })), "empty patch list");
        Reject(() => FlutterDeltaManifest.Read(Bytes(original with { Patches = Enumerable.Repeat(original.Patches[0], 4).ToArray() })), "too many patches");
    }

    private static async Task OptionalManifest()
    {
        using var f = new Fixture();
        var requests = new List<string>();
        byte[] data = Bytes(f.Delta);
        var status = HttpStatusCode.OK;
        using var http = new HttpClient(new Wire((r, _) => { requests.Add(r.RequestUri!.AbsoluteUri); return Task.FromResult(new HttpResponseMessage(status) { Content = new ByteArrayContent(data) }); }));
        var client = new FlutterDeltaUpdates(f.Store, http, f.Keys);
        var mirrors = new[] { new FlutterUpdateMirror("jp", "https://offline.invalid/downloads/v3.json") };
        Check(await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is not null, "optional delta accepted");
        Check(requests.Single() == "https://offline.invalid/downloads/StarBridge-flutter-delta-v1.json", "same v3 directory and route");
        Check(f.Store.ReadState().LastDeltaIssuedAt == f.Delta.Timestamp(), "persistent delta watermark");
        status = HttpStatusCode.NotFound;
        Check(await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is null, "404 yields full");
        status = HttpStatusCode.OK; data = Encoding.UTF8.GetBytes("{}");
        Check(await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is null, "bad JSON yields full");
        data = Bytes(f.Delta with { Signature = "AAAA" });
        Check(await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is null, "bad signature yields full");
        data = Bytes(f.Sign(f.Delta with { IssuedAt = f.Delta.Timestamp().AddSeconds(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") }));
        var reopened = new FlutterDeltaUpdates(new AutoUpdateStore(f.Data, _ => { }), http, f.Keys);
        Check(await reopened.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is null, "replay after reopen yields full");
        data = new byte[65537];
        Check(await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, default) is null, "oversize yields full");
        using var cancelled = new CancellationTokenSource(); cancelled.Cancel();
        try { await client.ReadAsync(f.Full, mirrors, false, DateTimeOffset.UtcNow, cancelled.Token); throw new Exception("ignored cancellation"); }
        catch (OperationCanceledException) { Check(true, "fetch cancellation preserved"); }
    }

    private static async Task Selection()
    {
        using var f = new Fixture();
        using var http = new HttpClient(new Wire((_, _) => throw new Exception("selection must not fetch")));
        var client = new FlutterDeltaUpdates(f.Store, http, f.Keys);
        Task<DeltaPackage> Select(FlutterDeltaManifest? delta, string version = "0.7.4.2", long free = long.MaxValue, bool capable = true) =>
            client.SelectAsync(f.Full, delta, version, f.Install, () => free, default, capable);
        Check((await Select(f.Delta)).Patch is not null, "matching baseline selects patch");
        Check((await Select(f.Delta, capable: false)).Patch is null, "current helper selects full");
        Check(FlutterDeltaUpdates.HelperSupportsPatches, "helper applies patches since D3");
        Check((await Select(null)).Patch is null, "missing manifest selects full");
        Check((await Select(f.Delta, "0.7.4.1")).Patch is null, "missing fromVersion selects full");
        Check((await Select(f.Delta, free: 0)).Patch is null, "insufficient copy plus download disk selects full");
        Check((await Select(f.Sign(f.Delta with { FullPackageSha256 = new string('a', 64) }))).Patch is null, "mismatched signed target selects full");
        Directory.CreateDirectory(Path.Combine(f.Install, "_starbridge"));
        File.WriteAllText(Path.Combine(f.Install, "_starbridge", "payload-files-v1.json"), "metadata");
        File.WriteAllText(Path.Combine(f.Install, "unins000.exe"), "Inno");
        Check((await Select(f.Delta)).Patch is not null, "metadata and Inno excluded");
        foreach (var name in new[] { "launch-health.json.123.tmp", "LAUNCH-HEALTH.JSON.4294967295.TMP" })
        {
            var temporary = Path.Combine(f.Install, name);
            File.WriteAllText(temporary, "interrupted runner write");
            Check((await Select(f.Delta)).Patch is not null, "runner temp excluded from selection " + name);
            Check((await new FlutterDeltaInventory().ReadAsync(f.Install, "0.7.4.3", default)).Sha256 == f.Delta.Patches[0].FromFilesSha256,
                "runner temp excluded from post-install digest " + name);
            File.Delete(temporary);
        }
        foreach (var name in new[] { "launch-health.json.tmp", "launch-health.json.12x.tmp", "launch-health.json.123.tmp.extra", "nested/launch-health.json.123.tmp" })
        {
            var unexpected = Path.Combine(f.Install, name);
            Directory.CreateDirectory(Path.GetDirectoryName(unexpected)!);
            File.WriteAllText(unexpected, "payload");
            Check((await Select(f.Delta)).Patch is null, "similar temp name remains payload " + name);
            File.Delete(unexpected);
        }
        var payloadBytes = new FileInfo(Path.Combine(f.Install, "file.txt")).Length;
        Check((await Select(f.Delta, free: AutoUpdateDownloader.DiskReserve + f.PatchBytes.Length + payloadBytes)).Patch is null,
            "disk copy includes excluded metadata and Inno bytes");
        File.WriteAllText(Path.Combine(f.Install, "extra.bin"), "extra");
        Check((await Select(f.Delta)).Patch is null, "extra payload selects full and cache invalidated");
        File.Delete(Path.Combine(f.Install, "extra.bin"));
        File.WriteAllText(Path.Combine(f.Install, "file.txt"), "changed");
        Check((await Select(f.Delta)).Patch is null, "modified payload selects full");
        File.Delete(Path.Combine(f.Install, "file.txt"));
        Check((await Select(f.Delta)).Patch is null, "missing payload selects full");
        f.Store.MarkPatchFailed(f.Full.Version);
        Check(new AutoUpdateStore(f.Data).ReadState().PatchFailedVersions.Contains(f.Full.Version), "patch failure persisted across sessions");
        Check((await Select(f.Delta)).Patch is null, "failed target selects full");
        using var cancel = new CancellationTokenSource(); cancel.Cancel();
        try { await new FlutterDeltaInventory().ReadAsync(f.Install, "0.7.4.2", cancel.Token); throw new Exception("ignored cancellation"); }
        catch (OperationCanceledException) { Check(true, "background hash cancellable"); }
        await ReparseSelection();
    }

    private static async Task ReparseSelection()
    {
        using var f = new Fixture();
        // Junctions require no symlink privilege. mklink only touches this temporary tree.
        var link = Path.Combine(f.Install, "redirect");
        var target = Path.Combine(f.Root, "target"); Directory.CreateDirectory(target);
        var start = new ProcessStartInfo("cmd.exe") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
        start.ArgumentList.Add("/d"); start.ArgumentList.Add("/c"); start.ArgumentList.Add("mklink"); start.ArgumentList.Add("/J"); start.ArgumentList.Add(link); start.ArgumentList.Add(target);
        using var process = Process.Start(start)!;
        Console.WriteLine("STARTED_JUNCTION_PID=" + process.Id);
        await process.WaitForExitAsync();
        if (process.ExitCode != 0) throw new IOException("temporary junction creation failed");
        try
        {
            using var http = new HttpClient();
            var client = new FlutterDeltaUpdates(f.Store, http, f.Keys);
            Check((await client.SelectAsync(f.Full, f.Delta, "0.7.4.2", f.Install, () => long.MaxValue, default, true)).Patch is null, "reparse point selects full without traversal");
        }
        finally { Directory.Delete(link); }
    }

    private static async Task Downloads()
    {
        foreach (var mode in new[] { "good", "hash", "size", "publisher", "http" })
        {
            using var f = new Fixture();
            var paths = new List<string>();
            var publisher = new List<string>();
            using var http = new HttpClient(new Wire((request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath; paths.Add(path);
                return Task.FromResult(path == "/full.exe" ? Ok(f.FullBytes) : mode switch
                {
                    "http" => new HttpResponseMessage(HttpStatusCode.NotFound),
                    "size" => Ok([1, 2]), "hash" => Ok(Encoding.UTF8.GetBytes("wrong")), _ => Ok(f.PatchBytes)
                });
            }));
            var downloader = new AutoUpdateDownloader(f.Store, http, (path, _, _) =>
            {
                var sha = Hash(File.ReadAllBytes(path)); publisher.Add(sha);
                if (mode == "publisher" && sha == Hash(f.PatchBytes)) throw new CryptographicException();
                return Task.CompletedTask;
            }, _ => { });
            var client = new FlutterDeltaUpdates(f.Store, http, f.Keys);
            var selection = await client.SelectAsync(f.Full, f.Delta, "0.7.4.2", f.Install, () => long.MaxValue, default, true);
            long total = 0;
            using var prepared = await client.PrepareAsync(downloader, selection, f.Full, false, () => long.MaxValue, _ => { }, default, selected => total = selected.DownloadBytes);
            Check(prepared.Selection.Patch is not null == (mode == "good"), mode + " chooses expected final package");
            Check(Hash(File.ReadAllBytes(prepared.File.Path)) == Hash(mode == "good" ? f.PatchBytes : f.FullBytes), mode + " verifies final SHA");
            Check(paths.SequenceEqual(mode == "good" ? new[] { "/patch.exe" } : ["/patch.exe", "/full.exe"]), mode + " same-round full fallback");
            Check(publisher.Contains(Hash(mode == "good" ? f.PatchBytes : f.FullBytes)), mode + " publisher verified");
            Check(f.Store.ReadState().PatchFailedVersions.Contains(f.Full.Version) == (mode != "good"), mode + " failure memory");
            Check(total == (mode == "good" ? f.PatchBytes.Length : f.FullBytes.Length), mode + " reports actual download size");
        }
    }

    private static async Task ReadyGuards()
    {
        using var f = new Fixture();
        var patch = new DeltaReady("0.7.4.2", f.Delta.Patches[0].FromFilesSha256, f.Full.DownloadSha256, Convert.ToBase64String(Bytes(f.Delta)));
        var ready = new AutoUpdateReady(f.Full.Version, Hash(f.PatchBytes), f.PatchBytes.Length, Hash(f.PatchBytes) + ".exe", "", DateTimeOffset.UtcNow, Patch: patch);
        Check(InstalledDeltaPatch.Verify(patch, f.Full, "0.7.4.2", f.Keys, DateTimeOffset.UtcNow).DownloadSha256 == Hash(f.PatchBytes),
            "helper binds patch to signed delta and full v3 target");
        Reject(() => InstalledDeltaPatch.Verify(patch with { FromFilesSha256 = new string('a', 64) }, f.Full, "0.7.4.2", f.Keys, DateTimeOffset.UtcNow),
            "helper refuses altered baseline metadata");
        Reject(() => InstalledDeltaPatch.Verify(patch with { PayloadInventoryPath = "../other.json" }, f.Full, "0.7.4.2", f.Keys, DateTimeOffset.UtcNow),
            "helper refuses altered inventory path");
        Reject(() => InstalledDeltaPatch.Verify(patch with { VerifyAllPayloadFiles = false }, f.Full, "0.7.4.2", f.Keys, DateTimeOffset.UtcNow),
            "helper requires full payload verification");
        Reject(() => SilentUpdatePolicy.RequireReady(ready, new(), "0.7.4.2", f.Keys, DateTimeOffset.UtcNow), "silent rejects patch ready before package access");
        var old = JsonSerializer.Deserialize<AutoUpdateReady>("{\"version\":\"0.7.4.3\",\"sha256\":\"a\",\"bytes\":1,\"fileName\":\"a.exe\",\"manifestBase64\":\"e30=\",\"preparedAt\":\"2026-12-10T00:00:00Z\"}", Json);
        Check(old is { Patch: null }, "old ready shape defaults to full");
        var signed = new FlutterInstallerManifestV3(3, "flutter", "windows-x64", "inno-setup", f.Delta.IssuedAt,
            new(f.Full, null), [], f.Keys.Keys.Single(), "placeholder");
        var manifestBytes = JsonSerializer.SerializeToUtf8Bytes(signed, Json);
        ready = ready with { ManifestBase64 = Convert.ToBase64String(manifestBytes) };
        var directory = f.Store.OpenDirectories().Downloads;
        File.WriteAllBytes(Path.Combine(directory.Path, ready.FileName), f.PatchBytes);
        using (var package = directory.Open(ready.FileName)!) f.Store.WriteReady(ready, package);
        Check(f.Store.ReadReady()?.Patch == patch, "patch ready metadata survives actual store round trip");
        f.Store.AcceptManifest(signed.ReadIssuedAt(), signed.PayloadSha256(), f.Full);
        Check(f.Store.ReadReady()?.Patch == patch, "same v3 preserves matching patch ready");
        f.Store.MarkPatchFailed(f.Full.Version);
        Check(f.Store.ReadReady() is null, "failed patch ready cannot be reused");
        f.Store.RevokeReady(f.Full);
        Check(f.Store.ReadReady() is null, "v3 revocation clears patch ready");
        using var source = new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/v1.json"), "windows-x64", "0.7.4.2", f.Keys,
            new Wire((_, _) => throw new Exception("manual guard must not fetch")));
        using var lease = new FileStream(Path.Combine(f.Root, "patch.exe"), FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read);
        var common = new FlutterInstallerUpdateSource.Manifest("flutter", "windows-x64", "inno-setup", f.Full.Version, "https://offline.invalid/patch.exe", Hash(f.PatchBytes), "", "", "");
        using var download = new VerifiedInstallerDownload(lease.Name, common, lease) { Patch = patch };
        using var current = Process.GetCurrentProcess();
        var registration = new InstalledUpdateRegistration(f.Install, "0.7.4.1", "fake", "fake");
        using var installation = new FlutterInstalledUpdateInstallation(source, registration, current, f.Data, () => throw new Exception("must reject before registration"));
        typeof(FlutterInstalledUpdateInstallation).GetField("_download", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(installation, download);
        var task = (Task)typeof(FlutterInstalledUpdateInstallation).GetMethod("HandoffAsync", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(installation, [lease.Name, CancellationToken.None])!;
        try { await task; throw new Exception("manual patch ran"); }
        catch (InvalidDataException error) when (error.Message == "delta-helper-unsupported") { Check(true, "actual manual handoff rejects patch before registration/helper"); }
    }

    private static async Task ManualAndBackgroundContract()
    {
        using var f = new Fixture();
        var v3 = new FlutterInstallerManifestV3(3, "flutter", "windows-x64", "inno-setup", f.Delta.IssuedAt, new(f.Full, null), [], f.Keys.Keys.Single(), "");
        v3 = v3 with { Signature = Convert.ToBase64String(f.Rsa.SignData(Encoding.UTF8.GetBytes(v3.BuildPayload()), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };
        var paths = new List<string>();
        using var source = new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/v1.json"), "windows-x64", "0.7.4.1", f.Keys,
            new Wire((request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath; paths.Add(path);
                return Task.FromResult(path switch
                {
                    "/v3.json" => Ok(JsonSerializer.SerializeToUtf8Bytes(v3, Json)),
                    "/StarBridge-flutter-delta-v1.json" => Ok(Bytes(f.Delta)),
                    "/full.exe" => Ok(f.FullBytes), _ => throw new Exception("unexpected route " + path)
                });
            })).ConfigureV3([new("jp", "https://offline.invalid/v3.json")], f.Keys, f.Data);
        Check((await source.CheckForUpdateAsync()).Status == "available", "manual accepts verified v3");
        var workspace = Path.Combine(f.Root, "prepared"); Directory.CreateDirectory(workspace);
        using var download = await source.DownloadAsync(workspace, f.Full.Version, (_, _, _) => Task.CompletedTask);
        Check(download.Patch is null && Hash(File.ReadAllBytes(download.Path)) == f.Full.DownloadSha256, "manual uses full with older helper");
        Check(paths.Contains("/StarBridge-flutter-delta-v1.json") && !paths.Contains("/patch.exe"), "manual shares delta discovery with older helper guard");
        var backgroundPaths = new List<string>();
        var trace = new List<string>();
        var settled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        await using var scheduler = new AutoUpdateScheduler(f.Data, "0.7.4.1", "windows-x64", [new("jp", "https://offline.invalid/v3.json")],
            f.Keys, new DeviceNetworkAdmission(() => true), new Wire((request, _) =>
            {
                backgroundPaths.Add(request.RequestUri!.AbsolutePath);
                return Task.FromResult(request.RequestUri.AbsolutePath == "/v3.json" ? Ok(JsonSerializer.SerializeToUtf8Bytes(v3, Json)) : Ok(Bytes(f.Delta)));
            }), new Wire((request, _) => { backgroundPaths.Add(request.RequestUri!.AbsolutePath); return Task.FromResult(Ok(f.FullBytes)); }),
            _ => new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/legacy.json"), "windows-x64", "0.7.4.1", f.Keys,
                new Wire((_, _) => throw new Exception("unexpected legacy fallback"))), () => false, () => GameNetworkObservation.NotRunning,
            () => long.MaxValue, (_, _, _) => Task.CompletedTask, diagnostic: line => { lock (trace) trace.Add(line); }, markCurrentBlocked: _ => { });
        scheduler.Changed += snapshot =>
        {
            lock (trace) trace.Add("state=" + snapshot.State);
            if (snapshot.State is "ready" or "failed" or "idle" or "lowDisk") settled.TrySetResult();
        };
        // Wait on the scheduler's own completion signals (state change, then the transfer task); a loaded machine only makes them later.
        await scheduler.CheckOnceAsync(); await scheduler.WaitForDownloadAsync();
        await settled.Task.WaitAsync(TimeSpan.FromMinutes(5));
        Check(scheduler.Snapshot.State == "ready" && f.Store.ReadReady() is { Patch: null, Sha256: var sha } && sha == f.Full.DownloadSha256,
            scheduler.Snapshot.State == "ready" ? "background and manual choose same full bytes" : "background and manual choose same full bytes; trace: " + string.Join(" | ", trace.ToArray()));
        Check(backgroundPaths.Contains("/StarBridge-flutter-delta-v1.json") && !backgroundPaths.Contains("/patch.exe"), "background discovers same delta and honors helper guard");
    }

    // The package is already verified and stored (state ready) when a later step of the same check round fails.
    // That must not turn a finished download into "failed": the next round would download it again.
    private static async Task ReadyIsKeptWhenLaterCheckStepFails()
    {
        using var f = new Fixture();
        var v3 = new FlutterInstallerManifestV3(3, "flutter", "windows-x64", "inno-setup", f.Delta.IssuedAt, new(f.Full, null), [], f.Keys.Keys.Single(), "");
        v3 = v3 with { Signature = Convert.ToBase64String(f.Rsa.SignData(Encoding.UTF8.GetBytes(v3.BuildPayload()), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) };
        var trace = new List<string>();
        AutoUpdateScheduler? scheduler = null;
        await using var owner = scheduler = new AutoUpdateScheduler(f.Data, "0.7.4.1", "windows-x64", [new("jp", "https://offline.invalid/v3.json")],
            f.Keys, new DeviceNetworkAdmission(() => true), new Wire(async (request, _) =>
            {
                var path = request.RequestUri!.AbsolutePath;
                if (path == "/v3.json") return Ok(JsonSerializer.SerializeToUtf8Bytes(v3, Json));
                if (path.EndsWith(FlutterServiceNotice.FileName, StringComparison.Ordinal))
                {
                    // Fail only after the download finished and its worker retired.
                    await scheduler!.WaitForDownloadAsync();
                    throw new Exception("late check step failure");
                }
                return Ok(Bytes(f.Delta));
            }), new Wire((_, _) => Task.FromResult(Ok(f.FullBytes))),
            _ => new FlutterInstallerUpdateSource(new Uri("https://offline.invalid/legacy.json"), "windows-x64", "0.7.4.1", f.Keys,
                new Wire((_, _) => throw new Exception("unexpected legacy fallback"))), () => false, () => GameNetworkObservation.NotRunning,
            () => long.MaxValue, (_, _, _) => Task.CompletedTask, diagnostic: line => { lock (trace) trace.Add(line); }, markCurrentBlocked: _ => { });
        await scheduler.CheckOnceAsync(); await scheduler.WaitForDownloadAsync();
        Check(trace.Any(line => line.Contains("step=check")), "later check step failure was reported as a diagnostic");
        Check(scheduler.Snapshot.State == "ready" && f.Store.ReadReady() is { Sha256: var sha } && sha == f.Full.DownloadSha256,
            "finished download stays ready when a later check step fails; trace: " + string.Join(" | ", trace.ToArray()));
    }

    private static async Task ResumePatch()
    {
        using var f = new Fixture();
        var downloads = f.Store.OpenDirectories().Downloads;
        File.WriteAllBytes(Path.Combine(downloads.Path, Hash(f.PatchBytes) + ".partial"), f.PatchBytes[..2]);
        long? offset = null;
        using var http = new HttpClient(new Wire((request, _) =>
        {
            offset = request.Headers.Range?.Ranges.Single().From;
            var response = new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = new ByteArrayContent(f.PatchBytes[2..]) };
            response.Content.Headers.ContentRange = new System.Net.Http.Headers.ContentRangeHeaderValue(2, f.PatchBytes.Length - 1, f.PatchBytes.Length);
            return Task.FromResult(response);
        }));
        var client = new FlutterDeltaUpdates(f.Store, http, f.Keys);
        var selection = await client.SelectAsync(f.Full, f.Delta, "0.7.4.2", f.Install, () => long.MaxValue, default, true);
        var downloader = new AutoUpdateDownloader(f.Store, http, (_, _, _) => Task.CompletedTask, _ => { });
        using var package = await client.PrepareAsync(downloader, selection, f.Full, false, () => long.MaxValue, _ => { }, default);
        Check(offset == 2 && package.Selection.Patch is not null, "patch reuses range continuation");
        Check(Hash(File.ReadAllBytes(package.File.Path)) == Hash(f.PatchBytes), "resumed patch verifies entire SHA");
    }
}
